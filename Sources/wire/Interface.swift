// The full-screen interface: draws the engine's views and feeds it the keyboard.
// Not written for Windows, where wire only has its batch mode.

#if !os(Windows)
import Foundation
import WireCore

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

final class Interface {
    private let client: Client
    private let depth: ColorDepth
    private var editor = LineEditor()
    private var parser = KeyParser()
    private var parserGeneration = 0
    private var previousRows: [String] = []
    private var previousSize = (width: 0, height: 0)
    private var redrawPending = false
    private var pasting = false
    private var pageRows = 10
    private let signals = SignalWatcher()
    private var keyboard: KeyboardReader?
    private var leaving = false

    init(client: Client, depth: ColorDepth) {
        self.client = client
        self.depth = depth
    }

    func start() {
        Terminal.remember(descriptor: STDIN_FILENO)
        // The library prints on standard output: it would land in the middle of the screen.
        let screen = OutputRedirection.divertStandardOutput(toStandardError: false)
        Terminal.setOutput(screen)
        Terminal.enterRawMode()
        Terminal.enterScreen()

        client.engine.onChange = { [weak self] in self?.scheduleRedraw() }
        client.onQuit = { [weak self] in self?.leave(code: 0) }
        client.session.onGiveUp = { [weak self] in self?.connectionGivenUp() }

        signals.watch(SIGWINCH) { [weak self] in self?.redraw(force: true) }
        signals.watch(SIGTERM) { [weak self] in self?.leave(code: 0) }
        signals.watch(SIGHUP) { [weak self] in self?.leave(code: 0) }

        let reader = KeyboardReader(handler: { [weak self] bytes in self?.receive(bytes) },
                                    onEnd: { [weak self] in self?.leave(code: 0) })
        keyboard = reader
        reader.start()

        redraw(force: true)
        client.session.start()
    }

    /// A server refused for good before anything was shown: the explanation is printed on
    /// the ordinary screen, where it stays readable after wire has left.
    private func connectionGivenUp() {
        let lines = client.engine.buffers.first(where: { $0.kind == .server })?.lines ?? []
        let explanation = lines.filter { $0.kind == .error }.map { $0.text }
        Terminal.restore()
        for line in explanation { Terminal.writeAll("wire: \(line)\n") }
        leaving = true
        exit(2)
    }

    private func leave(code: Int32) {
        guard !leaving else { return }
        leaving = true
        client.session.stop()
        Terminal.restore()
        exit(code)
    }

    // MARK: Keyboard

    private func receive(_ bytes: [UInt8]) {
        let keys = parser.feed(bytes)
        for key in keys { handle(key) }
        parserGeneration += 1
        if parser.hasPending {
            // A lone ESC is the Escape key if nothing follows shortly.
            let generation = parserGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.parserGeneration == generation else { return }
                for key in self.parser.flush() { self.handle(key) }
            }
        }
        scheduleRedraw()
    }

    private func handle(_ key: Key) {
        let engine = client.engine
        switch key {
        case .pasteStart:
            pasting = true
        case .pasteEnd:
            pasting = false
        case .enter where pasting:
            // A pasted text of several lines is one message, not several sent at once.
            editor.insert(" ")
        case .tab where pasting:
            editor.insert(" ")
        case .ctrl("c"):
            leave(code: 0)
        case .ctrl("l"):
            redraw(force: true)
        case .pageUp:
            engine.scroll(by: pageRows)
        case .pageDown:
            engine.scroll(by: -pageRows)
        case .ctrl("n"):
            engine.showNext()
        case .ctrl("p"):
            engine.showPrevious()
        case .alt(let character) where character.isNumber && !pasting:
            if let number = Int(String(character)), number >= 1 { engine.show(index: number - 1) }
        case .tab:
            if let completed = Completion.complete(line: String(editor.characters[..<editor.cursor]),
                                                   nicks: { engine.nickCompletions(for: $0) },
                                                   paths: { engine.fileCompletions(for: $0) }) {
                let rest = String(editor.characters[editor.cursor...])
                editor.setText(completed)
                if !rest.isEmpty {
                    editor.insert(rest)
                    for _ in rest { _ = editor.handle(.left) }
                }
            }
        case .escape:
            break
        default:
            if case .submit(let line) = editor.handle(key) {
                engine.submit(line)
            }
        }
    }

    // MARK: Drawing

    private func scheduleRedraw() {
        guard !redrawPending else { return }
        redrawPending = true
        DispatchQueue.main.async { [weak self] in
            self?.redrawPending = false
            self?.redraw(force: false)
        }
    }

    private func statusRight() -> String {
        let engine = client.engine
        var parts: [String] = []
        if let transfer = engine.activeTransfer {
            switch transfer.state {
            case .running:
                parts.append("\(transfer.verb) \(TextWidth.truncate(transfer.name, to: 16)) "
                    + Format.progressBar(done: transfer.done, total: transfer.total, width: 10)
                    + (transfer.speed > 0 ? " \(Format.bytes(UInt64(transfer.speed)))/s" : ""))
            case .queued(let position):
                parts.append("\(transfer.verb) \(TextWidth.truncate(transfer.name, to: 16)) queued #\(position)")
            default:
                parts.append("\(transfer.verb) \(TextWidth.truncate(transfer.name, to: 16)) starting")
            }
        }
        let unread = engine.unreadPrivate
        if unread > 0 { parts.append("\(unread) private unread") }
        parts.append(engine.linkText)
        return parts.joined(separator: " | ")
    }

    private func redraw(force: Bool) {
        guard !leaving else { return }
        let engine = client.engine
        let size = Terminal.size()
        let buffer = engine.current
        let content = ScreenContent(title: engine.titleText,
                                    lines: buffer.lines,
                                    timeText: { line in line.time.map { engine.timeText($0) } },
                                    scroll: buffer.scroll,
                                    fromTop: buffer.fromTop,
                                    users: engine.sidebarUsers,
                                    ownID: engine.ownID,
                                    statusLeft: engine.tabsText,
                                    statusRight: statusRight(),
                                    prompt: "> ",
                                    editor: editor)
        let layout = Layout.render(content, width: size.width, height: size.height)
        buffer.scroll = layout.scroll
        pageRows = layout.pageRows

        let full = force || size.width != previousSize.width || size.height != previousSize.height
            || previousRows.count != layout.grid.height
        var output = "\u{1B}[?25l"
        if full { output += "\u{1B}[0m\u{1B}[2J" }
        var rows: [String] = []
        rows.reserveCapacity(layout.grid.height)
        for row in 0..<layout.grid.height {
            let rendered = layout.grid.rendered(row: row, depth: depth)
            rows.append(rendered)
            if full || previousRows[row] != rendered {
                output += "\u{1B}[\(row + 1);1H\u{1B}[0m" + rendered
            }
        }
        output += "\u{1B}[0m\u{1B}[\(layout.cursorRow + 1);\(layout.cursorColumn + 1)H\u{1B}[?25h"
        previousRows = rows
        previousSize = size
        Terminal.writeAll(output)
    }
}
#endif
