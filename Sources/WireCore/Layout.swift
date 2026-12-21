// Drawing the interface into a grid of characters.
//
//   == The Workshop | #Public Chat | topic ====================
//   12:01 <Ana> hello                              | Ana
//   12:02 -- Bip joined.                           | Bip
//                                                  | guest
//   -- [2:#Public Chat] 3:@Ana(1) --------------- guest --
//   > text being typed

/// What the layout needs to draw one screen.
public struct ScreenContent {
    public var title: String
    public var lines: [Line]
    /// Gives the time shown before a line.
    public var timeText: (Line) -> String?
    public var scroll: Int
    public var fromTop: Bool
    public var users: [User]?
    public var ownID: UInt32
    public var statusLeft: String
    public var statusRight: String
    public var prompt: String
    public var editor: LineEditor

    public init(title: String, lines: [Line], timeText: @escaping (Line) -> String? = { _ in nil }, scroll: Int = 0,
                fromTop: Bool = false, users: [User]? = nil, ownID: UInt32 = 0, statusLeft: String = "",
                statusRight: String = "", prompt: String = "> ", editor: LineEditor = LineEditor()) {
        self.title = title
        self.lines = lines
        self.timeText = timeText
        self.scroll = scroll
        self.fromTop = fromTop
        self.users = users
        self.ownID = ownID
        self.statusLeft = statusLeft
        self.statusRight = statusRight
        self.prompt = prompt
        self.editor = editor
    }
}

public struct ScreenLayout {
    public var grid: Grid
    public var cursorRow: Int
    public var cursorColumn: Int
    /// The scroll position actually used, once kept within what there is to show.
    public var scroll: Int
    /// Rows of the conversation pane: what a page key moves by.
    public var pageRows: Int
}

public enum Layout {
    /// Below this width the user list is not shown.
    public static let sidebarMinimumWidth = 60
    public static let sidebarWidth = 18

