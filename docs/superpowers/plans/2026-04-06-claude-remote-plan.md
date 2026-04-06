# Claude Remote Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build an iOS app + Mac server that lets you monitor and interact with running Claude Code sessions from your phone over Tailscale.

**Architecture:** A Swift Package server (`claude-bridge`) manages Claude Code sessions via pty and exposes a WebSocket API. A SwiftUI iOS app (`claude-remote`) connects over Tailscale and provides real-time two-way interaction. JSON messages over WebSocket with base64-encoded terminal data.

**Tech Stack:** Swift 6, Swift NIO, WebSocket Kit, SwiftUI, URLSessionWebSocketTask

**Spec:** `docs/superpowers/specs/2026-03-26-claude-remote-design.md`

---

## File Structure

### claude-bridge (Mac server — Swift Package)

| File | Responsibility |
|------|---------------|
| `claude-bridge/Package.swift` | Package manifest with swift-nio, websocket-kit deps |
| `claude-bridge/Sources/ClaudeBridge/main.swift` | CLI entry point: `serve` and `start` subcommands |
| `claude-bridge/Sources/ClaudeBridge/PTYSession.swift` | Wraps a single claude process in a pty, reads output, writes input |
| `claude-bridge/Sources/ClaudeBridge/RingBuffer.swift` | Fixed-size line ring buffer for scrollback |
| `claude-bridge/Sources/ClaudeBridge/SessionManager.swift` | Manages all sessions, handles creation/lookup/status |
| `claude-bridge/Sources/ClaudeBridge/Message.swift` | JSON message types (Codable structs) for the WebSocket protocol |
| `claude-bridge/Sources/ClaudeBridge/WebSocketHandler.swift` | WebSocket upgrade handler, routes messages to SessionManager |
| `claude-bridge/Sources/ClaudeBridge/Auth.swift` | Token generation, storage (~/.claude-bridge/token), validation |
| `claude-bridge/Sources/ClaudeBridge/UnixSocketHandler.swift` | Local Unix socket server for `start` subcommand to talk to `serve` |
| `claude-bridge/Sources/ClaudeBridge/Config.swift` | Load/save ~/.claude-bridge/config.json |
| `claude-bridge/Tests/ClaudeBridgeTests/RingBufferTests.swift` | Ring buffer unit tests |
| `claude-bridge/Tests/ClaudeBridgeTests/MessageTests.swift` | Message encode/decode tests |
| `claude-bridge/Tests/ClaudeBridgeTests/AuthTests.swift` | Token generation and validation tests |
| `claude-bridge/Tests/ClaudeBridgeTests/PTYSessionTests.swift` | PTY spawn and I/O tests |
| `claude-bridge/Tests/ClaudeBridgeTests/SessionManagerTests.swift` | Session lifecycle tests |
| `claude-bridge/Tests/ClaudeBridgeTests/WebSocketIntegrationTests.swift` | End-to-end WebSocket tests |

### claude-remote (iOS app — Xcode project)

| File | Responsibility |
|------|---------------|
| `claude-remote/ClaudeRemote.xcodeproj` | Xcode project (generated) |
| `claude-remote/ClaudeRemote/ClaudeRemoteApp.swift` | App entry point |
| `claude-remote/ClaudeRemote/Models/Session.swift` | Session model matching server's session data |
| `claude-remote/ClaudeRemote/Models/Message.swift` | WebSocket message types (mirrors server Message.swift) |
| `claude-remote/ClaudeRemote/Services/KeychainService.swift` | Save/load credentials from Keychain |
| `claude-remote/ClaudeRemote/Services/WebSocketClient.swift` | WebSocket connection, send/receive, reconnect logic |
| `claude-remote/ClaudeRemote/Services/SessionStore.swift` | Observable object managing session list state |
| `claude-remote/ClaudeRemote/Utilities/ANSIParser.swift` | Parse ANSI escape codes into AttributedString |
| `claude-remote/ClaudeRemote/Views/ConnectionView.swift` | Connect screen: IP, token, status |
| `claude-remote/ClaudeRemote/Views/SessionsListView.swift` | List of sessions with status badges and previews |
| `claude-remote/ClaudeRemote/Views/SessionView.swift` | Terminal output view + input bar + interrupt button |
| `claude-remote/ClaudeRemoteTests/ANSIParserTests.swift` | ANSI parsing unit tests |
| `claude-remote/ClaudeRemoteTests/MessageTests.swift` | Message encode/decode tests |
| `claude-remote/ClaudeRemoteTests/WebSocketClientTests.swift` | WebSocket client tests |

---

## Task 1: Swift Package Setup & RingBuffer

**Files:**
- Create: `claude-bridge/Package.swift`
- Create: `claude-bridge/Sources/ClaudeBridge/RingBuffer.swift`
- Create: `claude-bridge/Tests/ClaudeBridgeTests/RingBufferTests.swift`

- [ ] **Step 1: Create Package.swift**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "claude-bridge",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
        .package(url: "https://github.com/vapor/websocket-kit.git", from: "2.14.0"),
    ],
    targets: [
        .executableTarget(
            name: "ClaudeBridge",
            dependencies: [
                .product(name: "NIO", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "WebSocketKit", package: "websocket-kit"),
            ]
        ),
        .testTarget(
            name: "ClaudeBridgeTests",
            dependencies: ["ClaudeBridge"]
        ),
    ]
)
```

- [ ] **Step 2: Write RingBuffer tests**

```swift
// Tests/ClaudeBridgeTests/RingBufferTests.swift
import Testing
@testable import ClaudeBridge

@Suite("RingBuffer Tests")
struct RingBufferTests {
    @Test("appends and retrieves lines")
    func appendAndRetrieve() {
        var buffer = RingBuffer<String>(capacity: 3)
        buffer.append("a")
        buffer.append("b")
        #expect(buffer.lines == ["a", "b"])
    }

    @Test("evicts oldest when full")
    func eviction() {
        var buffer = RingBuffer<String>(capacity: 3)
        buffer.append("a")
        buffer.append("b")
        buffer.append("c")
        buffer.append("d")
        #expect(buffer.lines == ["b", "c", "d"])
    }

    @Test("handles empty buffer")
    func empty() {
        let buffer = RingBuffer<String>(capacity: 5)
        #expect(buffer.lines.isEmpty)
    }

    @Test("count tracks correctly")
    func count() {
        var buffer = RingBuffer<String>(capacity: 2)
        buffer.append("a")
        #expect(buffer.count == 1)
        buffer.append("b")
        buffer.append("c")
        #expect(buffer.count == 2)
    }
}
```

- [ ] **Step 3: Run tests — verify they fail**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: Compilation error — `RingBuffer` not defined

- [ ] **Step 4: Implement RingBuffer**

```swift
// Sources/ClaudeBridge/RingBuffer.swift
public struct RingBuffer<Element: Sendable>: Sendable {
    private var storage: [Element?]
    private var head: Int = 0
    public private(set) var count: Int = 0
    public let capacity: Int

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    public mutating func append(_ element: Element) {
        storage[head] = element
        head = (head + 1) % capacity
        if count < capacity { count += 1 }
    }

    public var lines: [Element] {
        guard count > 0 else { return [] }
        let start = (head - count + capacity) % capacity
        var result: [Element] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let index = (start + i) % capacity
            result.append(storage[index]!)
        }
        return result
    }
}
```

- [ ] **Step 5: Run tests — verify they pass**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: All 4 tests pass

- [ ] **Step 6: Commit**

```bash
git add claude-bridge/
git commit -m "feat(bridge): add Package.swift and RingBuffer with tests"
```

---

## Task 2: Message Protocol Types

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/Message.swift`
- Create: `claude-bridge/Tests/ClaudeBridgeTests/MessageTests.swift`

- [ ] **Step 1: Write Message encode/decode tests**

