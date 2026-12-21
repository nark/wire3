// Folding of text to a number of columns.

public enum TextWrap {
    /// Folds one line of text (no line feed inside) to `width` columns, between words when
    /// possible. Lines after the first start with `indent` spaces. A word longer than a line
    /// is cut. Spaces at the start of the text are kept. Always returns at least one line.
    public static func wrap(_ text: String, width: Int, indent: Int = 0) -> [String] {
        let width = max(1, width)
        let indent = indent < width - 4 ? max(0, indent) : 0
        let pad = String(repeating: " ", count: indent)
        var lines: [String] = []
        var current = ""
        var currentWidth = 0
        var lineHasContent = false

        func startNewLine() {
            lines.append(current)
            current = pad
            currentWidth = indent
            lineHasContent = false
        }

        var word = ""
        var wordWidth = 0
        var pendingSpaces = 0

        func flushWord() {
            guard !word.isEmpty else { return }
            let leading = lines.isEmpty && current.isEmpty
            let spaces = (lineHasContent || leading) ? pendingSpaces : 0
            if currentWidth + spaces + wordWidth <= width {
                current += String(repeating: " ", count: spaces) + word
                currentWidth += spaces + wordWidth
                lineHasContent = true
            } else {
                if lineHasContent { startNewLine() }
                // A word that does not fit on a line of its own is cut.
                for character in word {
                    let w = TextWidth.width(of: character)
                    if currentWidth + w > width, lineHasContent { startNewLine() }
                    current.append(character)
                    currentWidth += w
                    lineHasContent = true
                }
            }
            word = ""
            wordWidth = 0
            pendingSpaces = 0
        }

        for character in text {
            if character == " " {
                flushWord()
                pendingSpaces += 1
            } else {
                word.append(character)
                wordWidth += TextWidth.width(of: character)
            }
        }
        flushWord()
        lines.append(current)
        return lines
    }

    /// Folds text that may hold line feeds: each of its lines is folded on its own.
    public static func wrapParagraphs(_ text: String, width: Int, indent: Int = 0) -> [String] {
        var result: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            result.append(contentsOf: wrap(String(line), width: width, indent: indent))
        }
        return result
    }
}