    public static func render(_ content: ScreenContent, width: Int, height: Int) -> ScreenLayout {
        var grid = Grid(width: width, height: height)
        guard width >= 4, height >= 1 else {
            return ScreenLayout(grid: grid, cursorRow: 0, cursorColumn: 0, scroll: 0, pageRows: 1)
        }

        // A very short terminal keeps the input line first, then the status, then the title.
        let inputRow = height - 1
        let statusRow: Int? = height >= 3 ? height - 2 : nil
        let titleRow: Int? = height >= 4 ? 0 : nil
        let paneTop = titleRow == nil ? 0 : 1
        let paneBottom = (statusRow ?? inputRow) - 1
        let paneRows = max(0, paneBottom - paneTop + 1)

        let showSidebar = content.users != nil && width >= sidebarMinimumWidth
        let paneWidth = showSidebar ? width - sidebarWidth - 3 : width

        if let titleRow {
            grid.fill(row: titleRow, with: "=", style: .dim)
            let end = grid.put(" " + TextWidth.truncate(content.title, to: max(1, width - 6)) + " ", row: titleRow, column: 2,
                               style: .bold, maxWidth: width - 4)
            _ = end
        }

        // The conversation, folded to the pane.
        var rows: [[Span]] = []
        for line in content.lines {
            let (prefix, body) = line.spans(timeText: content.timeText(line))
            let prefixWidth = prefix.reduce(0) { $0 + TextWidth.width(of: $1.text) }
            // A prefix that would leave no room for the text is not used as an indent.
            let indent = prefixWidth < paneWidth / 2 ? prefixWidth : 0
            let folded = TextWrap.wrap(body.text, width: max(1, paneWidth - indent), indent: line.hang)
            for (index, piece) in folded.enumerated() {
                if index == 0 {
                    if indent == 0, prefixWidth > 0 {
                        rows.append(prefix)
                        rows.append([Span(piece, body.style)])
                    } else {
                        rows.append(prefix + [Span(piece, body.style)])
                    }
                } else {
                    rows.append([Span(String(repeating: " ", count: indent)), Span(piece, body.style)])
                }
            }
        }

        let maxScroll = max(0, rows.count - paneRows)
        let scroll = min(max(0, content.scroll), maxScroll)
        let first: Int
        if content.fromTop {
            first = scroll
        } else {
            first = max(0, rows.count - paneRows - scroll)
        }
        if paneRows > 0 {
            for offset in 0..<paneRows {
                let index = first + offset
                guard index < rows.count else { break }
                grid.put(rows[index], row: paneTop + offset, column: 0, maxWidth: paneWidth)
            }
        }

        if showSidebar, let users = content.users, paneRows > 0 {
            let separator = paneWidth + 1
            for offset in 0..<paneRows {
                grid.put("|", row: paneTop + offset, column: separator, style: .dim)
                guard offset < users.count else { continue }
                // The last row says how many do not fit.
                if offset == paneRows - 1, users.count > paneRows {
                    grid.put("+\(users.count - paneRows + 1) more", row: paneTop + offset, column: separator + 2,
                             style: .dim, maxWidth: sidebarWidth)
                    continue
                }
                let user = users[offset]
                let style = Style(tint: user.id == content.ownID ? .cyan : user.tint, bold: !user.idle, dim: user.idle)
                grid.put(TextWidth.truncate(user.nick, to: sidebarWidth), row: paneTop + offset, column: separator + 2,
                         style: style, maxWidth: sidebarWidth)
            }
        }

        if let statusRow {
            grid.fill(row: statusRow, with: "-", style: .dim)
            var right = content.statusRight
            if !right.isEmpty {
                right = " " + TextWidth.truncate(right, to: max(1, width / 2)) + " "
                let column = max(2, width - 2 - TextWidth.width(of: right))
                grid.put(right, row: statusRow, column: column, maxWidth: width - 2 - column)
            }
            var leftRoom = width - 4 - TextWidth.width(of: right)
            // Scrolled back: say so, the newest lines are not on screen.
            var left = content.statusLeft
            if !content.fromTop, scroll > 0 { left = "(scrolled back \(scroll)) " + left }
            if content.fromTop, maxScroll > 0 { left = "(\(min(100, (scroll + paneRows) * 100 / max(1, rows.count)))%) " + left }
            leftRoom = max(0, leftRoom)
            if leftRoom > 2, !left.isEmpty {
                grid.put(" " + TextWidth.truncate(left, to: leftRoom - 2) + " ", row: statusRow, column: 2, maxWidth: leftRoom)
            }
        }

        let promptWidth = TextWidth.width(of: content.prompt)
        let usePrompt = promptWidth + 10 <= width
        let inputColumn = usePrompt ? promptWidth : 0
        if usePrompt { grid.put(content.prompt, row: inputRow, column: 0, style: .bold) }
        let visible = content.editor.visible(width: width - inputColumn)
        grid.put(visible.text, row: inputRow, column: inputColumn)

        return ScreenLayout(grid: grid, cursorRow: inputRow, cursorColumn: min(width - 1, inputColumn + visible.cursorColumn),
                            scroll: scroll, pageRows: max(1, paneRows - 1))
    }
}

/// Completing the word before the cursor with a nick.
public enum Completion {
    /// The line once the word that ends it is completed: with the only candidate, or with
    /// what all candidates have in common. A nick completed at the start of a line is
    /// followed by `: `.
    public static func complete(line: String, candidates: (String) -> [String]) -> String? {
        guard !line.isEmpty, line.last != " " else { return nil }
        let wordStart = line.lastIndex(of: " ").map { line.index(after: $0) } ?? line.startIndex
        let word = String(line[wordStart...])
        guard !word.isEmpty, !word.hasPrefix("/") else { return nil }
        let matches = candidates(word)
        guard let first = matches.first else { return nil }
        let head = String(line[..<wordStart])
        if matches.count == 1 {
            return head + first + (head.isEmpty ? ": " : " ")
        }
        var common = Array(first.lowercased())
        for match in matches.dropFirst() {
            let other = Array(match.lowercased())
            var length = 0
            while length < common.count, length < other.count, common[length] == other[length] { length += 1 }
            common = Array(common[..<length])
        }
        guard common.count > word.count else { return nil }
        return head + String(Array(first)[..<common.count])
    }
}
