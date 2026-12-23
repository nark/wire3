// The console of Windows: its modes, its size, drawing, the keyboard, and putting everything back
// on the way out. It is asked to behave as a terminal does, with the same escape sequences: the
// interface itself is the one of the other systems.
//
// Text goes through the wide functions of the console, so its code pages are left alone.

#if os(Windows)
import Foundation
import WinSDK
import WireCore

/// The console as it was found. Plain globals: they are read when the program is ending, by the
/// threads Windows creates for that.
private var consoleInput: HANDLE?
private var consoleOutput: HANDLE?
private var savedInputMode: DWORD?
private var savedOutputMode: DWORD?
private var screenActive = false
/// Set when another thread than the main one put the console back: nothing must be drawn any more.
private var consoleGivenBack = false
private let leaveScreenUnits: [UInt16] = Array("\u{1B}[0m\u{1B}[?2004l\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l".utf16)
private var onScreenEnd: (() -> Void)?
private var onScreenResize: (() -> Void)?

private func openConsole(_ name: String) -> HANDLE? {
    let access = DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE)
    let handle = name.withCString(encodedAs: UTF16.self) {
        CreateFileW($0, access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil, DWORD(OPEN_EXISTING), 0, nil)
    }
    return handle == INVALID_HANDLE_VALUE ? nil : handle
}

private func mode(of handle: HANDLE?) -> DWORD? {
    var mode: DWORD = 0
    guard let handle, GetConsoleMode(handle, &mode) else { return nil }
    return mode
}

/// Puts the console back as it was found. May be called several times and from any thread.
private func restoreConsoleNow() {
    if screenActive {
        screenActive = false
        var written: DWORD = 0
        _ = WriteConsoleW(consoleOutput, leaveScreenUnits, DWORD(leaveScreenUnits.count), &written, nil)
    }
    if let mode = savedOutputMode { _ = SetConsoleMode(consoleOutput, mode) }
    if let mode = savedInputMode { _ = SetConsoleMode(consoleInput, mode) }
}

/// Ctrl-Break, the window that closes, the end of the Windows session; and Ctrl-C while a question
/// is asked. Called on a thread of its own; Windows would end the program when it returns.
private func consoleControl(_ event: DWORD) -> WindowsBool {
    if screenActive, let end = onScreenEnd {
        // The main queue disconnects and leaves properly. Windows waits five seconds at most.
        DispatchQueue.main.async(execute: end)
        Sleep(3000)
    }
    endInterrupted()
}

/// By `exit`, for the runtime of Swift: it changed the code page of the output at the start, and
/// gives it back then. The status is the one Windows gives to what Ctrl-C ends.
private func endInterrupted() -> Never {
    consoleGivenBack = true
    restoreConsoleNow()
    exit(Int32(bitPattern: 0xC000_013A))
}

private func crashFilter(_ exception: UnsafeMutablePointer<_EXCEPTION_POINTERS>?) -> LONG {
    consoleGivenBack = true
    restoreConsoleNow()
    return 0 // EXCEPTION_CONTINUE_SEARCH: the crash follows its course
}

enum Terminal {
    static let standardOutput: Int32 = 1

    /// True when standard input and output are both a console.
    static var isInteractive: Bool {
        mode(of: GetStdHandle(STD_INPUT_HANDLE)) != nil && mode(of: GetStdHandle(STD_OUTPUT_HANDLE)) != nil
    }

    /// Escape sequences, in both directions, came with Windows 10 1703, and the classic console can
    /// be told to do without them. Tried, then put back.
    static var refusal: String? {
        let output = GetStdHandle(STD_OUTPUT_HANDLE), input = GetStdHandle(STD_INPUT_HANDLE)
        guard let outputMode = mode(of: output), let inputMode = mode(of: input) else {
            return "there is no console. Use --batch to drive wire from a script."
        }
        let draws = SetConsoleMode(output, outputMode | DWORD(ENABLE_VIRTUAL_TERMINAL_PROCESSING))
        let reads = SetConsoleMode(input, inputMode | DWORD(ENABLE_VIRTUAL_TERMINAL_INPUT))
        _ = SetConsoleMode(output, outputMode)
        _ = SetConsoleMode(input, inputMode)
        guard !draws || !reads else { return nil }
        return "this console is too old for the full-screen interface, or set to its legacy mode. "
            + "Use Windows Terminal, or --batch: commands on standard input, plain lines on standard output."
    }

    static func colorDepth(environment: [String: String]) -> ColorDepth {
        ColorDepth.detectOnWindows(environment: environment)
    }

    /// The classic console and Windows Terminal do not measure every emoji alike.
    static let placesAfterWideCharacters = true

