import SwiftUI

struct SessionView: View {
    @EnvironmentObject var sessionStore: SessionStore
    let sessionId: String
    @State private var inputText = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    let output = sessionStore.sessionOutputs[sessionId] ?? AttributedString()
                    Text(output)
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .id("output-bottom")
                }
                .onChange(of: sessionStore.sessionOutputs[sessionId]) {
                    withAnimation {
                        proxy.scrollTo("output-bottom", anchor: .bottom)
                    }
                }
            }
            .background(Color(.systemBackground))

            Divider()

            // Arrow keys + Enter for interactive prompts (selection dialogs, confirmations)
            HStack(spacing: 0) {
                Group {
                    arrowButton(symbol: "arrow.up",   key: [0x1B, 0x5B, 0x41])
                    arrowButton(symbol: "arrow.down",  key: [0x1B, 0x5B, 0x42])
                    arrowButton(symbol: "arrow.left",  key: [0x1B, 0x5B, 0x44])
                    arrowButton(symbol: "arrow.right", key: [0x1B, 0x5B, 0x43])
                }
                Spacer()
                Button(action: { sendRaw([0x0D]) }) {
                    Label("Enter", systemImage: "return")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(.tertiarySystemBackground))

            Divider()

            HStack(spacing: 8) {
                Button(action: { sessionStore.sendInterrupt(sessionId: sessionId) }) {
                    Image(systemName: "stop.circle.fill")
                        .foregroundColor(.red)
                        .font(.title2)
                }

                TextField("Send a prompt...", text: $inputText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .focused($inputFocused)
                    .onSubmit { sendInput() }
                    .submitLabel(.send)

                Button(action: sendInput) {
                    Image(systemName: inputText.isEmpty ? "return" : "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(inputText.isEmpty ? .secondary : .accentColor)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground))
        }
        .navigationTitle(currentSession?.cwd.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let session = currentSession {
                    StatusBadge(status: session.status)
                }
            }
        }
        .onAppear {
            sessionStore.attach(sessionId: sessionId)
        }
        .onDisappear {
            sessionStore.detach(sessionId: sessionId)
        }
    }

    // MARK: - Helpers

    private var currentSession: Session? {
        sessionStore.sessions.first { $0.id == sessionId }
    }

    private func arrowButton(symbol: String, key: [UInt8]) -> some View {
        Button(action: { sendRaw(key) }) {
            Image(systemName: symbol)
                .font(.body)
                .frame(width: 44, height: 36)
                .background(Color(.tertiarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .padding(.trailing, 4)
    }

    private func sendRaw(_ bytes: [UInt8]) {
        sessionStore.sendRaw(sessionId: sessionId, data: Data(bytes))
    }

    private func sendInput() {
        sessionStore.sendInput(sessionId: sessionId, text: inputText)
        inputText = ""
    }
}
