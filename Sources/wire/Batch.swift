// Batch mode: commands on standard input, plain lines on standard output, no screen.

import Foundation
import WireCore

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

final class Batch {
    private let client: Client
    private let linger: Double
    private var output = Terminal.standardOutput
    private let signals = SignalWatcher()
    private let ready = DispatchSemaphore(value: 0)
    private var readySignalled = false
    /// Set on the main queue, read by the input thread after each command.
    private var pendingSleep: Double = 0
    private var pendingWait = false
    private var leaving = false

    init(client: Client, linger: Double) {
        self.client = client
        self.linger = linger
    }

    func start() {
        // The library prints on standard output: sent to standard error, so that standard
        // output only carries the lines documented.
        output = OutputRedirection.divertStandardOutput(toStandardError: true)
        let engine = client.engine
        engine.progressLines = true
        client.session.transfers.reportInterval = 1

        engine.onLine = { [weak self] buffer, line in
            self?.printLine("[\(buffer.label)] \(line.plain)")
        }
        // Beside the line itself, which stays what it has always been.
        engine.onMention = { [weak self] buffer, nick, text in
            self?.printLine("[\(buffer.label)] @@ <\(nick)> \(text)")
        }
        engine.onChange = { [weak self] in
            guard let self, !self.readySignalled, engine.isSettled else { return }
            self.readySignalled = true
            self.ready.signal()
        }
        client.onQuit = { [weak self] in self?.leave(code: 0) }
        client.onSleep = { [weak self] seconds in self?.pendingSleep = seconds }
        client.onWaitTransfers = { [weak self] in self?.pendingWait = true }
        client.session.onGiveUp = { [weak self] in self?.leave(code: 2) }
        signals.watch(SIGINT) { [weak self] in self?.leave(code: 130) }
        signals.watch(SIGTERM) { [weak self] in self?.leave(code: 143) }
        #if !os(Windows)
        signal(SIGPIPE, SIG_IGN)
        #endif

        client.session.start()

        let thread = Thread { [weak self] in self?.readCommands() }
        thread.name = "wire.batch"
        thread.start()
    }

    private func printLine(_ text: String) {
        Terminal.writeAll(text + "\n", descriptor: output)
    }

    private func leave(code: Int32) {
        guard !leaving else { return }
        leaving = true
        client.session.stop()
        exit(code)
    }

    private func waitForTransfers() {
        // A transfer asked for a moment ago may not have started yet.
        Thread.sleep(forTimeInterval: 0.2)
        while client.session.transfers.isBusy { Thread.sleep(forTimeInterval: 0.1) }
        // Its last report is on its way to the main queue.
        DispatchQueue.main.sync {}
    }

    /// Runs on its own thread: one command at a time, each handled on the main queue.
    private func readCommands() {
        // Commands are of no use before the login is done.
        if ready.wait(timeout: .now() + 60) == .timedOut {
            DispatchQueue.main.sync {
                self.printLine("[server] !! Not connected after 60 seconds, giving up.")
                self.leave(code: 2)
            }
            return
        }
        while let line = Terminal.readCommand() {
            var sleep: Double = 0
            var wait = false
            DispatchQueue.main.sync {
                self.client.engine.submit(line)
                sleep = self.pendingSleep
                wait = self.pendingWait
                self.pendingSleep = 0
                self.pendingWait = false
            }
            if sleep > 0 { Thread.sleep(forTimeInterval: sleep) }
            if wait { waitForTransfers() }
        }
        // End of input: what is running is finished, late answers are given time to arrive.
        waitForTransfers()
        Thread.sleep(forTimeInterval: linger)
        DispatchQueue.main.sync { self.leave(code: 0) }
    }
}
