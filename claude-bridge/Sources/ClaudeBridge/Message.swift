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
