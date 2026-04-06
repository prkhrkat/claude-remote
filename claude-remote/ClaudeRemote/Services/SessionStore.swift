import Foundation
import SwiftUI

@MainActor
class SessionStore: ObservableObject {
    @Published var sessions: [Session] = []
    @Published var sessionOutputs: [String: AttributedString] = [:]

    let client = WebSocketClient()
    private var requestCounter = 0
    private var terminalStates: [String: TerminalState] = [:]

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
        terminalStates = [:]
    }

    func refreshSessions() {
        client.send(.sessionList(requestId: nextRequestId()))
    }

    func attach(sessionId: String) {
        if terminalStates[sessionId] == nil {
            terminalStates[sessionId] = TerminalState()
        }
        client.send(.sessionAttach(requestId: nextRequestId(), sessionId: sessionId))
        // Tell the server (and Claude Code) our terminal dimensions so it renders correctly
        client.send(.sessionResize(requestId: nextRequestId(), sessionId: sessionId, cols: 80, rows: 24))
    }

    func detach(sessionId: String) {
        client.send(.sessionDetach(requestId: nextRequestId(), sessionId: sessionId))
    }

    func sendInput(sessionId: String, text: String) {
        let data = Data((text + "\n").utf8)
        client.send(.sessionInput(requestId: nextRequestId(), sessionId: sessionId, data: data))
    }

    func sendRaw(sessionId: String, data: Data) {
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
            let terminal: TerminalState
            if let existing = terminalStates[sessionId] {
                terminal = existing
            } else {
                terminal = TerminalState()
                terminalStates[sessionId] = terminal
            }
            terminal.process(text)
            sessionOutputs[sessionId] = terminal.toAttributedString()

        case .sessionStatus(let sessionId, let status):
            if let index = sessions.firstIndex(where: { $0.id == sessionId }) {
                sessions[index].status = status
            } else {
                refreshSessions()
            }
            if status == "ended" {
                terminalStates.removeValue(forKey: sessionId)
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