```swift
// Tests/ClaudeBridgeTests/MessageTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("Message Tests")
struct MessageTests {
    @Test("encode session.list client message")
    func encodeSessionList() throws {
        let msg = ClientMessage.sessionList(requestId: "r1")
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["type"] as? String == "session.list")
        #expect(json["requestId"] as? String == "r1")
    }

    @Test("encode session.input client message with base64 data")
    func encodeSessionInput() throws {
        let inputData = Data("hello\n".utf8)
        let msg = ClientMessage.sessionInput(requestId: "r2", sessionId: "s1", data: inputData)
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["type"] as? String == "session.input")
        #expect(json["data"] as? String == inputData.base64EncodedString())
    }

    @Test("decode client message from JSON")
    func decodeClientMessage() throws {
        let json = """
        {"type":"session.attach","requestId":"r3","sessionId":"abc-123"}
        """.data(using: .utf8)!
        let msg = try JSONDecoder().decode(ClientMessage.self, from: json)
        if case .sessionAttach(let rid, let sid) = msg {
            #expect(rid == "r3")
            #expect(sid == "abc-123")
        } else {
            Issue.record("Expected sessionAttach")
        }
    }

    @Test("encode server response")
    func encodeServerMessage() throws {
        let msg = ServerMessage.sessionOutput(sessionId: "s1", data: Data([0x1b, 0x5b, 0x31, 0x6d]))
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["type"] as? String == "session.output")
        #expect(json["sessionId"] as? String == "s1")
    }

    @Test("encode error with context")
    func encodeError() throws {
        let msg = ServerMessage.error(requestId: "r5", sessionId: "s1", originType: "session.input", message: "Session not found")
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["originType"] as? String == "session.input")
    }
}
```

- [ ] **Step 2: Run tests — verify they fail**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: Compilation error — `ClientMessage` not defined

- [ ] **Step 3: Implement Message types**

```swift
// Sources/ClaudeBridge/Message.swift
import Foundation

// MARK: - Client Messages

public enum ClientMessage: Codable, Sendable {
    case sessionList(requestId: String)
    case sessionAttach(requestId: String, sessionId: String)
    case sessionDetach(requestId: String, sessionId: String)
    case sessionInput(requestId: String, sessionId: String, data: Data)
    case sessionSignal(requestId: String, sessionId: String, signal: String)
    case sessionResize(requestId: String, sessionId: String, cols: Int, rows: Int)

    private enum CodingKeys: String, CodingKey {
        case type, requestId, sessionId, data, signal, cols, rows
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        let requestId = try container.decode(String.self, forKey: .requestId)

        switch type {
        case "session.list":
            self = .sessionList(requestId: requestId)
        case "session.attach":
            let sid = try container.decode(String.self, forKey: .sessionId)
            self = .sessionAttach(requestId: requestId, sessionId: sid)
        case "session.detach":
            let sid = try container.decode(String.self, forKey: .sessionId)
            self = .sessionDetach(requestId: requestId, sessionId: sid)
        case "session.input":
            let sid = try container.decode(String.self, forKey: .sessionId)
            let b64 = try container.decode(String.self, forKey: .data)
            guard let d = Data(base64Encoded: b64) else {
                throw DecodingError.dataCorruptedError(forKey: .data, in: container, debugDescription: "Invalid base64")
            }
            self = .sessionInput(requestId: requestId, sessionId: sid, data: d)
        case "session.signal":
            let sid = try container.decode(String.self, forKey: .sessionId)
            let sig = try container.decode(String.self, forKey: .signal)
            self = .sessionSignal(requestId: requestId, sessionId: sid, signal: sig)
        case "session.resize":
            let sid = try container.decode(String.self, forKey: .sessionId)
            let cols = try container.decode(Int.self, forKey: .cols)
            let rows = try container.decode(Int.self, forKey: .rows)
            self = .sessionResize(requestId: requestId, sessionId: sid, cols: cols, rows: rows)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown type: \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .sessionList(let rid):
            try container.encode("session.list", forKey: .type)
            try container.encode(rid, forKey: .requestId)
        case .sessionAttach(let rid, let sid):
            try container.encode("session.attach", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
        case .sessionDetach(let rid, let sid):
            try container.encode("session.detach", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
        case .sessionInput(let rid, let sid, let data):
            try container.encode("session.input", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
            try container.encode(data.base64EncodedString(), forKey: .data)
        case .sessionSignal(let rid, let sid, let sig):
            try container.encode("session.signal", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
            try container.encode(sig, forKey: .signal)
        case .sessionResize(let rid, let sid, let cols, let rows):
            try container.encode("session.resize", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
            try container.encode(cols, forKey: .cols)
            try container.encode(rows, forKey: .rows)
        }
    }
}

// MARK: - Server Messages

public enum ServerMessage: Codable, Sendable {
    case sessionListResponse(requestId: String, sessions: [SessionInfo])
    case sessionOutput(sessionId: String, data: Data)
    case sessionStatus(sessionId: String, status: String)
    case sessionAttached(requestId: String, sessionId: String)
    case sessionDetached(requestId: String, sessionId: String)
    case error(requestId: String?, sessionId: String?, originType: String?, message: String)
    case serverShutdown(message: String)

    private enum CodingKeys: String, CodingKey {
        case type, requestId, sessionId, sessions, data, status, originType, message
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .sessionListResponse(let rid, let sessions):
            try container.encode("session.list.response", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sessions, forKey: .sessions)
        case .sessionOutput(let sid, let data):
            try container.encode("session.output", forKey: .type)
            try container.encode(sid, forKey: .sessionId)
            try container.encode(data.base64EncodedString(), forKey: .data)
        case .sessionStatus(let sid, let status):
            try container.encode("session.status", forKey: .type)
            try container.encode(sid, forKey: .sessionId)
            try container.encode(status, forKey: .status)
        case .sessionAttached(let rid, let sid):
            try container.encode("session.attached", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
        case .sessionDetached(let rid, let sid):
            try container.encode("session.detached", forKey: .type)
            try container.encode(rid, forKey: .requestId)
            try container.encode(sid, forKey: .sessionId)
        case .error(let rid, let sid, let origin, let msg):
            try container.encode("error", forKey: .type)
            try container.encodeIfPresent(rid, forKey: .requestId)
            try container.encodeIfPresent(sid, forKey: .sessionId)
            try container.encodeIfPresent(origin, forKey: .originType)
            try container.encode(msg, forKey: .message)
        case .serverShutdown(let msg):
            try container.encode("server.shutdown", forKey: .type)
            try container.encode(msg, forKey: .message)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "session.list.response":
            let rid = try container.decode(String.self, forKey: .requestId)
            let sessions = try container.decode([SessionInfo].self, forKey: .sessions)
            self = .sessionListResponse(requestId: rid, sessions: sessions)
        case "session.output":
            let sid = try container.decode(String.self, forKey: .sessionId)
            let b64 = try container.decode(String.self, forKey: .data)
            guard let d = Data(base64Encoded: b64) else {
                throw DecodingError.dataCorruptedError(forKey: .data, in: container, debugDescription: "Invalid base64")
            }
            self = .sessionOutput(sessionId: sid, data: d)
        case "session.status":
            let sid = try container.decode(String.self, forKey: .sessionId)
            let status = try container.decode(String.self, forKey: .status)
            self = .sessionStatus(sessionId: sid, status: status)
        case "session.attached":
            let rid = try container.decode(String.self, forKey: .requestId)
            let sid = try container.decode(String.self, forKey: .sessionId)
            self = .sessionAttached(requestId: rid, sessionId: sid)
        case "session.detached":
            let rid = try container.decode(String.self, forKey: .requestId)
            let sid = try container.decode(String.self, forKey: .sessionId)
            self = .sessionDetached(requestId: rid, sessionId: sid)
        case "error":
            let rid = try container.decodeIfPresent(String.self, forKey: .requestId)
            let sid = try container.decodeIfPresent(String.self, forKey: .sessionId)
            let origin = try container.decodeIfPresent(String.self, forKey: .originType)
            let msg = try container.decode(String.self, forKey: .message)
            self = .error(requestId: rid, sessionId: sid, originType: origin, message: msg)
        case "server.shutdown":
            let msg = try container.decode(String.self, forKey: .message)
            self = .serverShutdown(message: msg)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown type: \(type)")
        }
    }
}

// MARK: - Supporting Types

public struct SessionInfo: Codable, Sendable {
    public let id: String
    public let status: String
    public let cwd: String
    public let preview: String

    public init(id: String, status: String, cwd: String, preview: String) {
        self.id = id
        self.status = status
        self.cwd = cwd
        self.preview = preview
    }
}
```

- [ ] **Step 4: Run tests — verify they pass**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: All message tests pass

- [ ] **Step 5: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/Message.swift claude-bridge/Tests/ClaudeBridgeTests/MessageTests.swift
git commit -m "feat(bridge): add WebSocket message protocol types with tests"
```

---

## Task 3: Auth Module

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/Auth.swift`
- Create: `claude-bridge/Tests/ClaudeBridgeTests/AuthTests.swift`