    /// Opens the console and remembers how it is set; it is put back however the program ends, short
    /// of being killed from outside.
    @discardableResult
    private static func remember() -> Bool {
        guard savedInputMode == nil else { return true }
        consoleInput = openConsole("CONIN$")
        consoleOutput = openConsole("CONOUT$")
        guard let input = mode(of: consoleInput), let output = mode(of: consoleOutput) else { return false }
        savedInputMode = input
        savedOutputMode = output
        // A program may be started with Ctrl-C turned off, which it inherits: at a question, it must work.
        _ = SetConsoleCtrlHandler(nil, false)
        _ = SetConsoleCtrlHandler(consoleControl, true)
        _ = SetUnhandledExceptionFilter(crashFilter)
        atexit { restoreConsoleNow() }
        return true
    }

    static func restore() {
        restoreConsoleNow()
    }

    /// Takes the whole screen for the interface, keys unechoed and one by one.
    static func takeScreen() {
        guard remember(), let inputMode = savedInputMode, let outputMode = savedOutputMode else { return }
        // The library prints on standard output: it would land in the middle of the screen.
        _ = OutputRedirection.divertStandardOutput(toStandardError: false)

        // Ctrl-C is a key like another. The selection with the mouse is left as the user has it.
        let cooked = DWORD(ENABLE_PROCESSED_INPUT | ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_MOUSE_INPUT)
        _ = SetConsoleMode(consoleInput, (inputMode & ~cooked) | DWORD(ENABLE_VIRTUAL_TERMINAL_INPUT | ENABLE_WINDOW_INPUT))
        _ = FlushConsoleInputBuffer(consoleInput)
        _ = SetConsoleMode(consoleOutput, outputMode | DWORD(ENABLE_PROCESSED_OUTPUT | ENABLE_WRAP_AT_EOL_OUTPUT
                                                             | ENABLE_VIRTUAL_TERMINAL_PROCESSING))
        screenActive = true
        writeAll("\u{1B}[?1049h\u{1B}[?7l\u{1B}[?2004h\u{1B}[2J\u{1B}[H")
    }

    /// Columns and rows of the window; 80 by 24 when it cannot be asked.
    static func size() -> (width: Int, height: Int) {
        var info = CONSOLE_SCREEN_BUFFER_INFO()
        guard GetConsoleScreenBufferInfo(consoleOutput, &info) else { return (80, 24) }
        let window = info.srWindow
        let width = Int(window.Right) - Int(window.Left) + 1, height = Int(window.Bottom) - Int(window.Top) + 1
        return width > 0 && height > 0 ? (width, height) : (80, 24)
    }

    /// Writes on the console, or as UTF-8 on `descriptor` when one is given.
    static func writeAll(_ text: String, descriptor: Int32? = nil) {
        if let descriptor {
            writeBytes(Array(text.utf8), descriptor: descriptor)
            return
        }
        guard !consoleGivenBack else { return }
        let units = Array(text.utf16)
        var offset = 0
        while offset < units.count {
            // Older consoles refuse large writes. A character must not be cut in two.
            var end = min(units.count, offset + 8192)
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            var written: DWORD = 0
            let done = units.withUnsafeBufferPointer {
                WriteConsoleW(consoleOutput, $0.baseAddress! + offset, DWORD(end - offset), &written, nil)
            }
            guard done, written > 0 else { break }
            offset += Int(written)
        }
    }

    private static func writeBytes(_ bytes: [UInt8], descriptor: Int32) {
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBufferPointer { buffer in
                _write(descriptor, buffer.baseAddress! + offset, UInt32(buffer.count - offset))
            }
            guard written > 0 else { break }
            offset += Int(written)
        }
    }

    private static var isFirstCommand = true

    /// The next line of standard input. PowerShell may put a byte order mark before the first
    /// one: left there, a command would be taken for text and said in the chat.
    static func readCommand() -> String? {
        guard let line = readLine(strippingNewline: true) else { return nil }
        defer { isFirstCommand = false }
        guard isFirstCommand, line.unicodeScalars.first == "\u{FEFF}" else { return line }
        return String(line.unicodeScalars.dropFirst())
    }

    /// Asks a question on the console and reads the answer, without showing it when `secret`.
    /// Returns nil when there is no console to ask on, or at end of input (Ctrl-Z, then Enter).
    static func ask(_ prompt: String, secret: Bool) -> String? {
        guard remember(), let inputMode = savedInputMode else { return nil }
        writeAll(prompt)
        var asking = (inputMode & ~DWORD(ENABLE_VIRTUAL_TERMINAL_INPUT)) | DWORD(ENABLE_PROCESSED_INPUT | ENABLE_LINE_INPUT)
        if secret { asking &= ~DWORD(ENABLE_ECHO_INPUT) } else { asking |= DWORD(ENABLE_ECHO_INPUT) }
        // Never read a password that would be shown.
        guard SetConsoleMode(consoleInput, asking) else { return nil }
        defer {
            _ = SetConsoleMode(consoleInput, inputMode)
            if secret { writeAll("\r\n") }
        }

        var units: [UInt16] = []
        var buffer = [UInt16](repeating: 0, count: 512)
        while units.last != 0x0A {
            var count: DWORD = 0
            SetLastError(0)
            let done = ReadConsoleW(consoleInput, &buffer, DWORD(buffer.count), &count, nil)
            let error = GetLastError()
            guard done, count > 0 else {
                if error == DWORD(ERROR_OPERATION_ABORTED) {
                    // Ctrl-C: another thread is ending the program. Never go on with what was typed.
                    Sleep(2000)
                    endInterrupted()
                }
                if units.isEmpty { return nil }
                break
            }
            units += buffer[..<Int(count)]
        }
        while let last = units.last, last == 0x0A || last == 0x0D { units.removeLast() }
        if units.first == 0x1A { return nil }
        return String(decoding: units, as: UTF16.self)
    }
}

