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
