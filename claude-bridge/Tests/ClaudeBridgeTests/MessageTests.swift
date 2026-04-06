// Tests/ClaudeBridgeTests/MessageTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("Message Tests")
struct MessageTests {
    @Test("encode session.list client message")
    func encodeSessionList() throws {
        let msg = ClientMessage.sessionList(requestId: "r1")
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["type"] as? String == "session.list")
        #expect(json["requestId"] as? String == "r1")
    }

    @Test("encode session.input client message with base64 data")
    func encodeSessionInput() throws {
        let inputData = Data("hello\n".utf8)
        let msg = ClientMessage.sessionInput(requestId: "r2", sessionId: "s1", data: inputData)
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["type"] as? String == "session.input")
        #expect(json["data"] as? String == inputData.base64EncodedString())
    }

    @Test("decode client message from JSON")
    func decodeClientMessage() throws {
        let json = """
        {"type":"session.attach","requestId":"r3","sessionId":"abc-123"}
        """.data(using: .utf8)!
        let msg = try JSONDecoder().decode(ClientMessage.self, from: json)
        if case .sessionAttach(let rid, let sid) = msg {
            #expect(rid == "r3")
            #expect(sid == "abc-123")
        } else {
            Issue.record("Expected sessionAttach")
        }
    }

    @Test("encode server response")
    func encodeServerMessage() throws {
        let msg = ServerMessage.sessionOutput(sessionId: "s1", data: Data([0x1b, 0x5b, 0x31, 0x6d]))
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["type"] as? String == "session.output")
        #expect(json["sessionId"] as? String == "s1")
    }

    @Test("encode error with context")
    func encodeError() throws {
        let msg = ServerMessage.error(requestId: "r5", sessionId: "s1", originType: "session.input", message: "Session not found")
        let data = try JSONEncoder().encode(msg)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(json["originType"] as? String == "session.input")
    }
}
