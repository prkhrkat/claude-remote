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