/// Reads the keyboard on its own thread and hands the bytes over on the main queue.
final class KeyboardReader {
    private let handler: ([UInt8]) -> Void
    private let onEnd: () -> Void

    init(handler: @escaping ([UInt8]) -> Void, onEnd: @escaping () -> Void) {
        self.handler = handler
        self.onEnd = onEnd
    }

    func start() {
        let thread = Thread { [handler, onEnd] in
            var decoder = ConsoleInputDecoder()
            var records = [INPUT_RECORD](repeating: INPUT_RECORD(), count: 256)
            while true {
                var count: DWORD = 0
                guard ReadConsoleInputW(consoleInput, &records, DWORD(records.count), &count) else {
                    // The console went away.
                    DispatchQueue.main.async { onEnd() }
                    return
                }
                var bytes: [UInt8] = []
                var resized = false
                for record in records[..<Int(count)] {
                    switch Int32(record.EventType) {
                    case KEY_EVENT:
                        let key = record.Event.KeyEvent
                        bytes += decoder.feed(ConsoleKeyEvent(isDown: key.bKeyDown.boolValue, unit: key.uChar.UnicodeChar,
                                                              virtualKey: key.wVirtualKeyCode, repeatCount: Int(key.wRepeatCount)))
                    case WINDOW_BUFFER_SIZE_EVENT:
                        resized = true
                    default:
                        break
                    }
                }
                if resized { DispatchQueue.main.async { onScreenResize?() } }
                if !bytes.isEmpty { DispatchQueue.main.async { [bytes] in handler(bytes) } }
            }
        }
        thread.name = "wire.keyboard"
        thread.start()
    }
}

/// What happens to the console itself, handed over on the main queue. The changes of size come with
/// the keys, the end by `consoleControl`.
final class ScreenEvents {
    func watch(resize: @escaping () -> Void, end: @escaping () -> Void) {
        onScreenResize = resize
        onScreenEnd = end
    }
}

private let interruptionLock = NSLock()
private var interruptions: [Int32: () -> Void] = [:]

/// Called by the C library on a thread of its own, not in the middle of another.
private func interruptionHandler(_ number: Int32) {
    interruptionLock.lock()
    let handler = interruptions[number]
    interruptionLock.unlock()
    if let handler { DispatchQueue.main.async(execute: handler) }
}

/// Batch mode: Ctrl-C is the only interruption Windows sends to a program as a signal.
final class SignalWatcher {
    func watch(_ number: Int32, handler: @escaping () -> Void) {
        interruptionLock.lock()
        interruptions[number] = handler
        interruptionLock.unlock()
        _ = signal(number, interruptionHandler)
    }
}

/// Sends the output of the library (it logs with `print`) away from the lines of batch mode, or
/// from the screen.
enum OutputRedirection {
    private static var consoleEncoding: UInt32 = 0

    /// Makes descriptor 1 point where standard error points, or both nowhere, and returns a copy of
    /// the original standard output for the program's own use, on which bytes go through unchanged.
    static func divertStandardOutput(toStandardError: Bool) -> Int32 {
        fflush(stdout)
        let original = _dup(Terminal.standardOutput)
        guard toStandardError else {
            var null: Int32 = -1
            if _sopen_s(&null, "NUL", _O_WRONLY, _SH_DENYNO, 0) == 0 {
                _ = _dup2(null, Terminal.standardOutput)
                _ = _dup2(null, 2)
                _ = _close(null)
            }
            return original
        }
        _ = _dup2(2, Terminal.standardOutput)
        _ = _setmode(original, _O_BINARY)
        if _isatty(original) != 0 {
            // A console shows UTF-8 only when told so. It outlives this program: put back at the end.
            consoleEncoding = GetConsoleOutputCP()
            _ = SetConsoleOutputCP(UInt32(CP_UTF8))
            atexit { _ = SetConsoleOutputCP(OutputRedirection.consoleEncoding) }
        }
        return original
    }
}
#endif
