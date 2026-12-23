// A screen as a grid of character cells, filled by the layout and written out by the terminal.

import Foundation

/// How many colours the terminal can show, decided from the environment.
public enum ColorDepth: Equatable {
    /// No colour and no attribute at all (`NO_COLOR` set, or a terminal that knows none).
    case none
    /// The eight basic colours.
    case basic
    /// The 256-colour palette.
    case palette256
    /// 24-bit colour.
    case trueColor

    /// Reads `NO_COLOR`, `COLORTERM` and `TERM` as most terminal programs do.
    public static func detect(environment: [String: String]) -> ColorDepth {
        if let noColor = environment["NO_COLOR"], !noColor.isEmpty { return .none }
        let term = (environment["TERM"] ?? "").lowercased()
        if term.isEmpty || term == "dumb" { return .none }
        let colorTerm = (environment["COLORTERM"] ?? "").lowercased()
        if colorTerm == "truecolor" || colorTerm == "24bit" { return .trueColor }
        if term.contains("truecolor") || term.contains("direct") { return .trueColor }
        if term.contains("256color") { return .palette256 }
        // Terminal.app and iTerm2 say who they are; both know the 256-colour palette.
        if let program = environment["TERM_PROGRAM"], program == "Apple_Terminal" || program == "iTerm.app" {
            return .palette256
        }
        return .basic
    }

    /// The console of Windows has shown every colour since it understands escape sequences, and has
    /// no `TERM`. One that comes from elsewhere (SSH, Git Bash) only counts when it says there are none.
    public static func detectOnWindows(environment: [String: String]) -> ColorDepth {
        if let noColor = environment["NO_COLOR"], !noColor.isEmpty { return .none }
        return environment["TERM"]?.lowercased() == "dumb" ? .none : .trueColor
    }
}

/// The colours the interface uses. Each has a value for every colour depth.
public enum Tint: UInt8, Equatable, CaseIterable {
    case plain, red, orange, green, blue, purple, cyan, grey

    /// The basic colour number (30–37 range offset).
    var basic: Int {
        switch self {
        case .plain: return 9
        case .red: return 1
        case .orange: return 3
        case .green: return 2
        case .blue: return 4
        case .purple: return 5
        case .cyan: return 6
        case .grey: return 7
        }
    }

    var palette: Int {
        switch self {
        case .plain: return 7
        case .red: return 203
        case .orange: return 215
        case .green: return 114
        case .blue: return 75
        case .purple: return 141
        case .cyan: return 80
        case .grey: return 245
        }
    }

    var rgb: (Int, Int, Int) {
        switch self {
        case .plain: return (220, 220, 220)
        case .red: return (240, 98, 98)
        case .orange: return (240, 170, 90)
        case .green: return (130, 200, 120)
        case .blue: return (100, 170, 240)
        case .purple: return (170, 140, 240)
        case .cyan: return (90, 200, 210)
        case .grey: return (140, 140, 140)
        }
    }
}

/// How a cell is drawn.
public struct Style: Equatable {
    public var tint: Tint
    public var bold: Bool
    public var dim: Bool

    public init(tint: Tint = .plain, bold: Bool = false, dim: Bool = false) {
        self.tint = tint
        self.bold = bold
        self.dim = dim
    }

    public static let plain = Style()
    public static let bold = Style(bold: true)
    public static let dim = Style(dim: true)

    /// The escape sequence that selects this style, after a reset.
    func sequence(depth: ColorDepth) -> String {
        guard depth != .none else { return "" }
        var codes: [String] = ["0"]
        if bold { codes.append("1") }
        if dim { codes.append("2") }
        if tint != .plain {
            switch depth {
            case .none:
                break
            case .basic:
                codes.append("3\(tint.basic)")
            case .palette256:
                codes.append("38;5;\(tint.palette)")
            case .trueColor:
                let (r, g, b) = tint.rgb
                codes.append("38;2;\(r);\(g);\(b)")
            }
        }
        return "\u{1B}[" + codes.joined(separator: ";") + "m"
    }
}

/// A run of text drawn in one style.
public struct Span: Equatable {
    public var text: String
    public var style: Style

