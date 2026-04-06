import SwiftUI

@main
struct ClaudeRemoteApp: App {
    @StateObject private var sessionStore = SessionStore()

    var body: some Scene {
        WindowGroup {
            ConnectionView()
                .environmentObject(sessionStore)
        }
    }
}