- [ ] **Step 1: Write Auth tests**

```swift
// Tests/ClaudeBridgeTests/AuthTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("Auth Tests")
struct AuthTests {
    @Test("generates token of expected length")
    func generateToken() {
        let token = Auth.generateToken()
        // 32 random bytes -> 64 hex chars
        #expect(token.count == 64)
        #expect(token.allSatisfy { $0.isHexDigit })
    }

    @Test("validates correct token")
    func validateCorrect() {
        let token = Auth.generateToken()
        #expect(Auth.validate(provided: token, expected: token) == true)
    }

    @Test("rejects wrong token")
    func validateWrong() {
        let token = Auth.generateToken()
        #expect(Auth.validate(provided: "wrong", expected: token) == false)
    }

    @Test("rejects empty token")
    func validateEmpty() {
        let token = Auth.generateToken()
        #expect(Auth.validate(provided: "", expected: token) == false)
    }
}
```

- [ ] **Step 2: Run tests — verify they fail**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: Compilation error — `Auth` not defined

- [ ] **Step 3: Implement Auth**

```swift
// Sources/ClaudeBridge/Auth.swift
import Foundation
#if canImport(Security)
import Security
#endif

public enum Auth {
    private static let configDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-bridge")
    private static let tokenFile = configDir.appendingPathComponent("token")

    public static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func validate(provided: String, expected: String) -> Bool {
        guard !provided.isEmpty, !expected.isEmpty else { return false }
        // Constant-time comparison
        guard provided.count == expected.count else { return false }
        var result: UInt8 = 0
        for (a, b) in zip(provided.utf8, expected.utf8) {
            result |= a ^ b
        }
        return result == 0
    }

    public static func loadOrCreateToken() throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: tokenFile.path) {
            let token = try String(contentsOf: tokenFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty { return token }
        }
        try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        let token = generateToken()
        try token.write(to: tokenFile, atomically: true, encoding: .utf8)
        // Restrict permissions to owner only
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
        return token
    }
}
```

- [ ] **Step 4: Run tests — verify they pass**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: All auth tests pass

- [ ] **Step 5: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/Auth.swift claude-bridge/Tests/ClaudeBridgeTests/AuthTests.swift
git commit -m "feat(bridge): add auth token generation and validation"
```

---

## Task 4: Config Module

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/Config.swift`

- [ ] **Step 1: Implement Config**

```swift
// Sources/ClaudeBridge/Config.swift
import Foundation

public struct Config: Codable, Sendable {
    public var host: String
    public var port: Int
    public var socketPath: String

    public static let defaultConfig = Config(
        host: "0.0.0.0",
        port: 8765,
        socketPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude-bridge/bridge.sock").path
    )

    private static let configDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-bridge")
    private static let configFile = configDir.appendingPathComponent("config.json")

    public static func load() -> Config {
        guard let data = try? Data(contentsOf: configFile),
              let config = try? JSONDecoder().decode(Config.self, from: data) else {
            return .defaultConfig
        }
        return config
    }

    public func save() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Config.configDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let data = try encoder.encode(self)
        try data.write(to: Config.configFile)
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift build 2>&1`
Expected: Build succeeds

- [ ] **Step 3: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/Config.swift
git commit -m "feat(bridge): add config loading and defaults"
```

---

## Task 5: PTY Session

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/PTYSession.swift`
- Create: `claude-bridge/Tests/ClaudeBridgeTests/PTYSessionTests.swift`

- [ ] **Step 1: Write PTYSession tests**

```swift
// Tests/ClaudeBridgeTests/PTYSessionTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("PTYSession Tests")
struct PTYSessionTests {
    @Test("spawns process and reads output")
    func spawnAndRead() async throws {
        // Use /bin/echo instead of claude for testing
        let session = try PTYSession(
            id: "test-1",
            command: "/bin/echo",
            arguments: ["hello from pty"],
            workingDirectory: "/tmp"
        )
        // Give the process time to produce output
        try await Task.sleep(for: .milliseconds(500))
        let output = session.scrollback
        #expect(output.contains { $0.contains("hello from pty") })
        #expect(session.cwd == "/tmp")
    }

    @Test("writes input to process")
    func writeInput() async throws {
        let session = try PTYSession(
            id: "test-2",
            command: "/bin/cat",
            arguments: [],
            workingDirectory: "/tmp"
        )
        try session.write(Data("test input\n".utf8))
        try await Task.sleep(for: .milliseconds(500))
        let output = session.scrollback
        #expect(output.contains { $0.contains("test input") })
        session.sendSignal(SIGTERM)
    }

    @Test("detects process exit")
    func processExit() async throws {
        let session = try PTYSession(
            id: "test-3",
            command: "/bin/echo",
            arguments: ["done"],
            workingDirectory: "/tmp"
        )
        try await Task.sleep(for: .seconds(1))
        #expect(session.isRunning == false)
    }

    @Test("sends signal to process")
    func sendSignal() async throws {
        // /bin/cat will hang waiting for input — we SIGTERM it
        let session = try PTYSession(
            id: "test-4",
            command: "/bin/cat",
            arguments: [],
            workingDirectory: "/tmp"
        )
        #expect(session.isRunning == true)
        session.sendSignal(SIGTERM)
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.isRunning == false)
    }
}
```

- [ ] **Step 2: Run tests — verify they fail**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: Compilation error — `PTYSession` not defined

- [ ] **Step 3: Implement PTYSession**

```swift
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

    /// Callbacks fired when new output arrives. Multiple listeners supported for concurrent attach.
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
        let listeners = outputListeners.values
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

        guard openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 else {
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
        let env = [
            strdup("TERM=xterm-256color"),
            strdup("HOME=\(NSHomeDirectory())"),
            strdup("PATH=\(ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")"),
            nil
        ]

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
        ioctl(masterFD, TIOCSWINSZ, &size)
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
```

- [ ] **Step 4: Run tests — verify they pass**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test --filter PTYSession 2>&1`
Expected: All 4 PTY tests pass

- [ ] **Step 5: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/PTYSession.swift claude-bridge/Tests/ClaudeBridgeTests/PTYSessionTests.swift
git commit -m "feat(bridge): add PTY session management with process spawn/IO"
```

---

## Task 6: Session Manager

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/SessionManager.swift`
- Create: `claude-bridge/Tests/ClaudeBridgeTests/SessionManagerTests.swift`

- [ ] **Step 1: Write SessionManager tests**

```swift
// Tests/ClaudeBridgeTests/SessionManagerTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("SessionManager Tests")
struct SessionManagerTests {
    @Test("creates session and lists it")
    func createAndList() async throws {
        let manager = SessionManager()
        let id = try manager.createSession(command: "/bin/echo", arguments: ["hi"], workingDirectory: "/tmp")
        let sessions = manager.listSessions()
        #expect(sessions.count == 1)
        #expect(sessions[0].id == id)
        #expect(sessions[0].cwd == "/tmp")
    }

    @Test("returns nil for unknown session")
    func unknownSession() {
        let manager = SessionManager()
        #expect(manager.getSession(id: "nonexistent") == nil)
    }

    @Test("tracks session status after exit")
    func statusAfterExit() async throws {
        let manager = SessionManager()
        let id = try manager.createSession(command: "/bin/echo", arguments: ["done"], workingDirectory: "/tmp")
        try await Task.sleep(for: .seconds(1))
        let sessions = manager.listSessions()
        #expect(sessions.first { $0.id == id }?.status == "ended")
    }

    @Test("multiple sessions tracked independently")
    func multipleSessions() async throws {
        let manager = SessionManager()
        let id1 = try manager.createSession(command: "/bin/cat", arguments: [], workingDirectory: "/tmp")
        let id2 = try manager.createSession(command: "/bin/cat", arguments: [], workingDirectory: "/tmp")
        #expect(id1 != id2)
        #expect(manager.listSessions().count == 2)
        manager.getSession(id: id1)?.sendSignal(SIGTERM)
        manager.getSession(id: id2)?.sendSignal(SIGTERM)
    }
}
```

- [ ] **Step 2: Run tests — verify they fail**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test --filter SessionManager 2>&1`
Expected: Compilation error — `SessionManager` not defined

