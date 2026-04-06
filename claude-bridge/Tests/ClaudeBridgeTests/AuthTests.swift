// Tests/ClaudeBridgeTests/AuthTests.swift
import Testing
import Foundation
@testable import ClaudeBridge

@Suite("Auth Tests")
struct AuthTests {
    @Test("generates token of expected length")
    func generateToken() {
        let token = Auth.generateToken()
        // 32 random bytes -> 64 hex chars
        #expect(token.count == 64)
        #expect(token.allSatisfy { $0.isHexDigit })
    }

    @Test("validates correct token")
    func validateCorrect() {
        let token = Auth.generateToken()
        #expect(Auth.validate(provided: token, expected: token) == true)
    }

    @Test("rejects wrong token")
    func validateWrong() {
        let token = Auth.generateToken()
        #expect(Auth.validate(provided: "wrong", expected: token) == false)
    }

    @Test("rejects empty token")
    func validateEmpty() {
        let token = Auth.generateToken()
        #expect(Auth.validate(provided: "", expected: token) == false)
    }
}
