import Foundation

struct Session: Identifiable, Codable {
    let id: String
    var status: String
    let cwd: String
    var preview: String

    var isRunning: Bool { status == "running" }
}
