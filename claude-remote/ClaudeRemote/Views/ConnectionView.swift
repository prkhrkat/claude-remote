import SwiftUI

struct ConnectionView: View {
    @EnvironmentObject var sessionStore: SessionStore
    @State private var host: String = KeychainService.load(key: "host") ?? ""
    @State private var token: String = KeychainService.load(key: "token") ?? ""
    @State private var isConnecting = false

    var body: some View {
        NavigationStack {
            if sessionStore.client.isConnected {
                SessionsListView()
            } else {
                connectForm
            }
        }
    }

    private var connectForm: some View {
        Form {
            Section("Bridge Connection") {
                TextField("Tailscale IP (e.g., 100.64.0.1)", text: $host)
                    .textContentType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)

                SecureField("Auth Token", text: $token)
                    .textContentType(.password)
                    .autocapitalization(.none)
            }

            Section {
                Button(action: connect) {
                    if isConnecting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Connect")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(host.isEmpty || token.isEmpty || isConnecting)
            }

            if let error = sessionStore.client.lastError {
                Section {
                    Text(error)
                        .foregroundColor(.red)
                        .font(.caption)
                }
            }
        }
        .navigationTitle("Claude Remote")
    }

    private func connect() {
        isConnecting = true
        KeychainService.save(key: "host", value: host)
        KeychainService.save(key: "token", value: token)
        sessionStore.connect(host: host, token: token)

        Task {
            try? await Task.sleep(for: .seconds(1))
            sessionStore.refreshSessions()
            isConnecting = false
        }
    }
}