    public init(_ text: String, _ style: Style = .plain) {
        self.text = text
        self.style = style
    }
}

/// One cell of the screen. A character two columns wide fills its cell and marks the next
/// one as `continuation`.
public struct Cell: Equatable {
    public var character: Character
    public var style: Style
    public var continuation: Bool

    public static let blank = Cell(character: " ", style: .plain, continuation: false)
}

/// The whole screen as cells.
public struct Grid: Equatable {
    public let width: Int
    public let height: Int
    public private(set) var cells: [Cell]

    public init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.cells = Array(repeating: .blank, count: self.width * self.height)
    }

    public subscript(row: Int, column: Int) -> Cell {
        cells[row * width + column]
    }

    /// Writes `text` on `row` from `column`, on at most `maxWidth` columns, and returns the
    /// column after the last one written. Text that would run past the limit is dropped;
    /// a wide character is never cut in two.
    @discardableResult
    public mutating func put(_ text: String, row: Int, column: Int, style: Style = .plain, maxWidth: Int? = nil) -> Int {
        guard row >= 0, row < height, column >= 0 else { return column }
        let limit = min(width, maxWidth.map { column + max(0, $0) } ?? width)
        var x = column
        for character in text {
            let w = TextWidth.width(of: character)
            if w == 0 { continue }
            if x + w > limit { break }
            cells[row * width + x] = Cell(character: character, style: style, continuation: false)
            if w == 2 {
                cells[row * width + x + 1] = Cell(character: " ", style: style, continuation: true)
            }
            x += w
        }
        return x
    }

    /// Writes spans one after the other.
    @discardableResult
    public mutating func put(_ spans: [Span], row: Int, column: Int, maxWidth: Int? = nil) -> Int {
        var x = column
        let end = maxWidth.map { column + $0 }
        for span in spans {
            x = put(span.text, row: row, column: x, style: span.style, maxWidth: end.map { $0 - x })
        }
        return x
    }

    /// Fills a row with one ASCII character.
    public mutating func fill(row: Int, with character: Character, style: Style = .plain, from: Int = 0, to: Int? = nil) {
        guard row >= 0, row < height else { return }
        let end = min(width, to ?? width)
        var x = max(0, from)
        while x < end {
            cells[row * width + x] = Cell(character: character, style: style, continuation: false)
            x += 1
        }
    }

    /// The text of a row without any style, as a terminal would show it. Trailing spaces
    /// are kept: the row is always `width` columns wide.
    public func text(row: Int) -> String {
        var result = ""
        for x in 0..<width {
            let cell = cells[row * width + x]
            if !cell.continuation { result.append(cell.character) }
        }
        return result
    }

    /// All rows as text, for tests and for a plain dump of the screen.
    public func textRows() -> [String] {
        (0..<height).map { text(row: $0) }
    }

    /// A row with the escape sequences that draw its styles.
    ///
    /// Terminals do not agree on the width of some characters: the console of Windows counts each
    /// part of an emoji made of several, of a flag, and gives an accent a column of its own. With
    /// `placing`, accents are joined to their letter where a single character exists for both, and
    /// the column is given again after each character that is not plain, so that what follows stays
    /// in its place.
    public func rendered(row: Int, depth: ColorDepth, placing: Bool = false) -> String {
        var result = ""
        var current = Style.plain
        var styled = false
        for x in 0..<width {
            let cell = cells[row * width + x]
            if cell.continuation { continue }
            if depth != .none, cell.style != current {
                result += cell.style.sequence(depth: depth)
                current = cell.style
                styled = true
            }
            guard placing else {
                result.append(cell.character)
                continue
            }
            let text = String(cell.character).precomposedStringWithCanonicalMapping
            result += text
            if let scalar = text.unicodeScalars.first, scalar.value >= 0x1100 || text.unicodeScalars.count > 1 {
                let next = x + TextWidth.width(of: cell.character)
                if next < width { result += "\u{1B}[\(next + 1)G" }
            }
        }
        if styled, current != .plain { result += "\u{1B}[0m" }
        return result
    }
}
