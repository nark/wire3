// The terminal: raw mode, size, drawing, and putting everything back on the way out.
// Plain termios and escape sequences, so that it builds on every POSIX system.
// Terminal+Windows.swift is the same layer for the console of Windows.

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

// State read by signal handlers: plain globals, written before the handlers are installed.
private var savedAttributes = termios()
private var savedDescriptor: Int32 = -1
private var screenActive = false
/// Where the screen is drawn: a copy of the original standard output.
private var outputDescriptor: Int32 = STDOUT_FILENO
/// Leaves the alternate screen, turns line wrapping and the cursor back on, ends bracketed paste.
private let leaveScreenBytes: [UInt8] = Array("\u{1B}[0m\u{1B}[?2004l\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l".utf8)

/// Puts the terminal back as it was found. Only calls that are safe in a signal handler.
private func restoreTerminalNow() {
    if screenActive {
        screenActive = false
        leaveScreenBytes.withUnsafeBufferPointer { buffer in
            _ = write(outputDescriptor, buffer.baseAddress, buffer.count)
        }
    }
    if savedDescriptor >= 0 {
        _ = tcsetattr(savedDescriptor, TCSANOW, &savedAttributes)
    }
}

private func fatalSignalHandler(_ number: Int32) {
    restoreTerminalNow()
    signal(number, SIG_DFL)
    raise(number)
}

enum Terminal {
    static let standardOutput = STDOUT_FILENO

    /// True when standard input and output are both a terminal.
    static var isInteractive: Bool {
        isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
    }

    /// Why the full-screen interface cannot be shown on this terminal, if it cannot.
    static var refusal: String? { nil }

    /// The colours to use, from the environment.
    static func colorDepth(environment: [String: String]) -> ColorDepth {
        ColorDepth.detect(environment: environment)
    }

    /// Whether the cursor is placed again after each character whose width terminals dispute.
    static let placesAfterWideCharacters = false

    /// Takes the whole screen for the interface, keys unechoed and one by one.
    static func takeScreen() {
        remember(descriptor: STDIN_FILENO)
        // The library prints on standard output: it would land in the middle of the screen.
        setOutput(OutputRedirection.divertStandardOutput(toStandardError: false))
        enterRawMode()
        enterScreen()
    }

    /// Remembers how the terminal is set, and makes sure it is put back if the program dies
    /// from a signal (a crash, or Ctrl-C while a password is asked).
    static func remember(descriptor: Int32) {
        guard savedDescriptor < 0, tcgetattr(descriptor, &savedAttributes) == 0 else { return }
        savedDescriptor = descriptor
        for number in [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGINT, SIGQUIT] {
            signal(number, fatalSignalHandler)
        }
        atexit { restoreTerminalNow() }
    }

    /// Draws on `descriptor` from now on.
    static func setOutput(_ descriptor: Int32) {
        outputDescriptor = descriptor
    }

    static func restore() {
        restoreTerminalNow()
    }

