// Tests/ClaudeBridgeTests/PTYSessionTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("PTYSession Tests")
struct PTYSessionTests {
    @Test("spawns process and reads output")
    func spawnAndRead() async throws {
        let session = try PTYSession(
            id: "test-1",
            command: "/bin/echo",
            arguments: ["hello from pty"],
            workingDirectory: "/tmp"
        )
        // Give the process time to produce output
        try await Task.sleep(for: .milliseconds(500))
        let output = session.scrollback
        #expect(output.contains { $0.contains("hello from pty") })
        #expect(session.cwd == "/tmp")
    }

    @Test("writes input to process")
    func writeInput() async throws {
        let session = try PTYSession(
            id: "test-2",
            command: "/bin/cat",
            arguments: [],
            workingDirectory: "/tmp"
        )
        try session.write(Data("test input\n".utf8))
        try await Task.sleep(for: .milliseconds(500))
        let output = session.scrollback
        #expect(output.contains { $0.contains("test input") })
        session.sendSignal(SIGTERM)
    }

    @Test("detects process exit")
    func processExit() async throws {
        let session = try PTYSession(
            id: "test-3",
            command: "/bin/echo",
            arguments: ["done"],
            workingDirectory: "/tmp"
        )
        try await Task.sleep(for: .seconds(1))
        #expect(session.isRunning == false)
    }

    @Test("sends signal to process")
    func sendSignal() async throws {
        // /bin/cat will hang waiting for input — we SIGTERM it
        let session = try PTYSession(
            id: "test-4",
            command: "/bin/cat",
            arguments: [],
            workingDirectory: "/tmp"
        )
        #expect(session.isRunning == true)
        session.sendSignal(SIGTERM)
        try await Task.sleep(for: .milliseconds(500))
        #expect(session.isRunning == false)
    }
}
