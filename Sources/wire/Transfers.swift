// Downloads and uploads. Each transfer uses a connection of its own, as the protocol
// requires, on its own thread, and reports its progress to the engine.

import Foundation
import WireCore
import WiredSwift

final class TransferManager {
    private unowned let session: Session
    private let lock = NSLock()
    private var nextID = 1
    private var active: [Int: Running] = [:]
    /// Where downloads go when no place is given.
    var downloadDirectory = FileManager.default.currentDirectoryPath
    /// The least time between two progress reports of one transfer.
    var reportInterval: TimeInterval = 0.25
    static let partialSuffix = ".wirepart"
    private static let ioTimeout: TimeInterval = 120

    init(session: Session) {
        self.session = session
    }

    /// True while a transfer is running.
    var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !active.isEmpty
    }

    /// A transfer in progress: what it writes, and what ends it from another thread.
    private struct Running {
        let direction: TransferProgress.Direction
        let destination: String
        var connection: Connection?
        var isCancelled = false
    }

    private struct Cancelled: Error {}

    /// Ends a transfer, wherever it is: connecting, waiting in the queue of the server, or running. The server
    /// gives its place to the next one, and what was received or sent stays, to be continued.
    func cancel(_ id: Int) {
        lock.lock()
        active[id]?.isCancelled = true
        let connection = active[id]?.connection
        lock.unlock()
        connection?.abort()
    }

    private func isCancelled(_ id: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active[id]?.isCancelled ?? false
    }

    /// A connection for a transfer, which `cancel` can end from then on.
    private func connect(_ id: Int) throws -> Connection {
        let connection = session.makeConnection(interactive: false)
        lock.lock()
        let isCancelled = active[id]?.isCancelled ?? false
        active[id]?.connection = connection
        lock.unlock()
        if isCancelled { throw Cancelled() }
        do {
            try connection.connect(withUrl: session.account.url)
        } catch {
            connection.disconnect()
            throw error
        }
        return connection
    }

    /// Two transfers must not write the same file. One that was just cancelled is given the time to let it go.
    private func waitForDestination(_ id: Int) throws {
        for attempt in 0... {
            lock.lock()
            let own = active[id]
            let other = active.first { $0.key < id && $0.value.direction == own?.direction && $0.value.destination == own?.destination }?.value
            lock.unlock()
            guard let other else { return }
            if own?.isCancelled == true { throw Cancelled() }
            guard other.isCancelled, attempt < 200 else { throw Failure(reason: "\(own?.destination ?? "") is already being transferred") }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    /// How a transfer ended.
    private func outcome(_ id: Int, of body: () throws -> Void) -> TransferProgress.State {
        do {
            try waitForDestination(id)
            try body()
            return .finished
        } catch {
            // Its connection was ended on purpose: whatever that broke is not a failure.
            if isCancelled(id) { return .cancelled }
            return .failed((error as? Failure)?.reason ?? Session.describe(error))
        }
    }

    private struct Failure: Error {
        let reason: String
    }

    private func begin(_ direction: TransferProgress.Direction, _ destination: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let id = nextID
        nextID += 1
        active[id] = Running(direction: direction, destination: destination)
        return id
    }

    private func end(_ id: Int) {
        lock.lock()
        active[id] = nil
        lock.unlock()
    }

    static func expand(_ path: String) -> String {
        #if os(Windows)
        let path = path.hasPrefix("~\\") ? "~/" + path.dropFirst(2) : path
        #endif
        let expanded = path == "~" || path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst() : path
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    private static func fileSize(_ path: String) -> UInt64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func isDirectory(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }

    // MARK: Download

    func download(remote: String, local: String?, expectedSize: UInt64?) {
        #if os(Windows)
        // The name comes from the server: "NUL" or "a.txt:b" would open something else than a file.
        let name = LocalFileName.usable(for: Format.lastComponent(remote))
        #else
        let name = Format.lastComponent(remote)
        #endif
        var destination: String
        if let local {
            destination = TransferManager.expand(local)
            if TransferManager.isDirectory(destination) { destination = (destination as NSString).appendingPathComponent(name) }
        } else {
            destination = (TransferManager.expand(downloadDirectory) as NSString).appendingPathComponent(name)
        }
        let id = begin(.download, destination)
        var progress = TransferProgress(id: id, direction: .download, name: name, total: expectedSize ?? 0, destination: destination)
        session.report(progress)

        let thread = Thread { [self] in
            defer { end(id) }
            progress.state = outcome(id) { try runDownload(remote: remote, destination: destination, progress: &progress) }
            session.report(progress)
        }
        thread.name = "wire.download"
        thread.start()
    }

    private func runDownload(remote: String, destination: String, progress: inout TransferProgress) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination) {
            throw Failure(reason: "\(destination) already exists; give another local path, or remove it")
        }
        let folder = (destination as NSString).deletingLastPathComponent
        if !TransferManager.isDirectory(folder) {
            throw Failure(reason: "the folder \(folder) does not exist")
        }
        // What was received by an interrupted download is kept, and continued.
        let partial = destination + TransferManager.partialSuffix
        let offset = TransferManager.fileSize(partial)

        let connection = try connect(progress.id)
        defer { connection.disconnect() }

        let request = P7Message(withName: "wired.transfer.download_file", spec: session.protocolSpec)
        request.addParameter(field: "wired.file.path", value: remote)
        request.addParameter(field: "wired.transfer.data_offset", value: offset)
        request.addParameter(field: "wired.transfer.rsrc_offset", value: UInt64(0))
        guard connection.send(message: request) else { throw Failure(reason: "the request could not be sent") }

        let start = try waitForMessage(named: "wired.transfer.download", on: connection, progress: &progress)
        var remaining = start.uint64(forField: "wired.transfer.data") ?? 0
        var resourceRemaining = start.uint64(forField: "wired.transfer.rsrc") ?? 0

        progress.resumedFrom = offset
        progress.done = offset
        progress.total = offset + remaining
        progress.state = .running
        session.report(progress)

        if !manager.fileExists(atPath: partial) {
            guard manager.createFile(atPath: partial, contents: nil, attributes: [.posixPermissions: 0o644]) else {
                throw Failure(reason: "cannot write in \(folder)")
            }
        }
        guard let handle = FileHandle(forWritingAtPath: partial) else { throw Failure(reason: "cannot write \(partial)") }
        defer { try? handle.close() }
        handle.seekToEndOfFile()

        var meter = SpeedMeter()
        var lastReport = Date()
        while remaining > 0 {
            let data = try connection.socket.readOOB(timeout: TransferManager.ioTimeout)
            // The server must not send more than it announced.
            let accepted = UInt64(data.count) > remaining ? data.prefix(Int(remaining)) : data
            handle.write(accepted)
            remaining -= UInt64(accepted.count)
            progress.done += UInt64(accepted.count)
            meter.add(accepted.count)
            if Date().timeIntervalSince(lastReport) >= reportInterval, remaining > 0 {
                lastReport = Date()
                progress.speed = meter.speed
                session.report(progress)
            }
        }
        // A resource fork has no place on this side: read and dropped.
        while resourceRemaining > 0 {
            let data = try connection.socket.readOOB(timeout: TransferManager.ioTimeout)
            resourceRemaining -= min(resourceRemaining, UInt64(data.count))
        }
        try? handle.close()
        progress.speed = meter.speed

        if manager.fileExists(atPath: destination) {
            throw Failure(reason: "\(destination) appeared meanwhile; the download is kept as \(partial)")
        }
        do {
            try manager.moveItem(atPath: partial, toPath: destination)
        } catch {
            throw Failure(reason: "cannot rename \(partial): \(error.localizedDescription)")
        }
    }

    // MARK: Upload

    func upload(local: String, remoteDirectory: String) {
        let source = TransferManager.expand(local)
        let name = (source as NSString).lastPathComponent
        let remote = Format.remotePath(name, relativeTo: remoteDirectory)
        let id = begin(.upload, remote)
        var progress = TransferProgress(id: id, direction: .upload, name: name, destination: remote)
        session.report(progress)

        let thread = Thread { [self] in
            defer { end(id) }
            progress.state = outcome(id) { try runUpload(source: source, remote: remote, progress: &progress) }
            session.report(progress)
        }
        thread.name = "wire.upload"
        thread.start()
    }

    private func runUpload(source: String, remote: String, progress: inout TransferProgress) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: source) else { throw Failure(reason: "\(source) does not exist") }
        if TransferManager.isDirectory(source) {
            throw Failure(reason: "\(source) is a folder: uploading a whole folder is not handled yet")
        }
        guard manager.isReadableFile(atPath: source), let handle = FileHandle(forReadingAtPath: source) else {
            throw Failure(reason: "\(source) cannot be read")
        }
        defer { try? handle.close() }
        let size = TransferManager.fileSize(source)
        progress.total = size

        let connection = try connect(progress.id)
        defer { connection.disconnect() }

        let request = P7Message(withName: "wired.transfer.upload_file", spec: session.protocolSpec)
        request.addParameter(field: "wired.file.path", value: remote)
        request.addParameter(field: "wired.transfer.data_size", value: size)
        request.addParameter(field: "wired.transfer.rsrc_size", value: UInt64(0))
        #if !os(Windows) // which knows no such permission: the name of a program says it is one
        if manager.isExecutableFile(atPath: source) {
            request.addParameter(field: "wired.file.executable", value: true)
        }
        #endif
        guard connection.send(message: request) else { throw Failure(reason: "the request could not be sent") }

        // The server says where to start: after what it already holds of an interrupted upload.
        let ready = try waitForMessage(named: "wired.transfer.upload_ready", on: connection, progress: &progress)
        let offset = min(size, ready.uint64(forField: "wired.transfer.data_offset") ?? 0)
        var remaining = size - offset

        let upload = P7Message(withName: "wired.transfer.upload", spec: session.protocolSpec)
        upload.addParameter(field: "wired.file.path", value: remote)
        upload.addParameter(field: "wired.transfer.data", value: remaining)
        upload.addParameter(field: "wired.transfer.rsrc", value: UInt64(0))
        upload.addParameter(field: "wired.transfer.finderinfo", value: Data(count: 32).base64EncodedData())
        guard connection.send(message: upload) else { throw Failure(reason: "the upload could not be started") }

        progress.resumedFrom = offset
        progress.done = offset
        progress.state = .running
        session.report(progress)

        handle.seek(toFileOffset: offset)
        var meter = SpeedMeter()
        // Small blocks when the link, or the limit of the server, is slow: the progress stays even.
        var sizer = TransferBlockSizer()
        var lastReport = Date()
        while remaining > 0 {
            let wanted = Int(min(remaining, UInt64(sizer.size)))
            let chunk = handle.readData(ofLength: wanted)
            if chunk.isEmpty { throw Failure(reason: "\(source) became shorter while it was sent") }
            try connection.socket.writeOOB(data: chunk, timeout: TransferManager.ioTimeout)
            sizer.sent(chunk.count)
            remaining -= UInt64(chunk.count)
            progress.done += UInt64(chunk.count)
            meter.add(chunk.count)
            if Date().timeIntervalSince(lastReport) >= reportInterval, remaining > 0 {
                lastReport = Date()
                progress.speed = meter.speed
                session.report(progress)
            }
        }
        progress.speed = meter.speed

        // Everything is sent, but the server still has to write it and to give the file its name.
        // It answers this once done: before, the file cannot be downloaded, and may yet be refused.
        guard connection.send(message: P7Message(withName: "wired.send_ping", spec: session.protocolSpec)) else {
            throw Failure(reason: "the server did not confirm that it has the file")
        }
        _ = try waitForMessage(named: "wired.ping", on: connection, progress: &progress, isPatient: true)
    }

    // MARK: Protocol

    /// Reads until the awaited message: a place in the queue is reported, a ping answered,
    /// an error ends the transfer.
    private func waitForMessage(named name: String, on connection: Connection, progress: inout TransferProgress,
                                isPatient: Bool = false) throws -> P7Message {
        let spec = session.protocolSpec
        var silentReads = 0
        while true {
            let message: P7Message
            do {
                message = try connection.readMessage()
                silentReads = 0
            } catch {
                // A read gives up after some seconds of silence: while queued, silence is normal.
                if isCancelled(progress.id) { throw Cancelled() }
                silentReads += 1
                var maySayNothing = isPatient
                if case .queued = progress.state { maySayNothing = true }
                guard connection.isConnected(), maySayNothing, silentReads < 360 else {
                    throw Failure(reason: "the server did not answer (\(Session.describe(error)))")
                }
                continue
            }
            switch message.name ?? "" {
            case name:
                return message
            case "wired.transfer.queue":
                let position = Int(message.uint32(forField: "wired.transfer.queue_position") ?? 0)
                if position > 0 {
                    progress.state = .queued(position: position)
                    session.report(progress)
                }
            case "wired.send_ping":
                let reply = P7Message(withName: "wired.ping", spec: spec)
                if let transaction = message.uint32(forField: "wired.transaction") {
                    reply.addParameter(field: "wired.transaction", value: transaction)
                }
                _ = connection.socket.write(reply)
            case "wired.error":
                let errorName = spec.error(forMessage: message)?.name ?? "wired.error"
                let short = errorName.replacingOccurrences(of: "wired.error.", with: "").replacingOccurrences(of: "_", with: " ")
                let detail = message.string(forField: "wired.error.string") ?? ""
                throw Failure(reason: "the server refused: \(short)" + (detail.isEmpty || detail == errorName ? "" : " (\(TextWidth.sanitize(detail)))"))
            default:
                continue
            }
        }
    }
}

/// Speed over the last seconds: it follows a slower link, or a limit changed on the server.
struct SpeedMeter {
    private static let window: TimeInterval = 5
    private var since = Date()
    private var samples: [(date: Date, bytes: Int)] = []

    mutating func add(_ count: Int) {
        let now = Date()
        if let last = samples.last, now.timeIntervalSince(last.date) < 0.1 {
            samples[samples.count - 1].bytes += count
        } else {
            samples.append((now, count))
        }
        while let first = samples.first, now.timeIntervalSince(first.date) > SpeedMeter.window {
            since = first.date
            samples.removeFirst()
        }
    }

    var speed: Double {
        let elapsed = Date().timeIntervalSince(since)
        return elapsed > 0.05 ? Double(samples.reduce(0) { $0 + $1.bytes }) / elapsed : 0
    }
}
