// Tests/ClaudeBridgeTests/RingBufferTests.swift
import Testing
@testable import ClaudeBridge

@Suite("RingBuffer Tests")
struct RingBufferTests {
    @Test("appends and retrieves lines")
    func appendAndRetrieve() {
        var buffer = RingBuffer<String>(capacity: 3)
        buffer.append("a")
        buffer.append("b")
        #expect(buffer.lines == ["a", "b"])
    }

    @Test("evicts oldest when full")
    func eviction() {
        var buffer = RingBuffer<String>(capacity: 3)
        buffer.append("a")
        buffer.append("b")
        buffer.append("c")
        buffer.append("d")
        #expect(buffer.lines == ["b", "c", "d"])
    }

    @Test("handles empty buffer")
    func empty() {
        let buffer = RingBuffer<String>(capacity: 5)
        #expect(buffer.lines.isEmpty)
    }

    @Test("count tracks correctly")
    func count() {
        var buffer = RingBuffer<String>(capacity: 2)
        buffer.append("a")
        #expect(buffer.count == 1)
        buffer.append("b")
        buffer.append("c")
        #expect(buffer.count == 2)
    }
}
