// What both front ends share: the engine, the session, the configuration.

import Foundation
import WireCore
import WiredSwift

final class Client {
    let engine = Engine()
    let session: Session
    private var config: WireConfig
    private let paths: ConfigPaths

    /// Called when the user asks to leave.
    var onQuit: (() -> Void)?
    /// Batch mode only: `/sleep` and `/wait`.
    var onSleep: ((Double) -> Void)?
    var onWaitTransfers: (() -> Void)?

    init(spec: P7Spec, account: Account, trust: KnownServerIdentities, config: WireConfig, paths: ConfigPaths, options: Options) {
        self.config = config
        self.paths = paths
        let engine = self.engine
        session = Session(spec: spec, account: account, trust: trust, debug: options.debug) { event in
            engine.receive(event)
        }
        if let downloads = options.downloads ?? config.downloads {
            session.transfers.downloadDirectory = downloads
        }
        engine.nickRule = .shared
        engine.linkRule = .shared
        // A link given outside Wired names this server, and its port when it is not the usual one.
        let host = account.host.contains(":") ? "[\(account.host)]" : account.host
        engine.linkServer = account.port == Wired.wiredPort ? host : "\(host):\(account.port)"
        engine.onRequest = { [weak self] request in self?.handle(request) }
    }

    private func handle(_ request: Request) {
        if session.perform(request) { return }
        switch request {
        case .quit:
            onQuit?()
        case .sleep(let seconds):
            if let onSleep { onSleep(seconds) } else { engine.note("/sleep is for batch mode.", isError: true) }
        case .waitTransfers:
            if let onWaitTransfers { onWaitTransfers() } else { engine.note("/wait is for batch mode.", isError: true) }
        case .listBookmarks:
            if config.bookmarks.isEmpty {
                engine.note("No bookmark. /bookmark <name> saves this server.")
            } else {
                engine.note("Bookmarks (\(paths.configFile.path)):")
                for bookmark in config.bookmarks {
                    let target = Target(host: bookmark.host, port: bookmark.port, login: bookmark.login)
                    engine.note("  \(bookmark.name)  \(target.display)" + (bookmark.nick.map { "  as \($0)" } ?? ""))
                }
            }
        case .saveBookmark(let name):
            let account = session.account
            // Read again first: the file may have been edited since wire started.
            do {
                var latest = try ConfigStore.load(from: paths.configFile)
                latest.setBookmark(Bookmark(name: name, host: account.host, port: account.port, login: account.login, nick: account.nick))
                try ConfigStore.save(latest, to: paths.configFile)
                config = latest
                engine.note("Bookmark \"\(name)\" saved in \(paths.configFile.path) (without the password). Use it with: wire \(name)")
            } catch {
                engine.note("The bookmark was not saved: \(error)", isError: true)
            }
        default:
            break
        }
    }
}