    /// Keys come one by one, unechoed, and Ctrl-C is a key like another.
    static func enterRawMode() {
        guard savedDescriptor >= 0 else { return }
        var raw = savedAttributes
        raw.c_iflag &= ~tcflag_t(BRKINT | ICRNL | INPCK | ISTRIP | IXON)
        raw.c_oflag &= ~tcflag_t(OPOST)
        raw.c_cflag |= tcflag_t(CS8)
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | IEXTEN | ISIG)
        withUnsafeMutablePointer(to: &raw.c_cc) { pointer in
            pointer.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { characters in
                characters[Int(VMIN)] = 1
                characters[Int(VTIME)] = 0
            }
        }
        _ = tcsetattr(savedDescriptor, TCSAFLUSH, &raw)
    }

    /// Switches to the alternate screen, without line wrapping, with bracketed paste.
    static func enterScreen() {
        screenActive = true
        writeAll("\u{1B}[?1049h\u{1B}[?7l\u{1B}[?2004h\u{1B}[2J\u{1B}[H")
    }

    /// Columns and rows of the terminal; 80 by 24 when it cannot be asked.
    static func size() -> (width: Int, height: Int) {
        var window = winsize()
        #if os(Linux) || os(Android)
        let request = UInt(TIOCGWINSZ)
        #else
        // _IOR('t', 104, struct winsize) on Darwin and the BSDs, where the macro is not
        // visible from Swift.
        let request: UInt = 0x4008_7468
        #endif
        if ioctl(outputDescriptor, request, &window) == 0, window.ws_col > 0, window.ws_row > 0 {
            return (Int(window.ws_col), Int(window.ws_row))
        }
        let environment = ProcessInfo.processInfo.environment
        if let columns = environment["COLUMNS"].flatMap({ Int($0) }), let lines = environment["LINES"].flatMap({ Int($0) }),
           columns > 0, lines > 0 {
            return (columns, lines)
        }
        return (80, 24)
    }

    static func writeAll(_ text: String, descriptor: Int32? = nil) {
        let descriptor = descriptor ?? outputDescriptor
        var bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeMutableBufferPointer { buffer in
                write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
            }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR || errno == EAGAIN {
                continue
            } else {
                break
            }
        }
    }

    /// The next line of standard input, in batch mode.
    static func readCommand() -> String? {
        readLine(strippingNewline: true)
    }

    /// Asks a question on the terminal and reads the answer, without showing it when `secret`.
    /// Returns nil when there is no terminal to ask on, or at end of input.
    static func ask(_ prompt: String, secret: Bool) -> String? {
        let descriptor = open("/dev/tty", O_RDWR)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        writeAll(prompt, descriptor: descriptor)

        var original = termios()
        let hasAttributes = tcgetattr(descriptor, &original) == 0
        if secret, hasAttributes {
            // Remembered first, so that Ctrl-C while typing does not leave the echo off.
            remember(descriptor: STDIN_FILENO)
            var silent = original
            silent.c_lflag &= ~tcflag_t(ECHO)
            silent.c_lflag |= tcflag_t(ICANON | ISIG)
            _ = tcsetattr(descriptor, TCSAFLUSH, &silent)
        }
        defer {
            if secret, hasAttributes {
                _ = tcsetattr(descriptor, TCSAFLUSH, &original)
                writeAll("\n", descriptor: descriptor)
            }
        }

        var bytes: [UInt8] = []
        var byte: UInt8 = 0
        while true {
            let count = read(descriptor, &byte, 1)
            if count == 1 {
                if byte == 0x0A { break }
                if byte != 0x0D { bytes.append(byte) }
            } else if count < 0, errno == EINTR {
                continue
            } else {
                if bytes.isEmpty { return nil }
                break
            }
        }
        return String(decoding: bytes, as: UTF8.self)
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
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = buffer.withUnsafeMutableBufferPointer { read(STDIN_FILENO, $0.baseAddress, $0.count) }
                if count > 0 {
                    let bytes = Array(buffer[..<count])
                    DispatchQueue.main.async { handler(bytes) }
                } else if count < 0, errno == EINTR || errno == EAGAIN {
                    continue
                } else {
                    // The terminal went away.
                    DispatchQueue.main.async { onEnd() }
                    return
                }
            }
        }
        thread.name = "wire.keyboard"
        thread.start()
    }
}

/// Signals handled as events on the main queue.
final class SignalWatcher {
    private var sources: [DispatchSourceSignal] = []

    func watch(_ number: Int32, handler: @escaping () -> Void) {
        // The default action must be off for the source to be the only one to act.
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler(handler: handler)
        source.resume()
        sources.append(source)
    }
}

/// What happens to the terminal itself, handed over on the main queue.
final class ScreenEvents {
    private let signals = SignalWatcher()

    func watch(resize: @escaping () -> Void, end: @escaping () -> Void) {
        signals.watch(SIGWINCH, handler: resize)
        signals.watch(SIGTERM, handler: end)
        signals.watch(SIGHUP, handler: end)
    }
}

/// Sends the output of the library (it logs with `print`) away from the screen.
enum OutputRedirection {
    /// Makes file descriptor 1 point where descriptor `target` points, and returns a copy of
    /// the original standard output for the program's own use.
    static func divertStandardOutput(toStandardError: Bool) -> Int32 {
        fflush(stdout)
        let original = dup(STDOUT_FILENO)
        if toStandardError {
            dup2(STDERR_FILENO, STDOUT_FILENO)
        } else {
            let null = open("/dev/null", O_WRONLY)
            if null >= 0 {
                dup2(null, STDOUT_FILENO)
                dup2(null, STDERR_FILENO)
                close(null)
            }
        }
        return original
    }
}
#endif
