// Sources/ClaudeBridge/Auth.swift
import Foundation
#if canImport(Security)
import Security
#endif

public enum Auth {
    private static let configDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-bridge")
    private static let tokenFile = configDir.appendingPathComponent("token")

    public static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func validate(provided: String, expected: String) -> Bool {
        guard !provided.isEmpty, !expected.isEmpty else { return false }
        // Constant-time comparison
        guard provided.count == expected.count else { return false }
        var result: UInt8 = 0
        for (a, b) in zip(provided.utf8, expected.utf8) {
            result |= a ^ b
        }
        return result == 0
    }

    public static func loadOrCreateToken() throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: tokenFile.path) {
            let token = try String(contentsOf: tokenFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty { return token }
        }
        try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        let token = generateToken()
        try token.write(to: tokenFile, atomically: true, encoding: .utf8)
        // Restrict permissions to owner only
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
        return token
    }
}
