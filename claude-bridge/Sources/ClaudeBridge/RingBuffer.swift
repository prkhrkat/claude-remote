// Sources/ClaudeBridge/RingBuffer.swift
public struct RingBuffer<Element: Sendable>: Sendable {
    private var storage: [Element?]
    private var head: Int = 0
    public private(set) var count: Int = 0
    public let capacity: Int

    public init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    public mutating func append(_ element: Element) {
        storage[head] = element
        head = (head + 1) % capacity
        if count < capacity { count += 1 }
    }

    public var lines: [Element] {
        guard count > 0 else { return [] }
        let start = (head - count + capacity) % capacity
        var result: [Element] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let index = (start + i) % capacity
            result.append(storage[index]!)
        }
        return result
    }
}
