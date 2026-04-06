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
