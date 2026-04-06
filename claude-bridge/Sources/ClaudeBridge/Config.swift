// Sources/ClaudeBridge/Config.swift
import Foundation

public struct Config: Codable, Sendable {
    public var host: String
    public var port: Int
    public var socketPath: String

    public static let defaultConfig = Config(
        host: "0.0.0.0",
        port: 8765,
        socketPath: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude-bridge/bridge.sock").path
    )

    private static let configDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-bridge")
    private static let configFile = configDir.appendingPathComponent("config.json")

    public static func load() -> Config {
        guard let data = try? Data(contentsOf: configFile),
              let config = try? JSONDecoder().decode(Config.self, from: data) else {
            return .defaultConfig
        }
        return config
    }

    public func save() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Config.configDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let data = try encoder.encode(self)
        try data.write(to: Config.configFile)
    }
}
