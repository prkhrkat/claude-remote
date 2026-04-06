import Foundation

@MainActor
class SessionStore: ObservableObject {
    @Published var sessions: [Session] = []
    @Published var sessionOutputs: [String: String] = [:]

    let client = WebSocketClient()
    private var requestCounter = 0

    func connect(host: String, token: String) {
        client.connect(host: host, token: token) { [weak self] message in
            Task { @MainActor in
                self?.handleMessage(message)
            }
        }
        refreshSessions()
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
                refreshSessions()
            }
        case .sessionAttached(_, _):
            break
        case .sessionDetached(_, _):
            break
        case .error(_, _, _, let message):
            client.lastError = message
        case .serverShutdown:
            break
        }
    }

    private func nextRequestId() -> String {
        requestCounter += 1
        return "req-\(requestCounter)"
    }
}