- [ ] **Step 3: Implement SessionManager**

```swift
// Sources/ClaudeBridge/SessionManager.swift
import Foundation

public final class SessionManager: @unchecked Sendable {
    private var sessions: [String: PTYSession] = [:]
    private let lock = NSLock()

    /// Called when a session's status changes. Set by WebSocketHandler.
    public var onSessionStatusChange: ((String, String) -> Void)?

    public init() {}

    @discardableResult
    public func createSession(command: String, arguments: [String], workingDirectory: String) throws -> String {
        let id = UUID().uuidString.lowercased()
        let session = try PTYSession(id: id, command: command, arguments: arguments, workingDirectory: workingDirectory)

        session.onExit = { [weak self] in
            self?.onSessionStatusChange?(id, "ended")
        }

        lock.lock()
        sessions[id] = session
        lock.unlock()

        onSessionStatusChange?(id, "running")
        return id
    }

    public func getSession(id: String) -> PTYSession? {
        lock.lock()
        defer { lock.unlock() }
        return sessions[id]
    }

    public func listSessions() -> [SessionInfo] {
        lock.lock()
        let allSessions = sessions.values.map { session in
            SessionInfo(
                id: session.id,
                status: session.isRunning ? "running" : "ended",
                cwd: session.cwd,
                preview: session.lastLine
            )
        }
        lock.unlock()
        return allSessions.sorted { a, b in
            if a.status == b.status { return a.id < b.id }
            return a.status == "running"
        }
    }
}
```

- [ ] **Step 4: Run tests — verify they pass**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test --filter SessionManager 2>&1`
Expected: All 4 tests pass

- [ ] **Step 5: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/SessionManager.swift claude-bridge/Tests/ClaudeBridgeTests/SessionManagerTests.swift
git commit -m "feat(bridge): add session manager for lifecycle tracking"
```

---

## Task 7: WebSocket Handler

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/WebSocketHandler.swift`

- [ ] **Step 1: Implement WebSocketHandler**

```swift
// Sources/ClaudeBridge/WebSocketHandler.swift
import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
import WebSocketKit

public final class WebSocketHandler: @unchecked Sendable {
    private let sessionManager: SessionManager
    private let token: String
    private var clients: [ObjectIdentifier: WebSocket] = [:]
    private var attachments: [ObjectIdentifier: Set<String>] = [:] // client -> attached session IDs
    private let lock = NSLock()

    public init(sessionManager: SessionManager, token: String) {
        self.sessionManager = sessionManager
        self.token = token

        sessionManager.onSessionStatusChange = { [weak self] sessionId, status in
            self?.broadcastStatus(sessionId: sessionId, status: status)
        }
    }

    public func handleWebSocket(_ ws: WebSocket, request: HTTPRequestHead) {
        // Validate auth token from Authorization header
        let authHeader = request.headers.first(name: "Authorization") ?? ""
        let providedToken = authHeader.hasPrefix("Bearer ")
            ? String(authHeader.dropFirst(7))
            : authHeader

        guard Auth.validate(provided: providedToken, expected: token) else {
            let error = ServerMessage.error(requestId: nil, sessionId: nil, originType: nil, message: "Invalid auth token")
            send(message: error, to: ws)
            ws.close(promise: nil)
            return
        }

        let clientId = ObjectIdentifier(ws)
        lock.lock()
        clients[clientId] = ws
        attachments[clientId] = []
        lock.unlock()

        ws.onText { [weak self] ws, text in
            self?.handleMessage(text, from: ws)
        }

        ws.onClose.whenComplete { [weak self] _ in
            guard let self = self else { return }
            self.lock.lock()
            let attachedSessions = self.attachments[clientId] ?? []
            self.clients.removeValue(forKey: clientId)
            self.attachments.removeValue(forKey: clientId)
            self.lock.unlock()
            // Clean up output listeners for all attached sessions
            for sessionId in attachedSessions {
                let listenerId = "\(clientId)-\(sessionId)"
                self.sessionManager.getSession(id: sessionId)?.removeOutputListener(id: listenerId)
            }
        }
    }

    public func broadcastShutdown() {
        let msg = ServerMessage.serverShutdown(message: "Server is shutting down")
        lock.lock()
        let allClients = Array(clients.values)
        lock.unlock()
        for client in allClients {
            send(message: msg, to: client)
        }
    }

    // MARK: - Private

    private func handleMessage(_ text: String, from ws: WebSocket) {
        guard let data = text.data(using: .utf8),
              let message = try? JSONDecoder().decode(ClientMessage.self, from: data) else {
            send(message: .error(requestId: nil, sessionId: nil, originType: nil, message: "Invalid message format"), to: ws)
            return
        }

        switch message {
        case .sessionList(let requestId):
            let sessions = sessionManager.listSessions()
            send(message: .sessionListResponse(requestId: requestId, sessions: sessions), to: ws)

        case .sessionAttach(let requestId, let sessionId):
            guard let session = sessionManager.getSession(id: sessionId) else {
                send(message: .error(requestId: requestId, sessionId: sessionId, originType: "session.attach", message: "Session not found"), to: ws)
                return
            }
            let clientId = ObjectIdentifier(ws)
            lock.lock()
            attachments[clientId]?.insert(sessionId)
            lock.unlock()

            // Send scrollback
            let scrollback = session.scrollback.joined(separator: "\n")
            if !scrollback.isEmpty {
                let scrollbackData = Data(scrollback.utf8)
                send(message: .sessionOutput(sessionId: sessionId, data: scrollbackData), to: ws)
            }

            // Wire up live output — use clientId+sessionId as listener key for fan-out
            let listenerId = "\(clientId)-\(sessionId)"
            session.addOutputListener(id: listenerId) { [weak self, weak ws] output in
                guard let ws = ws else { return }
                self?.send(message: .sessionOutput(sessionId: sessionId, data: Data(output.utf8)), to: ws)
            }

            send(message: .sessionAttached(requestId: requestId, sessionId: sessionId), to: ws)

        case .sessionDetach(let requestId, let sessionId):
            let clientId = ObjectIdentifier(ws)
            lock.lock()
            attachments[clientId]?.remove(sessionId)
            lock.unlock()
            // Remove the output listener for this client+session
            let listenerId = "\(clientId)-\(sessionId)"
            sessionManager.getSession(id: sessionId)?.removeOutputListener(id: listenerId)
            send(message: .sessionDetached(requestId: requestId, sessionId: sessionId), to: ws)

        case .sessionInput(let requestId, let sessionId, let inputData):
            guard let session = sessionManager.getSession(id: sessionId) else {
                send(message: .error(requestId: requestId, sessionId: sessionId, originType: "session.input", message: "Session not found"), to: ws)
                return
            }
            do {
                try session.write(inputData)
            } catch {
                send(message: .error(requestId: requestId, sessionId: sessionId, originType: "session.input", message: "Write failed: \(error)"), to: ws)
            }

        case .sessionSignal(let requestId, let sessionId, let signal):
            guard let session = sessionManager.getSession(id: sessionId) else {
                send(message: .error(requestId: requestId, sessionId: sessionId, originType: "session.signal", message: "Session not found"), to: ws)
                return
            }
            let sig: Int32
            switch signal {
            case "SIGINT": sig = SIGINT
            case "SIGTERM": sig = SIGTERM
            case "SIGKILL": sig = SIGKILL
            default:
                send(message: .error(requestId: requestId, sessionId: sessionId, originType: "session.signal", message: "Unknown signal: \(signal)"), to: ws)
                return
            }
            session.sendSignal(sig)

        case .sessionResize(let requestId, let sessionId, let cols, let rows):
            guard let session = sessionManager.getSession(id: sessionId) else {
                send(message: .error(requestId: requestId, sessionId: sessionId, originType: "session.resize", message: "Session not found"), to: ws)
                return
            }
            session.resize(cols: UInt16(cols), rows: UInt16(rows))
        }
    }

    private func broadcastStatus(sessionId: String, status: String) {
        let msg = ServerMessage.sessionStatus(sessionId: sessionId, status: status)
        lock.lock()
        let allClients = Array(clients.values)
        lock.unlock()
        for client in allClients {
            send(message: msg, to: client)
        }
    }

