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
