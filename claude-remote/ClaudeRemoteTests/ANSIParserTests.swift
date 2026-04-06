import Testing
import Foundation
@testable import ClaudeRemote

@Suite("ANSIParser Tests")
struct ANSIParserTests {
    @Test("plain text passes through")
    func plainText() {
        let result = ANSIParser.parse("Hello, world!")
        #expect(result.characters.map { String($0) }.joined() == "Hello, world!")
    }

    @Test("strips unknown escape sequences")
    func stripsUnknown() {
        let result = ANSIParser.parse("Hello\u{1b}[999mWorld")
        let text = result.characters.map { String($0) }.joined()
        #expect(text == "HelloWorld")
    }

    @Test("handles bold text")
    func boldText() {
        let result = ANSIParser.parse("\u{1b}[1mBold\u{1b}[0m Normal")
        let text = result.characters.map { String($0) }.joined()
        #expect(text == "Bold Normal")
    }

    @Test("handles color codes")
    func colorCodes() {
        let result = ANSIParser.parse("\u{1b}[31mRed\u{1b}[0m")
        let text = result.characters.map { String($0) }.joined()
        #expect(text == "Red")
    }

    @Test("handles empty string")
    func emptyString() {
        let result = ANSIParser.parse("")
        #expect(result.characters.count == 0)
    }
}
