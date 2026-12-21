// Turning the bytes a terminal sends into keys.

/// A key press as the interface understands it.
public enum Key: Equatable {
    case character(Character)
    case enter
    case tab
    case backspace
    case delete
    case left, right, up, down
    case home, end
    case pageUp, pageDown
    /// Option/Alt or Control with an arrow: move by a word.
    case wordLeft, wordRight
    /// Control with a letter, given in lower case (`ctrl("a")`).
    case ctrl(Character)
    /// Alt (Meta, Option used as Meta) with a character.
    case alt(Character)
    case escape
    /// Start and end of a text pasted by the terminal (bracketed paste).
    case pasteStart, pasteEnd
}

/// Decodes terminal input. Bytes may arrive in pieces: an unfinished UTF-8 character or
/// escape sequence is kept until the rest comes.
///
/// The sequences understood are those of xterm, Terminal.app, iTerm2, the Linux console,
/// rxvt and tmux/screen for the keys the interface uses.
public struct KeyParser {
    private var pending: [UInt8] = []

    public init() {}

    /// True when an escape sequence was started and not finished.
    public var hasPending: Bool { !pending.isEmpty }

    /// Gives the keys held back by an unfinished sequence, when no more bytes come: a lone
    /// ESC byte is the Escape key.
    public mutating func flush() -> [Key] {
        guard !pending.isEmpty else { return [] }
        let bytes = pending
        pending = []
        if bytes == [0x1B] { return [.escape] }
        return []
    }

    public mutating func feed(_ bytes: [UInt8]) -> [Key] {
        pending.append(contentsOf: bytes)
        var keys: [Key] = []
        var index = 0
        let input = pending

        parsing: while index < input.count {
            let byte = input[index]
            switch byte {
            case 0x1B:
                switch parseEscape(input, at: index) {
                case .key(let key, let length):
                    if let key { keys.append(key) }
                    index += length
                case .incomplete:
                    break parsing
                }
            case 0x0D, 0x0A:
                keys.append(.enter)
                index += 1
            case 0x09:
                keys.append(.tab)
                index += 1
            case 0x7F, 0x08:
                keys.append(.backspace)
                index += 1
            case 0x00:
                index += 1
            case 0x01...0x1A:
                keys.append(.ctrl(Character(UnicodeScalar(byte + 0x60))))
                index += 1
            case 0x1C...0x1F:
                index += 1
            default:
                let length = KeyParser.utf8Length(byte)
                if length == 0 {
                    // Not the start of a character: skipped.
                    index += 1
                } else if index + length > input.count {
                    break parsing
                } else {
                    let slice = Array(input[index..<(index + length)])
                    if let string = String(bytes: slice, encoding: .utf8) {
                        for character in string { keys.append(.character(character)) }
                    }
                    index += length
                }
            }
        }
        pending = Array(input[index...])
        // Nothing legitimate is this long: drop it instead of waiting forever.
        if pending.count > 64 { pending = [] }
        return KeyParser.mergeCombining(keys)
    }

    /// Characters typed one scalar at a time (a letter, then its combining accent) arrive as
    /// separate keys; they are left as they are, the editor joins them when inserting.
    private static func mergeCombining(_ keys: [Key]) -> [Key] { keys }

    private static func utf8Length(_ byte: UInt8) -> Int {
        if byte < 0x80 { return 1 }
        if byte & 0xE0 == 0xC0 { return 2 }
        if byte & 0xF0 == 0xE0 { return 3 }
        if byte & 0xF8 == 0xF0 { return 4 }
        return 0
    }

    private enum EscapeResult {
        case key(Key?, Int)
        case incomplete
    }

    private func parseEscape(_ input: [UInt8], at start: Int) -> EscapeResult {
        guard start + 1 < input.count else { return .incomplete }
        let next = input[start + 1]
        switch next {
        case 0x5B: // '[' : CSI
            var index = start + 2
            var parameters: [UInt8] = []
            while index < input.count {
                let byte = input[index]
                if byte >= 0x40 && byte <= 0x7E {
                    return .key(KeyParser.csiKey(parameters: parameters, final: byte), index - start + 1)
                }
                parameters.append(byte)
                index += 1
            }
            return .incomplete
        case 0x4F: // 'O' : SS3, sent in application cursor mode
            guard start + 2 < input.count else { return .incomplete }
            let key: Key?
            switch input[start + 2] {
            case 0x41: key = .up
            case 0x42: key = .down
            case 0x43: key = .right
            case 0x44: key = .left
            case 0x48: key = .home
            case 0x46: key = .end
            case 0x4D: key = .enter
            default: key = nil
            }
            return .key(key, 3)
        case 0x1B:
            // ESC ESC [ D : Option-arrow in some iTerm2 settings.
            if start + 3 < input.count, input[start + 2] == 0x5B {
                switch input[start + 3] {
                case 0x44: return .key(.wordLeft, 4)
                case 0x43: return .key(.wordRight, 4)
                case 0x41: return .key(.pageUp, 4)
                case 0x42: return .key(.pageDown, 4)
                default: break
                }
            }
            if start + 3 >= input.count, start + 2 < input.count, input[start + 2] == 0x5B { return .incomplete }
            return .key(.escape, 1)
        case 0x7F, 0x08:
            return .key(.alt("\u{7F}"), 2)
        case 0x0D:
            return .key(.enter, 2)
        default:
            if next < 0x20 { return .key(.escape, 1) }
            let length = KeyParser.utf8Length(next)
            guard length > 0 else { return .key(nil, 2) }
            guard start + 1 + length <= input.count else { return .incomplete }
            let slice = Array(input[(start + 1)..<(start + 1 + length)])
            guard let string = String(bytes: slice, encoding: .utf8), let character = string.first else {
                return .key(nil, 1 + length)
            }
            return .key(.alt(character), 1 + length)
        }
    }

    private static func csiKey(parameters: [UInt8], final: UInt8) -> Key? {
        let text = String(decoding: parameters, as: UTF8.self)
        let numbers = text.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        // The second parameter is 1 + a mask: 1 Shift, 2 Alt, 4 Control.
        let modifier = numbers.count > 1 ? max(0, numbers[1] - 1) : 0
        let wordMove = modifier & 2 != 0 || modifier & 4 != 0
        switch final {
        case 0x41: return wordMove ? .pageUp : .up
        case 0x42: return wordMove ? .pageDown : .down
        case 0x43: return wordMove ? .wordRight : .right
        case 0x44: return wordMove ? .wordLeft : .left
        case 0x48: return .home
        case 0x46: return .end
        case 0x5A: return nil // Shift-Tab
        case 0x7E:
            switch numbers.first ?? 0 {
            case 1, 7: return .home
            case 4, 8: return .end
            case 3: return .delete
            case 5: return .pageUp
            case 6: return .pageDown
            case 200: return .pasteStart
            case 201: return .pasteEnd
            default: return nil
            }
        default:
            return nil
        }
    }
}
