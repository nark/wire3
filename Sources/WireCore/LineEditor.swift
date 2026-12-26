// The input line: text, cursor and history, changed by keys.

/// What a key did to the input line.
public enum EditResult: Equatable {
    /// The key means nothing to the line editor.
    case ignored(Key)
    /// The line or the cursor changed.
    case changed
    /// Enter: the line is given and the editor is now empty.
    case submit(String)
}

public struct LineEditor: Equatable {
    public private(set) var characters: [Character] = []
    /// Index of the character under the cursor, from 0 to `characters.count`.
    public private(set) var cursor = 0
    public private(set) var history: [String] = []
    /// Position in the history while walking it; nil when editing a new line.
    private var historyIndex: Int?
    /// The line being written when the walk through the history began.
    private var draft: [Character] = []
    public var historyLimit = 200

    public init() {}

    public var text: String { String(characters) }

    public mutating func setText(_ text: String) {
        characters = Array(text)
        cursor = characters.count
    }

    public mutating func setText(_ text: String, cursor: Int) {
        setText(text)
        self.cursor = min(max(0, cursor), characters.count)
    }

    public mutating func insert(_ text: String) {
        // A combining mark typed after its letter joins it: the string is rebuilt so that
        // characters are whole grapheme clusters again.
        let before = String(characters[..<cursor]) + text
        let after = String(characters[cursor...])
        let head = Array(before)
        characters = head + Array(after)
        cursor = head.count
    }

    public mutating func handle(_ key: Key) -> EditResult {
        switch key {
        case .character(let character):
            insert(String(character))
        case .enter:
            let line = text
            if !line.isEmpty, history.last != line {
                history.append(line)
                if history.count > historyLimit { history.removeFirst(history.count - historyLimit) }
            }
            characters = []
            cursor = 0
            historyIndex = nil
            draft = []
            return .submit(line)
        case .backspace:
            guard cursor > 0 else { return .changed }
            characters.remove(at: cursor - 1)
            cursor -= 1
        case .delete, .ctrl("d"):
            guard cursor < characters.count else { return key == .delete ? .changed : .ignored(key) }
            characters.remove(at: cursor)
        case .left, .ctrl("b"):
            if cursor > 0 { cursor -= 1 }
        case .right, .ctrl("f"):
            if cursor < characters.count { cursor += 1 }
        case .home, .ctrl("a"):
            cursor = 0
        case .end, .ctrl("e"):
            cursor = characters.count
        case .ctrl("u"):
            characters.removeSubrange(0..<cursor)
            cursor = 0
        case .ctrl("k"):
            characters.removeSubrange(cursor...)
        case .ctrl("w"), .alt("\u{7F}"):
            let start = wordStart(before: cursor)
            characters.removeSubrange(start..<cursor)
            cursor = start
        case .wordLeft, .alt("b"):
            cursor = wordStart(before: cursor)
        case .wordRight, .alt("f"):
            cursor = wordEnd(after: cursor)
        case .up:
            guard !history.isEmpty else { return .changed }
            if let index = historyIndex {
                if index > 0 { historyIndex = index - 1 }
            } else {
                draft = characters
                historyIndex = history.count - 1
            }
            if let index = historyIndex { setText(history[index]) }
        case .down:
            guard let index = historyIndex else { return .changed }
            if index + 1 < history.count {
                historyIndex = index + 1
                setText(history[index + 1])
            } else {
                historyIndex = nil
                characters = draft
                cursor = characters.count
                draft = []
            }
        default:
            return .ignored(key)
        }
        return .changed
    }

    private func wordStart(before position: Int) -> Int {
        var index = position
        while index > 0, characters[index - 1] == " " { index -= 1 }
        while index > 0, characters[index - 1] != " " { index -= 1 }
        return index
    }

    private func wordEnd(after position: Int) -> Int {
        var index = position
        while index < characters.count, characters[index] == " " { index += 1 }
        while index < characters.count, characters[index] != " " { index += 1 }
        return index
    }

    /// The part of the line to show in `width` columns so that the cursor is visible, and the
    /// column of the cursor in it. A cut on the left is shown by `<`, on the right by `>`.
    public func visible(width: Int) -> (text: String, cursorColumn: Int) {
        let width = max(2, width)
        let widths = characters.map { TextWidth.width(of: $0) }
        let total = widths.reduce(0, +)
        let before = widths[..<cursor].reduce(0, +)
        // One column is kept for the cursor when it stands after the last character.
        if total < width { return (text, before) }

        // Scroll so that the cursor sits in the last quarter at most.
        var start = 0
        var skipped = 0
        let room = width - 2
        while before - skipped > room - room / 4, start < cursor {
            skipped += widths[start]
            start += 1
        }
        var result = start > 0 ? "<" : ""
        var used = start > 0 ? 1 : 0
        let cursorColumn = used + (before - skipped)
        var index = start
        var cutRight = false
        while index < characters.count {
            if used + widths[index] > width - 1 {
                cutRight = true
                break
            }
            result.append(characters[index])
            used += widths[index]
            index += 1
        }
        if cutRight { result += ">" }
        return (result, cursorColumn)
    }
}
