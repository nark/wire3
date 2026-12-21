// How long to wait before trying again to connect.

/// Waits that double after each failure, up to a ceiling.
public struct Backoff: Equatable {
    public let first: Double
    public let ceiling: Double
    public private(set) var attempt = 0

    public init(first: Double = 2, ceiling: Double = 60) {
        self.first = first
        self.ceiling = ceiling
    }

    /// The wait before the next attempt; each call counts one more failure.
    public mutating func next() -> Double {
        let delay = min(ceiling, first * Double(1 << min(attempt, 20)))
        attempt += 1
        return delay
    }

    /// Called when a connection succeeded.
    public mutating func reset() {
        attempt = 0
    }
}
