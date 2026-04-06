import SwiftUI

struct SessionsListView: View {
    @EnvironmentObject var sessionStore: SessionStore

    var body: some View {
        List {
            if sessionStore.sessions.isEmpty {
                ContentUnavailableView(
                    "No Sessions",
                    systemImage: "terminal",
                    description: Text("Start a session on your Mac with:\nclaude-bridge start <directory>")
                )
            } else {
                ForEach(sortedSessions) { session in
                    NavigationLink(destination: SessionView(sessionId: session.id)) {
                        SessionRow(session: session)
                    }
                }
            }
        }
        .navigationTitle("Sessions")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Disconnect") {
                    sessionStore.disconnect()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: { sessionStore.refreshSessions() }) {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .refreshable {
            sessionStore.refreshSessions()
        }
    }

    private var sortedSessions: [Session] {
        sessionStore.sessions.sorted { a, b in
            if a.isRunning != b.isRunning { return a.isRunning }
            return a.id < b.id
        }
    }
}

struct SessionRow: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(shortenPath(session.cwd))
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                StatusBadge(status: session.status)
            }
            if !session.preview.isEmpty {
                Text(session.preview)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    private func shortenPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

struct StatusBadge: View {
    let status: String

    var body: some View {
        Text(status)
            .font(.caption2)
            .fontWeight(.medium)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(status == "running" ? Color.green.opacity(0.2) : Color.gray.opacity(0.2))
            .foregroundColor(status == "running" ? .green : .gray)
            .clipShape(Capsule())
    }
}
