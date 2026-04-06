// Sources/ClaudeBridge/main.swift
import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
import NIOWebSocket
import WebSocketKit

// MARK: - Helpers

/// Thread-safe storage for HTTP request heads, keyed by channel ObjectIdentifier.
final class RequestHeadStorage: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [ObjectIdentifier: HTTPRequestHead] = [:]

    func store(_ head: HTTPRequestHead, for key: ObjectIdentifier) {
        lock.lock()
        storage[key] = head
        lock.unlock()
    }

    func remove(for key: ObjectIdentifier) -> HTTPRequestHead? {
        lock.lock()
        let value = storage.removeValue(forKey: key)
        lock.unlock()
        return value
    }
}

/// Sets up a sockaddr_un for the given path. Returns nil if the path is too long.
func makeUnixAddress(path: String) -> sockaddr_un? {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = path.utf8CString
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard pathBytes.count <= maxLen else { return nil }
    // Copy the path bytes into sun_path
    withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
        for (i, byte) in pathBytes.enumerated() {
            rawBuf[i] = UInt8(bitPattern: byte)
        }
    }
    return addr
}

/// Connects or binds a socket fd using a sockaddr_un.
func withSockAddr<R>(_ addr: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R {
    return withUnsafePointer(to: &addr) { addrPtr in
        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
            body(sockaddrPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

// MARK: - CLI Entry Point

let args = CommandLine.arguments

func printUsage() {
    print("""
    Usage:
      claude-bridge serve              Start the bridge server
      claude-bridge start <directory>  Start a new Claude session in <directory>
    """)
}

guard args.count >= 2 else {
    printUsage()
    exit(1)
}

switch args[1] {
case "serve":
    // 1. Load config and token
    let config = Config.load()
    let token: String
    do {
        token = try Auth.loadOrCreateToken()
    } catch {
        print("Error loading/creating auth token: \(error)")
        exit(1)
    }
    print("Auth token: \(token)")
    print("Save this token in the iOS app to connect.")

    // 2. Create components
    let sessionManager = SessionManager()
    let wsHandler = WebSocketHandler(sessionManager: sessionManager, token: token)

    // 3. Resolve claude path
    let claudePath: String = ProcessInfo.processInfo.environment["CLAUDE_PATH"]
        ?? {
            let whichProcess = Process()
            whichProcess.executableURL = URL(fileURLWithPath: "/usr/bin/which")
            whichProcess.arguments = ["claude"]
            let pipe = Pipe()
            whichProcess.standardOutput = pipe
            try? whichProcess.run()
            whichProcess.waitUntilExit()
            let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (path != nil && !path!.isEmpty) ? path! : "/usr/local/bin/claude"
        }()
    print("Claude path: \(claudePath)")

    let unixHandler = UnixSocketHandler(sessionManager: sessionManager, claudePath: claudePath)

    // 4. Signal handling for graceful shutdown
    let shutdownSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    signal(SIGTERM, SIG_IGN)
    shutdownSource.setEventHandler {
        print("\nShutting down...")
        wsHandler.broadcastShutdown()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }
    shutdownSource.resume()

    let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    signal(SIGINT, SIG_IGN)
    intSource.setEventHandler {
        print("\nShutting down...")
        wsHandler.broadcastShutdown()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }
    intSource.resume()

    // 5. Start Unix socket listener in a background thread
    let socketPath = config.socketPath

    // Ensure the directory for the socket exists
    let socketDir = (socketPath as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: socketDir, withIntermediateDirectories: true)
    // Remove stale socket
    try? FileManager.default.removeItem(atPath: socketPath)

    let unixSocketThread = Thread {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            print("Error: Failed to create Unix socket: \(String(cString: strerror(errno)))")
            return
        }

        guard var addr = makeUnixAddress(path: socketPath) else {
            print("Error: Socket path too long")
            close(fd)
            return
        }

        let bindResult = withSockAddr(&addr) { sockaddrPtr, len in
            bind(fd, sockaddrPtr, len)
        }
        guard bindResult == 0 else {
            print("Error: Failed to bind Unix socket: \(String(cString: strerror(errno)))")
            close(fd)
            return
        }

        guard listen(fd, 5) == 0 else {
            print("Error: Failed to listen on Unix socket: \(String(cString: strerror(errno)))")
            close(fd)
            return
        }

        print("Unix socket listening at \(socketPath)")

        while true {
            let clientFd = accept(fd, nil, nil)
            guard clientFd >= 0 else {
                if errno == EINTR { continue }
                print("Error: accept failed: \(String(cString: strerror(errno)))")
                break
            }

            // Handle each connection: read request, process, send response
            DispatchQueue.global().async {
                var buffer = Data()
                let readBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
                defer { readBuf.deallocate() }

                // Read until newline or connection close
                readLoop: while true {
                    let n = read(clientFd, readBuf, 4096)
                    if n <= 0 { break }
                    buffer.append(readBuf, count: n)
                    // Check for newline (end of JSON line)
                    if buffer.contains(UInt8(ascii: "\n")) { break readLoop }
                }

                // Trim to first line
                if let newlineIndex = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    buffer = buffer[buffer.startIndex..<newlineIndex]
                }

                let response = unixHandler.handleConnection(buffer)
                var responseWithNewline = response
                responseWithNewline.append(UInt8(ascii: "\n"))
                _ = responseWithNewline.withUnsafeBytes { ptr in
                    write(clientFd, ptr.baseAddress!, ptr.count)
                }
                close(clientFd)
            }
        }
    }
    unixSocketThread.name = "unix-socket"
    unixSocketThread.start()

    // 6. Start WebSocket server using NIO + WebSocketKit
    let eventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)

    // Thread-safe storage for request heads captured during upgrade
    let headStorage = RequestHeadStorage()

    let upgrader = NIOWebSocketServerUpgrader(
        shouldUpgrade: { channel, head -> EventLoopFuture<HTTPHeaders?> in
            headStorage.store(head, for: ObjectIdentifier(channel))
            return channel.eventLoop.makeSucceededFuture(HTTPHeaders())
        },
        upgradePipelineHandler: { channel, head -> EventLoopFuture<Void> in
            let storedHead = headStorage.remove(for: ObjectIdentifier(channel)) ?? head
            return WebSocket.server(on: channel) { ws in
                wsHandler.handleWebSocket(ws, request: storedHead)
            }
        }
    )

    let serverUpgradeConfig: NIOHTTPServerUpgradeSendableConfiguration = (
        upgraders: [upgrader],
        completionHandler: { _ in }
    )

    let serverBootstrap = ServerBootstrap(group: eventLoopGroup)
        .serverChannelOption(ChannelOptions.backlog, value: 256)
        .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
        .childChannelInitializer { channel in
            channel.pipeline.configureHTTPServerPipeline(
                withServerUpgrade: serverUpgradeConfig
            )
        }
        .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)

    do {
        let serverChannel = try serverBootstrap.bind(host: config.host, port: config.port).wait()
        print("WebSocket server listening on \(config.host):\(config.port)")
        print("Connect from the iOS app using ws://\(config.host):\(config.port)")

        // Keep the server running
        try serverChannel.closeFuture.wait()
    } catch let error as IOError where error.errnoCode == EADDRINUSE {
        print("Error: Port \(config.port) is already in use.")
        print("A claude-bridge server may already be running.")
        print("To find and stop it, run:")
        print("  lsof -ti :\(config.port) | xargs kill")
        try? eventLoopGroup.syncShutdownGracefully()
        exit(1)
    } catch {
        print("Error starting WebSocket server: \(error)")
        try? eventLoopGroup.syncShutdownGracefully()
        exit(1)
    }

case "start":
    guard args.count >= 3 else {
        print("Usage: claude-bridge start <directory>")
        exit(1)
    }

    let directory = args[2]
    let config = Config.load()
    let socketPath = config.socketPath

    // Connect to the running server's Unix socket
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
        print("Error: Failed to create socket: \(String(cString: strerror(errno)))")
        exit(1)
    }

    guard var addr = makeUnixAddress(path: socketPath) else {
        print("Error: Socket path too long")
        close(fd)
        exit(1)
    }

    let connectResult = withSockAddr(&addr) { sockaddrPtr, len in
        connect(fd, sockaddrPtr, len)
    }
    guard connectResult == 0 else {
        print("Error: Failed to connect to server (is it running?): \(String(cString: strerror(errno)))")
        close(fd)
        exit(1)
    }

    // Resolve to absolute path
    let absoluteDir: String
    if directory.hasPrefix("/") {
        absoluteDir = directory
    } else {
        absoluteDir = FileManager.default.currentDirectoryPath + "/" + directory
    }

    // Send the start request
    struct StartRequest: Codable {
        let command: String
        let cwd: String
    }
    let request = StartRequest(command: "start", cwd: absoluteDir)
    guard var requestData = try? JSONEncoder().encode(request) else {
        print("Error: Failed to encode request")
        close(fd)
        exit(1)
    }
    requestData.append(UInt8(ascii: "\n"))

    let writeResult = requestData.withUnsafeBytes { ptr in
        write(fd, ptr.baseAddress!, ptr.count)
    }
    guard writeResult > 0 else {
        print("Error: Failed to send request")
        close(fd)
        exit(1)
    }

    // Read response
    var responseData = Data()
    let readBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
    defer { readBuf.deallocate() }

    readLoop: while true {
        let n = read(fd, readBuf, 4096)
        if n <= 0 { break }
        responseData.append(readBuf, count: n)
        if responseData.contains(UInt8(ascii: "\n")) { break readLoop }
    }
    close(fd)

    // Trim to first line
    if let newlineIndex = responseData.firstIndex(of: UInt8(ascii: "\n")) {
        responseData = responseData[responseData.startIndex..<newlineIndex]
    }

    struct StartResponse: Codable {
        let ok: Bool
        let sessionId: String?
        let error: String?
    }

    guard let response = try? JSONDecoder().decode(StartResponse.self, from: responseData) else {
        print("Error: Invalid response from server")
        exit(1)
    }

    if response.ok, let sessionId = response.sessionId {
        print("Session started: \(sessionId)")
    } else {
        print("Error: \(response.error ?? "Unknown error")")
        exit(1)
    }

default:
    printUsage()
    exit(1)
}
