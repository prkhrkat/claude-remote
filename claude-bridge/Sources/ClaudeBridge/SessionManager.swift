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
            guard let self else { return }
            self.onSessionStatusChange?(id, "ended")
            self.lock.lock()
            self.sessions.removeValue(forKey: id)
            self.lock.unlock()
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
