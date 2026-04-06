// Sources/ClaudeBridge/UnixSocketHandler.swift
import Foundation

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