    private func send(message: ServerMessage, to ws: WebSocket) {
        guard let data = try? JSONEncoder().encode(message),
              let text = String(data: data, encoding: .utf8) else { return }
        ws.send(text)
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift build 2>&1`
Expected: Build succeeds

- [ ] **Step 3: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/WebSocketHandler.swift
git commit -m "feat(bridge): add WebSocket handler with message routing and auth"
```

---

## Task 8: Unix Socket Handler & CLI Entry Point

**Files:**
- Create: `claude-bridge/Sources/ClaudeBridge/UnixSocketHandler.swift`
- Create: `claude-bridge/Sources/ClaudeBridge/main.swift`

- [ ] **Step 1: Implement UnixSocketHandler**

```swift
// Sources/ClaudeBridge/UnixSocketHandler.swift
import Foundation
import NIOCore
import NIOPosix

/// Listens on a Unix socket for "start" commands from the CLI.
/// Protocol: one JSON line per connection: {"command":"start","cwd":"/path"}
/// Response: {"ok":true,"sessionId":"..."} or {"ok":false,"error":"..."}
public final class UnixSocketHandler: @unchecked Sendable {
    private let sessionManager: SessionManager
    private let claudePath: String

    public init(sessionManager: SessionManager, claudePath: String = "/usr/local/bin/claude") {
        self.sessionManager = sessionManager
        self.claudePath = claudePath
    }

    public func handleConnection(_ data: Data) -> Data {
        struct StartRequest: Codable {
            let command: String
            let cwd: String
        }
        struct StartResponse: Codable {
            let ok: Bool
            let sessionId: String?
            let error: String?
        }

        guard let request = try? JSONDecoder().decode(StartRequest.self, from: data),
              request.command == "start" else {
            let resp = StartResponse(ok: false, sessionId: nil, error: "Invalid request")
            return (try? JSONEncoder().encode(resp)) ?? Data()
        }

        do {
            let sessionId = try sessionManager.createSession(
                command: claudePath,
                arguments: [],
                workingDirectory: request.cwd
            )
            let resp = StartResponse(ok: true, sessionId: sessionId, error: nil)
            return (try? JSONEncoder().encode(resp)) ?? Data()
        } catch {
            let resp = StartResponse(ok: false, sessionId: nil, error: "\(error)")
            return (try? JSONEncoder().encode(resp)) ?? Data()
        }
    }
}
```

- [ ] **Step 2: Implement main.swift**

```swift
// Sources/ClaudeBridge/main.swift
import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
import WebSocketKit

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

    let sessionManager = SessionManager()
    let wsHandler = WebSocketHandler(sessionManager: sessionManager, token: token)

    // Find claude path
    let claudePath = ProcessInfo.processInfo.environment["CLAUDE_PATH"]
        ?? {
            let whichResult = Process()
            whichResult.executableURL = URL(fileURLWithPath: "/usr/bin/which")
            whichResult.arguments = ["claude"]
            let pipe = Pipe()
            whichResult.standardOutput = pipe
            try? whichResult.run()
            whichResult.waitUntilExit()
            let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return path ?? "/usr/local/bin/claude"
        }()

    let unixHandler = UnixSocketHandler(sessionManager: sessionManager, claudePath: claudePath)

    // Setup signal handling for graceful shutdown
    let shutdownSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    signal(SIGTERM, SIG_IGN)
    shutdownSource.setEventHandler {
        print("\nShutting down...")
        wsHandler.broadcastShutdown()
        // Give clients a moment to receive the message
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            exit(0)
        }
    }
    shutdownSource.resume()

    let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    signal(SIGINT, SIG_IGN)
    intSource.setEventHandler {
        print("\nShutting down...")
        wsHandler.broadcastShutdown()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            exit(0)
        }
    }
    intSource.resume()

    // Remove stale socket file
    let socketPath = config.socketPath
    try? FileManager.default.removeItem(atPath: socketPath)

    // Start Unix socket listener in background
    let unixSocketThread = Thread {
        let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else {
            print("Failed to create Unix socket")
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            let pathBytes = socketPath.utf8CString
            pathBytes.withUnsafeBufferPointer { buf in
                let raw = UnsafeMutableRawPointer(ptr)
                raw.copyMemory(from: buf.baseAddress!, byteCount: min(buf.count, 104))
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                _ = bind(socketFD, sockPtr, addrLen)
            }
        }
        listen(socketFD, 5)
        print("Unix socket listening at \(socketPath)")

        while true {
            let clientFD = accept(socketFD, nil, nil)
            guard clientFD >= 0 else { continue }

            var buffer = [UInt8](repeating: 0, count: 4096)
            let bytesRead = read(clientFD, &buffer, buffer.count)
            if bytesRead > 0 {
                let requestData = Data(buffer[0..<bytesRead])
                let responseData = unixHandler.handleConnection(requestData)
                responseData.withUnsafeBytes { ptr in
                    _ = write(clientFD, ptr.baseAddress!, ptr.count)
                }
            }
            close(clientFD)
        }
    }
    unixSocketThread.name = "unix-socket"
    unixSocketThread.start()

    // Start WebSocket server using Vapor's WebSocketKit high-level API
    let eventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)

    do {
        let upgrader = NIOWebSocketServerUpgrader(
            shouldUpgrade: { channel, head in
                // Store request head for auth check after upgrade
                channel.eventLoop.makeSucceededFuture(HTTPHeaders())
            },
            upgradePipelineHandler: { channel, head in
                WebSocket.server(on: channel) { ws in
                    wsHandler.handleWebSocket(ws, request: head)
                }
            }
        )

        let bootstrap = ServerBootstrap(group: eventLoopGroup)
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline(
                    withServerUpgrade: (
                        upgraders: [upgrader],
                        completionHandler: { ctx in }
                    )
                )
            }

        let channel = try bootstrap.bind(host: config.host, port: config.port).wait()
        print("WebSocket server listening on \(config.host):\(config.port)")
        try channel.closeFuture.wait()
    } catch {
        print("Server error: \(error)")
        exit(1)
    }

case "start":
    guard args.count >= 3 else {
        print("Usage: claude-bridge start <directory>")
        exit(1)
    }
    let dir = (args[2] as NSString).expandingTildeInPath
    let absDir = dir.hasPrefix("/") ? dir : FileManager.default.currentDirectoryPath + "/" + dir

    guard FileManager.default.fileExists(atPath: absDir) else {
        print("Error: directory '\(absDir)' does not exist")
        exit(1)
    }

    let config = Config.load()
    let socketPath = config.socketPath

    // Connect to the running server via Unix socket
    let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
    guard socketFD >= 0 else {
        print("Error: could not create socket. Is 'claude-bridge serve' running?")
        exit(1)
    }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        let pathBytes = socketPath.utf8CString
        pathBytes.withUnsafeBufferPointer { buf in
            let raw = UnsafeMutableRawPointer(ptr)
            raw.copyMemory(from: buf.baseAddress!, byteCount: min(buf.count, 104))
        }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let connectResult = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            connect(socketFD, sockPtr, addrLen)
        }
    }

    guard connectResult == 0 else {
        print("Error: could not connect to bridge server. Is 'claude-bridge serve' running?")
        close(socketFD)
        exit(1)
    }

    struct StartRequest: Codable {
        let command: String
        let cwd: String
    }
    struct StartResponse: Codable {
        let ok: Bool
        let sessionId: String?
        let error: String?
    }

    let request = StartRequest(command: "start", cwd: absDir)
    let requestData = try! JSONEncoder().encode(request)
    requestData.withUnsafeBytes { ptr in
        _ = write(socketFD, ptr.baseAddress!, ptr.count)
    }

    var buffer = [UInt8](repeating: 0, count: 4096)
    let bytesRead = read(socketFD, &buffer, buffer.count)
    close(socketFD)

    if bytesRead > 0 {
        let responseData = Data(buffer[0..<bytesRead])
        if let response = try? JSONDecoder().decode(StartResponse.self, from: responseData) {
            if response.ok {
                print("Session started: \(response.sessionId ?? "unknown")")
            } else {
                print("Error: \(response.error ?? "unknown error")")
                exit(1)
            }
        }
    }

default:
    printUsage()
    exit(1)
}
```

- [ ] **Step 3: Verify it compiles**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift build 2>&1`
Expected: Build succeeds

- [ ] **Step 4: Commit**

```bash
git add claude-bridge/Sources/ClaudeBridge/UnixSocketHandler.swift claude-bridge/Sources/ClaudeBridge/main.swift
git commit -m "feat(bridge): add Unix socket handler and CLI entry point (serve/start)"
```

---

## Task 9: Integration Test — Server End-to-End

**Files:**
- Create: `claude-bridge/Tests/ClaudeBridgeTests/WebSocketIntegrationTests.swift`

- [ ] **Step 1: Write integration tests**

```swift
// Tests/ClaudeBridgeTests/WebSocketIntegrationTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("WebSocket Integration Tests")
struct WebSocketIntegrationTests {
    @Test("session.list returns empty on fresh server")
    func emptySessionList() async throws {
        let manager = SessionManager()
        let handler = WebSocketHandler(sessionManager: manager, token: "test-token")

        // Simulate sending session.list and verify the response
        let request = ClientMessage.sessionList(requestId: "r1")
        let requestData = try JSONEncoder().encode(request)
        let requestJSON = String(data: requestData, encoding: .utf8)!

        // For now, verify encoding round-trip
        let decoded = try JSONDecoder().decode(ClientMessage.self, from: requestData)
        if case .sessionList(let rid) = decoded {
            #expect(rid == "r1")
        } else {
            Issue.record("Expected sessionList")
        }

        // Verify SessionManager returns empty
        let sessions = manager.listSessions()
        #expect(sessions.isEmpty)
    }

    @Test("full session lifecycle")
    func sessionLifecycle() async throws {
        let manager = SessionManager()
        let id = try manager.createSession(command: "/bin/echo", arguments: ["integration test"], workingDirectory: "/tmp")

        try await Task.sleep(for: .milliseconds(500))

        let sessions = manager.listSessions()
        #expect(sessions.count == 1)
        #expect(sessions[0].id == id)

        let session = manager.getSession(id: id)!
        let output = session.scrollback
        #expect(output.contains { $0.contains("integration test") })
    }

    @Test("unix socket handler creates session")
    func unixSocketCreatesSession() async throws {
        let manager = SessionManager()
        let handler = UnixSocketHandler(sessionManager: manager, claudePath: "/bin/echo")

        let request = """
        {"command":"start","cwd":"/tmp"}
        """.data(using: .utf8)!

        let responseData = handler.handleConnection(request)
        struct StartResponse: Codable {
            let ok: Bool
            let sessionId: String?
        }
        let response = try JSONDecoder().decode(StartResponse.self, from: responseData)
        #expect(response.ok == true)
        #expect(response.sessionId != nil)
        #expect(manager.listSessions().count == 1)
    }
}
```

- [ ] **Step 2: Run all tests**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift test 2>&1`
Expected: All tests pass

- [ ] **Step 3: Commit**

```bash
git add claude-bridge/Tests/ClaudeBridgeTests/WebSocketIntegrationTests.swift
git commit -m "test(bridge): add integration tests for session lifecycle"
```

---

## Task 10: iOS App — Project Setup & Shared Models

**Files:**
- Create: `claude-remote/ClaudeRemote/ClaudeRemoteApp.swift`
- Create: `claude-remote/ClaudeRemote/Models/Session.swift`
- Create: `claude-remote/ClaudeRemote/Models/Message.swift`

**Note:** Xcode is not installed. All iOS tasks create source files only — no compilation or test execution until Xcode is installed. Test files are written alongside source files so they're ready to run once the Xcode project is created. The `.xcodeproj` will need to be created in Xcode or via `xcodegen`/`tuist` later.

- [ ] **Step 1: Create app entry point**

```swift
// claude-remote/ClaudeRemote/ClaudeRemoteApp.swift
import SwiftUI

@main
struct ClaudeRemoteApp: App {
    @StateObject private var sessionStore = SessionStore()

    var body: some Scene {
        WindowGroup {
            ConnectionView()
                .environmentObject(sessionStore)
        }
    }
}
```

- [ ] **Step 2: Create Session model**

```swift
// claude-remote/ClaudeRemote/Models/Session.swift
import Foundation

struct Session: Identifiable, Codable {
    let id: String
    var status: String
    let cwd: String
    var preview: String

    var isRunning: Bool { status == "running" }
}
```

- [ ] **Step 3: Create Message types (mirrors server)**

```swift
// claude-remote/ClaudeRemote/Models/Message.swift
import Foundation

enum ClientMessage {
    case sessionList(requestId: String)
    case sessionAttach(requestId: String, sessionId: String)
    case sessionDetach(requestId: String, sessionId: String)
    case sessionInput(requestId: String, sessionId: String, data: Data)
    case sessionSignal(requestId: String, sessionId: String, signal: String)
    case sessionResize(requestId: String, sessionId: String, cols: Int, rows: Int)

    func toJSON() -> String {
        var dict: [String: Any] = [:]
        switch self {
        case .sessionList(let rid):
            dict = ["type": "session.list", "requestId": rid]
        case .sessionAttach(let rid, let sid):
            dict = ["type": "session.attach", "requestId": rid, "sessionId": sid]
        case .sessionDetach(let rid, let sid):
            dict = ["type": "session.detach", "requestId": rid, "sessionId": sid]
        case .sessionInput(let rid, let sid, let data):
            dict = ["type": "session.input", "requestId": rid, "sessionId": sid, "data": data.base64EncodedString()]
        case .sessionSignal(let rid, let sid, let signal):
            dict = ["type": "session.signal", "requestId": rid, "sessionId": sid, "signal": signal]
        case .sessionResize(let rid, let sid, let cols, let rows):
            dict = ["type": "session.resize", "requestId": rid, "sessionId": sid, "cols": cols, "rows": rows]
        }
        let data = try! JSONSerialization.data(withJSONObject: dict)
        return String(data: data, encoding: .utf8)!
    }
}

enum ServerMessage {
    case sessionListResponse(requestId: String, sessions: [Session])
    case sessionOutput(sessionId: String, data: Data)
    case sessionStatus(sessionId: String, status: String)
    case sessionAttached(requestId: String, sessionId: String)
    case sessionDetached(requestId: String, sessionId: String)
    case error(requestId: String?, sessionId: String?, originType: String?, message: String)
    case serverShutdown(message: String)

    static func parse(_ text: String) -> ServerMessage? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return nil }

        switch type {
        case "session.list.response":
            guard let rid = json["requestId"] as? String,
                  let sessionsData = try? JSONSerialization.data(withJSONObject: json["sessions"] ?? []),
                  let sessions = try? JSONDecoder().decode([Session].self, from: sessionsData) else { return nil }
            return .sessionListResponse(requestId: rid, sessions: sessions)
        case "session.output":
            guard let sid = json["sessionId"] as? String,
                  let b64 = json["data"] as? String,
                  let outputData = Data(base64Encoded: b64) else { return nil }
            return .sessionOutput(sessionId: sid, data: outputData)
        case "session.status":
            guard let sid = json["sessionId"] as? String,
                  let status = json["status"] as? String else { return nil }
            return .sessionStatus(sessionId: sid, status: status)
        case "session.attached":
            guard let rid = json["requestId"] as? String,
                  let sid = json["sessionId"] as? String else { return nil }
            return .sessionAttached(requestId: rid, sessionId: sid)
        case "session.detached":
            guard let rid = json["requestId"] as? String,
                  let sid = json["sessionId"] as? String else { return nil }
            return .sessionDetached(requestId: rid, sessionId: sid)
        case "error":
            let msg = json["message"] as? String ?? "Unknown error"
            return .error(
                requestId: json["requestId"] as? String,
                sessionId: json["sessionId"] as? String,
                originType: json["originType"] as? String,
                message: msg
            )
        case "server.shutdown":
            let msg = json["message"] as? String ?? "Server shutting down"
            return .serverShutdown(message: msg)
        default:
            return nil
        }
    }
}
```

- [ ] **Step 4: Commit**

```bash
git add claude-remote/
git commit -m "feat(remote): add iOS app scaffold with shared models"
```

---

## Task 11: iOS App — Keychain & WebSocket Services

**Files:**
- Create: `claude-remote/ClaudeRemote/Services/KeychainService.swift`
- Create: `claude-remote/ClaudeRemote/Services/WebSocketClient.swift`
- Create: `claude-remote/ClaudeRemote/Services/SessionStore.swift`

- [ ] **Step 1: Implement KeychainService**

```swift
// claude-remote/ClaudeRemote/Services/KeychainService.swift
import Foundation
import Security

enum KeychainService {
    private static let service = "com.claude-remote.bridge"

    static func save(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
```

- [ ] **Step 2: Implement WebSocketClient**

```swift
// claude-remote/ClaudeRemote/Services/WebSocketClient.swift
import Foundation

@MainActor
class WebSocketClient: ObservableObject {
    @Published var isConnected = false
    @Published var lastError: String?

    private var webSocketTask: URLSessionWebSocketTask?
    private var session: URLSession?
    private var onMessage: ((ServerMessage) -> Void)?
    private var reconnectAttempts = 0
    private var maxReconnectAttempts = 10
    private var shouldReconnect = true
    private var host: String = ""
    private var token: String = ""

    func connect(host: String, token: String, onMessage: @escaping (ServerMessage) -> Void) {
        self.host = host
        self.token = token
        self.onMessage = onMessage
        self.shouldReconnect = true
        self.reconnectAttempts = 0
        doConnect()
    }

    func disconnect() {
        shouldReconnect = false
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        isConnected = false
    }

    func send(_ message: ClientMessage) {
        let text = message.toJSON()
        webSocketTask?.send(.string(text)) { [weak self] error in
            if let error = error {
                Task { @MainActor in
                    self?.lastError = "Send failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func doConnect() {
        guard let url = URL(string: "ws://\(host):8765") else {
            lastError = "Invalid host"
            return
        }

        var request = URLRequest(url: url)
        request.addValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let session = URLSession(configuration: .default)
        self.session = session
        let task = session.webSocketTask(with: request)
        self.webSocketTask = task
        task.resume()

        isConnected = true
        lastError = nil
        reconnectAttempts = 0
        receiveLoop()
    }

    private func receiveLoop() {
        webSocketTask?.receive { [weak self] result in
            Task { @MainActor in
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        if let serverMsg = ServerMessage.parse(text) {
                            if case .serverShutdown = serverMsg {
                                self?.shouldReconnect = false
                                self?.lastError = "Bridge shutting down"
                                self?.isConnected = false
                                return
                            }
                            self?.onMessage?(serverMsg)
                        }
                    default:
                        break
                    }
                    self?.receiveLoop()

                case .failure(let error):
                    self?.isConnected = false
                    self?.lastError = error.localizedDescription
                    self?.attemptReconnect()
                }
            }
        }
    }

    private func attemptReconnect() {
        guard shouldReconnect, reconnectAttempts < maxReconnectAttempts else { return }
        reconnectAttempts += 1
        let delay = min(pow(2.0, Double(reconnectAttempts)), 30.0)
        Task {
            try? await Task.sleep(for: .seconds(delay))
            await MainActor.run {
                if self.shouldReconnect {
                    self.doConnect()
                }
            }
        }
    }
}
```

- [ ] **Step 3: Implement SessionStore**

```swift
// claude-remote/ClaudeRemote/Services/SessionStore.swift
import Foundation

@MainActor
class SessionStore: ObservableObject {
    @Published var sessions: [Session] = []
    @Published var sessionOutputs: [String: String] = [:] // sessionId -> accumulated output text

    let client = WebSocketClient()
    private var requestCounter = 0

    func connect(host: String, token: String) {
        client.connect(host: host, token: token) { [weak self] message in
            Task { @MainActor in
                self?.handleMessage(message)
            }
        }
    }

    func disconnect() {
        client.disconnect()
        sessions = []
        sessionOutputs = [:]
    }

    func refreshSessions() {
        client.send(.sessionList(requestId: nextRequestId()))
    }

    func attach(sessionId: String) {
        client.send(.sessionAttach(requestId: nextRequestId(), sessionId: sessionId))
    }

    func detach(sessionId: String) {
        client.send(.sessionDetach(requestId: nextRequestId(), sessionId: sessionId))
    }

    func sendInput(sessionId: String, text: String) {
        let data = Data((text + "\n").utf8)
        client.send(.sessionInput(requestId: nextRequestId(), sessionId: sessionId, data: data))
    }

    func sendInterrupt(sessionId: String) {
        client.send(.sessionSignal(requestId: nextRequestId(), sessionId: sessionId, signal: "SIGINT"))
    }

    private func handleMessage(_ message: ServerMessage) {
        switch message {
        case .sessionListResponse(_, let newSessions):
            sessions = newSessions

        case .sessionOutput(let sessionId, let data):
            let text = String(data: data, encoding: .utf8) ?? ""
            sessionOutputs[sessionId, default: ""] += text

        case .sessionStatus(let sessionId, let status):
            if let index = sessions.firstIndex(where: { $0.id == sessionId }) {
                sessions[index].status = status
            } else {
                // New session appeared
                refreshSessions()
            }

        case .sessionAttached(_, _):
            break // UI can react via published state

        case .sessionDetached(_, _):
            break

        case .error(_, _, _, let message):
            client.lastError = message

        case .serverShutdown:
            break // handled in WebSocketClient
        }
    }

    private func nextRequestId() -> String {
        requestCounter += 1
        return "req-\(requestCounter)"
    }
}
```

- [ ] **Step 4: Commit**

```bash
git add claude-remote/ClaudeRemote/Services/
git commit -m "feat(remote): add Keychain, WebSocket client, and SessionStore services"
```

---

## Task 12: iOS App — ANSI Parser

**Files:**
- Create: `claude-remote/ClaudeRemote/Utilities/ANSIParser.swift`
- Create: `claude-remote/ClaudeRemoteTests/ANSIParserTests.swift`

- [ ] **Step 1: Write ANSI parser tests**

```swift
// claude-remote/ClaudeRemoteTests/ANSIParserTests.swift
import Testing
import Foundation
@testable import ClaudeRemote

@Suite("ANSIParser Tests")
struct ANSIParserTests {
    @Test("plain text passes through")
    func plainText() {
        let result = ANSIParser.parse("Hello, world!")
        #expect(result.characters.map { String($0) }.joined() == "Hello, world!")
    }

    @Test("strips unknown escape sequences")
    func stripsUnknown() {
        let result = ANSIParser.parse("Hello\u{1b}[999mWorld")
        let text = result.characters.map { String($0) }.joined()
        #expect(text == "HelloWorld")
    }

    @Test("handles bold text")
    func boldText() {
        let result = ANSIParser.parse("\u{1b}[1mBold\u{1b}[0m Normal")
        let text = result.characters.map { String($0) }.joined()
        #expect(text == "Bold Normal")
    }

    @Test("handles color codes")
    func colorCodes() {
        let result = ANSIParser.parse("\u{1b}[31mRed\u{1b}[0m")
        let text = result.characters.map { String($0) }.joined()
        #expect(text == "Red")
    }

    @Test("handles empty string")
    func emptyString() {
        let result = ANSIParser.parse("")
        #expect(result.characters.count == 0)
    }
}
```

- [ ] **Step 2: Implement ANSIParser**

```swift
// claude-remote/ClaudeRemote/Utilities/ANSIParser.swift
import Foundation
import SwiftUI

enum ANSIParser {
    static func parse(_ input: String) -> AttributedString {
        var result = AttributedString()
        var currentAttributes = AttributeContainer()
        var i = input.startIndex

        while i < input.endIndex {
            if input[i] == "\u{1b}" {
                // Check for CSI sequence: ESC [
                let next = input.index(after: i)
                if next < input.endIndex && input[next] == "[" {
                    // Parse CSI parameters
                    var paramStart = input.index(after: next)
                    var paramEnd = paramStart
                    while paramEnd < input.endIndex &&
                          (input[paramEnd].isNumber || input[paramEnd] == ";") {
                        paramEnd = input.index(after: paramEnd)
                    }
                    if paramEnd < input.endIndex {
                        let command = input[paramEnd]
                        if command == "m" {
                            // SGR sequence
                            let params = String(input[paramStart..<paramEnd])
                            currentAttributes = applySGR(params, to: currentAttributes)
                        }
                        i = input.index(after: paramEnd)
                    } else {
                        i = paramEnd
                    }
                } else {
                    // Skip non-CSI escape
                    i = next < input.endIndex ? input.index(after: next) : next
                }
            } else {
                var attributed = AttributedString(String(input[i]))
                attributed.mergeAttributes(currentAttributes)
                result.append(attributed)
                i = input.index(after: i)
            }
        }

        return result
    }

    private static func applySGR(_ params: String, to attrs: AttributeContainer) -> AttributeContainer {
        var attrs = attrs
        let codes = params.isEmpty ? [0] : params.split(separator: ";").compactMap { Int($0) }

        var i = 0
        while i < codes.count {
            let code = codes[i]
            switch code {
            case 0: // Reset
                attrs = AttributeContainer()
            case 1: // Bold
                attrs.font = .system(.body).bold()
            case 3: // Italic
                attrs.font = .system(.body).italic()
            case 4: // Underline
                attrs.underlineStyle = .single
            case 30: attrs.foregroundColor = .black
            case 31: attrs.foregroundColor = .red
            case 32: attrs.foregroundColor = .green
            case 33: attrs.foregroundColor = .yellow
            case 34: attrs.foregroundColor = .blue
            case 35: attrs.foregroundColor = .purple
            case 36: attrs.foregroundColor = .cyan
            case 37: attrs.foregroundColor = .white
            case 90: attrs.foregroundColor = .gray
            case 91: attrs.foregroundColor = Color(.systemRed)
            case 92: attrs.foregroundColor = Color(.systemGreen)
            case 93: attrs.foregroundColor = Color(.systemYellow)
            case 94: attrs.foregroundColor = Color(.systemBlue)
            case 95: attrs.foregroundColor = Color(.systemPurple)
            case 96: attrs.foregroundColor = Color(.systemCyan)
            default:
                break
            }
            i += 1
        }
        return attrs
    }
}
```

- [ ] **Step 3: Commit**

```bash
git add claude-remote/ClaudeRemote/Utilities/ claude-remote/ClaudeRemoteTests/
git commit -m "feat(remote): add ANSI escape code parser with tests"
```

---

## Task 13: iOS App — Connection View

**Files:**
- Create: `claude-remote/ClaudeRemote/Views/ConnectionView.swift`

- [ ] **Step 1: Implement ConnectionView**

```swift
// claude-remote/ClaudeRemote/Views/ConnectionView.swift
import SwiftUI

struct ConnectionView: View {
    @EnvironmentObject var sessionStore: SessionStore
    @State private var host: String = KeychainService.load(key: "host") ?? ""
    @State private var token: String = KeychainService.load(key: "token") ?? ""
    @State private var isConnecting = false

    var body: some View {
        NavigationStack {
            if sessionStore.client.isConnected {
                SessionsListView()
            } else {
                connectForm
            }
        }
    }

    private var connectForm: some View {
        Form {
            Section("Bridge Connection") {
                TextField("Tailscale IP (e.g., 100.64.0.1)", text: $host)
                    .textContentType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)

                SecureField("Auth Token", text: $token)
                    .textContentType(.password)
                    .autocapitalization(.none)
            }

            Section {
                Button(action: connect) {
                    if isConnecting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Connect")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(host.isEmpty || token.isEmpty || isConnecting)
            }

            if let error = sessionStore.client.lastError {
                Section {
                    Text(error)
                        .foregroundColor(.red)
                        .font(.caption)
                }
            }
        }
        .navigationTitle("Claude Remote")
    }

    private func connect() {
        isConnecting = true
        KeychainService.save(key: "host", value: host)
        KeychainService.save(key: "token", value: token)
        sessionStore.connect(host: host, token: token)

        // Give connection a moment, then refresh
        Task {
            try? await Task.sleep(for: .seconds(1))
            sessionStore.refreshSessions()
            isConnecting = false
        }
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add claude-remote/ClaudeRemote/Views/ConnectionView.swift
git commit -m "feat(remote): add connection view with Keychain persistence"
```

---

## Task 14: iOS App — Sessions List View

**Files:**
- Create: `claude-remote/ClaudeRemote/Views/SessionsListView.swift`

- [ ] **Step 1: Implement SessionsListView**

```swift
// claude-remote/ClaudeRemote/Views/SessionsListView.swift
import SwiftUI

struct SessionsListView: View {
    @EnvironmentObject var sessionStore: SessionStore

    var body: some View {
        List {
            if sessionStore.sessions.isEmpty {
                ContentUnavailableView(
                    "No Sessions",
                    systemImage: "terminal",
                    description: Text("Start a session on your Mac with:\nclaude-bridge start <directory>")
                )
            } else {
                ForEach(sortedSessions) { session in
                    NavigationLink(destination: SessionView(sessionId: session.id)) {
                        SessionRow(session: session)
                    }
                }
            }
        }
        .navigationTitle("Sessions")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Disconnect") {
                    sessionStore.disconnect()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: { sessionStore.refreshSessions() }) {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .refreshable {
            sessionStore.refreshSessions()
        }
    }

    private var sortedSessions: [Session] {
        sessionStore.sessions.sorted { a, b in
            if a.isRunning != b.isRunning { return a.isRunning }
            return a.id < b.id
        }
    }
}

struct SessionRow: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(shortenPath(session.cwd))
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                StatusBadge(status: session.status)
            }
            if !session.preview.isEmpty {
                Text(session.preview)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    private func shortenPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

struct StatusBadge: View {
    let status: String

    var body: some View {
        Text(status)
            .font(.caption2)
            .fontWeight(.medium)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(status == "running" ? Color.green.opacity(0.2) : Color.gray.opacity(0.2))
            .foregroundColor(status == "running" ? .green : .gray)
            .clipShape(Capsule())
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add claude-remote/ClaudeRemote/Views/SessionsListView.swift
git commit -m "feat(remote): add sessions list view with status badges"
```

---

## Task 15: iOS App — Session View (Terminal)

**Files:**
- Create: `claude-remote/ClaudeRemote/Views/SessionView.swift`

- [ ] **Step 1: Implement SessionView**

```swift
// claude-remote/ClaudeRemote/Views/SessionView.swift
import SwiftUI

struct SessionView: View {
    @EnvironmentObject var sessionStore: SessionStore
    let sessionId: String
    @State private var inputText = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Terminal output
            ScrollViewReader { proxy in
                ScrollView {
                    let output = sessionStore.sessionOutputs[sessionId] ?? ""
                    Text(ANSIParser.parse(output))
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .id("output-bottom")
                }
                .onChange(of: sessionStore.sessionOutputs[sessionId]) {
                    withAnimation {
                        proxy.scrollTo("output-bottom", anchor: .bottom)
                    }
                }
            }
            .background(Color(.systemBackground))

            Divider()

            // Input bar
            HStack(spacing: 8) {
                Button(action: { sessionStore.sendInterrupt(sessionId: sessionId) }) {
                    Image(systemName: "stop.circle.fill")
                        .foregroundColor(.red)
                        .font(.title2)
                }

                TextField("Send a prompt...", text: $inputText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .focused($inputFocused)
                    .onSubmit { sendInput() }
                    .submitLabel(.send)

                Button(action: sendInput) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(inputText.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground))
        }
        .navigationTitle(currentSession?.cwd.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let session = currentSession {
                    StatusBadge(status: session.status)
                }
            }
        }
        .onAppear {
            sessionStore.attach(sessionId: sessionId)
        }
        .onDisappear {
            sessionStore.detach(sessionId: sessionId)
        }
    }

    private var currentSession: Session? {
        sessionStore.sessions.first { $0.id == sessionId }
    }

    private func sendInput() {
        guard !inputText.isEmpty else { return }
        sessionStore.sendInput(sessionId: sessionId, text: inputText)
        inputText = ""
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add claude-remote/ClaudeRemote/Views/SessionView.swift
git commit -m "feat(remote): add session terminal view with input bar and interrupt"
```

---

## Task 16: Manual End-to-End Test

- [ ] **Step 1: Build the server**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && swift build 2>&1`
Expected: Build succeeds

- [ ] **Step 2: Start the server**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && .build/debug/ClaudeBridge serve`
Expected: Prints auth token and "WebSocket server listening on 0.0.0.0:8765"

- [ ] **Step 3: Start a test session in another terminal**

Run: `cd /Users/prakhar/work/claude-app/claude-bridge && .build/debug/ClaudeBridge start /tmp`
Expected: Prints "Session started: <uuid>"

- [ ] **Step 4: Test with websocat or wscat (if available)**

Run: `wscat -c ws://localhost:8765 -H "Authorization: Bearer <token>"` then type: `{"type":"session.list","requestId":"1"}`
Expected: Receive a `session.list.response` with the session from step 3

- [ ] **Step 5: Commit any fixes needed**

```bash
git add -A
git commit -m "fix(bridge): address issues found during manual testing"
```
