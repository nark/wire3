// What batch mode needs from Windows: writing, interruptions, and where the output of the
// library goes. The full-screen interface is not written for Windows: nothing here draws.

#if os(Windows)
import Foundation
import WinSDK

enum Terminal {
    static let standardOutput: Int32 = 1

    /// Only true for the full-screen interface, which refuses to start before asking.
    static let isInteractive = false

    static func ask(_ prompt: String, secret: Bool) -> String? { nil }

    static func writeAll(_ text: String, descriptor: Int32) {
        let bytes = Array(text.utf8)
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

/// Ctrl-C is the only interruption Windows sends to a program as a signal.
final class SignalWatcher {
    func watch(_ number: Int32, handler: @escaping () -> Void) {
        interruptionLock.lock()
        interruptions[number] = handler
        interruptionLock.unlock()
        _ = signal(number, interruptionHandler)
    }
}

/// Sends the output of the library (it logs with `print`) away from the lines of batch mode.
enum OutputRedirection {
    private static var consoleEncoding: UInt32 = 0

    /// Makes descriptor 1 point where standard error points, and returns a copy of the original
    /// standard output for the program's own use, on which bytes go through unchanged.
    static func divertStandardOutput(toStandardError: Bool) -> Int32 {
        fflush(stdout)
        let original = _dup(Terminal.standardOutput)
        if toStandardError { _ = _dup2(2, Terminal.standardOutput) }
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
