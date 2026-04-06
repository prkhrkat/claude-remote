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
                    let output = sessionStore.sessionOutputs[sessionId] ?? ""
                    Text(ANSIParser.parse(output))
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
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(inputText.isEmpty)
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

    private var currentSession: Session? {
        sessionStore.sessions.first { $0.id == sessionId }
    }

    private func sendInput() {
        guard !inputText.isEmpty else { return }
        sessionStore.sendInput(sessionId: sessionId, text: inputText)
        inputText = ""
    }
}
