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
