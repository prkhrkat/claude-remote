// Sources/ClaudeBridge/PTYSession.swift
import Foundation

public final class PTYSession: @unchecked Sendable {
    public let id: String
    public let cwd: String
    private let masterFD: Int32
    private let pid: pid_t
    private var outputBuffer = RingBuffer<String>(capacity: 1000)
    private let lock = NSLock()
    private var readThread: Thread?
    private var _isRunning: Bool = true

    /// Multicast output listeners — keyed by listener ID for add/remove
    private var outputListeners: [String: (String) -> Void] = [:]
    private let listenerLock = NSLock()

    /// Callback fired when process exits. Set by SessionManager.
    public var onExit: (() -> Void)?

    public func addOutputListener(id: String, handler: @escaping (String) -> Void) {
        listenerLock.lock()
        outputListeners[id] = handler
        listenerLock.unlock()
    }

    public func removeOutputListener(id: String) {
        listenerLock.lock()
        outputListeners.removeValue(forKey: id)
        listenerLock.unlock()
    }

    private func notifyOutputListeners(_ output: String) {
        listenerLock.lock()
        let listeners = Array(outputListeners.values)
        listenerLock.unlock()
        for listener in listeners {
            listener(output)
        }
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRunning
    }

    public var scrollback: [String] {
        lock.lock()
        defer { lock.unlock() }
        return outputBuffer.lines
    }

    public var lastLine: String {
        lock.lock()
        defer { lock.unlock() }
        return outputBuffer.lines.last ?? ""
    }

    public init(id: String, command: String, arguments: [String], workingDirectory: String) throws {
        self.id = id
        self.cwd = workingDirectory

        var masterFD: Int32 = 0
        var slaveFD: Int32 = 0

        var initialSize = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &initialSize) == 0 else {
            throw PTYError.openPTYFailed(errno)
        }
        self.masterFD = masterFD

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        posix_spawn_file_actions_adddup2(&fileActions, slaveFD, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, slaveFD, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, slaveFD, STDERR_FILENO)
        posix_spawn_file_actions_addclose(&fileActions, masterFD)
        posix_spawn_file_actions_addclose(&fileActions, slaveFD)

        var spawnAttrs: posix_spawnattr_t?
        posix_spawnattr_init(&spawnAttrs)

        let argv = ([command] + arguments).map { strdup($0) } + [nil]
        var envDict = ProcessInfo.processInfo.environment
        envDict["TERM"] = "xterm-256color"
        let env = envDict.map { strdup("\($0.key)=\($0.value)") } + [nil]

        // Change to working directory before spawn
        let originalDir = FileManager.default.currentDirectoryPath
        FileManager.default.changeCurrentDirectoryPath(workingDirectory)

        var childPid: pid_t = 0
        let spawnResult = posix_spawn(&childPid, command, &fileActions, &spawnAttrs, argv, env)

        FileManager.default.changeCurrentDirectoryPath(originalDir)

        // Clean up
        posix_spawn_file_actions_destroy(&fileActions)
        posix_spawnattr_destroy(&spawnAttrs)
        argv.forEach { $0.map { free($0) } }
        env.forEach { $0.map { free($0) } }

        close(slaveFD)

        guard spawnResult == 0 else {
            close(masterFD)
            throw PTYError.spawnFailed(spawnResult)
        }

        self.pid = childPid
        startReading()
        startWaiting()
    }

    public func write(_ data: Data) throws {
        let result = data.withUnsafeBytes { buffer in
            Foundation.write(masterFD, buffer.baseAddress!, buffer.count)
        }
        if result < 0 {
            throw PTYError.writeFailed(errno)
        }
    }

    public func sendSignal(_ signal: Int32) {
        kill(pid, signal)
    }

    public func resize(cols: UInt16, rows: UInt16) {
        var size = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(masterFD, TIOCSWINSZ, &size)
    }

    private func startReading() {
        let thread = Thread {
            let bufferSize = 4096
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer { buffer.deallocate() }

            while true {
                let bytesRead = read(self.masterFD, buffer, bufferSize)
                if bytesRead <= 0 { break }

                let data = Data(bytes: buffer, count: bytesRead)
                if let str = String(data: data, encoding: .utf8) {
                    let lines = str.components(separatedBy: "\n")
                    self.lock.lock()
                    for line in lines where !line.isEmpty {
                        self.outputBuffer.append(line)
                    }
                    self.lock.unlock()
                    self.notifyOutputListeners(str)
                }
            }
        }
        thread.name = "pty-read-\(id)"
        thread.start()
        readThread = thread
    }

    private func startWaiting() {
        DispatchQueue.global().async {
            var status: Int32 = 0
            waitpid(self.pid, &status, 0)
            self.lock.lock()
            self._isRunning = false
            self.lock.unlock()
            close(self.masterFD)
            self.onExit?()
        }
    }

    deinit {
        if _isRunning {
            kill(pid, SIGTERM)
        }
    }
}

public enum PTYError: Error {
    case openPTYFailed(Int32)
    case spawnFailed(Int32)
    case writeFailed(Int32)
}
