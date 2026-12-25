// What the console of Windows gives for a key, turned into the bytes a terminal would send.

/// One key event of a console, as far as wire needs it.
public struct ConsoleKeyEvent: Equatable {
    public var isDown: Bool
    /// The UTF-16 unit of the event; 0 for a key that gives none.
    public var unit: UInt16
    public var virtualKey: UInt16
    public var repeatCount: Int

    public init(isDown: Bool, unit: UInt16, virtualKey: UInt16 = 0, repeatCount: Int = 1) {
        self.isDown = isDown
        self.unit = unit
        self.virtualKey = virtualKey
        self.repeatCount = repeatCount
    }
}

/// The console is asked for the escape sequences of a terminal: arrows and the like come as such,
/// one UTF-16 unit per event. `KeyParser` then reads them as everywhere else.
public struct ConsoleInputDecoder {
    /// The first half of a character outside the basic plane, until the second comes.
    private var lead: UInt16?
    private static let altKey: UInt16 = 0x12

    public init() {}

    public mutating func feed(_ event: ConsoleKeyEvent) -> [UInt8] {
        // Releasing Alt after digits of the keypad gives the character of that number.
        guard event.unit != 0, event.isDown || event.virtualKey == ConsoleInputDecoder.altKey else { return [] }

        if UTF16.isLeadSurrogate(event.unit) {
            lead = event.unit
            return []
        }
        var units = [event.unit]
        if UTF16.isTrailSurrogate(event.unit) {
            // Half a character is no character.
            guard let first = lead else { return [] }
            units.insert(first, at: 0)
        }
        lead = nil
        let bytes = Array(String(decoding: units, as: UTF16.self).utf8)
        let count = event.isDown ? min(max(1, event.repeatCount), 100) : 1
        return Array(repeatElement(bytes, count: count).joined())
    }
}
