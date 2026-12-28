// The rule of links of the library, as the engine takes it: what is shared in a chat is said the
// same way, and read the same way, by every Wired client.

import WireCore
import Foundation
import WiredSwift

extension LinkRule {
    static let shared = LinkRule(pieces: { message in
        WiredLink.pieces(of: message).map { piece in
            switch piece {
            case .text(let text):
                return .text(text)
            case let .shared(title, link):
                // A link to another server stays as it was said.
                guard link.server == nil else { return .text(WiredLink.line(title: title, link: link)) }
                return .shared(title: title, link: SharedLink(link))
            }
        }
    }, parse: { text in
        WiredLink(text).map { (SharedLink($0.onItsServer), $0.server) }
    }, make: { target, server in
        SharedLink(WiredLink(WiredLink.Target(target), server: server))
    }, line: { title, link in
        WiredLink.line(title: title, link: WiredLink(WiredLink.Target(link.target)))
    })
}

extension SharedLink {
    init(_ link: WiredLink) {
        let target: Target
        switch link.target {
        case let .thread(board, thread, post): target = .thread(board: board, thread: thread, post: post)
        case let .file(path): target = .file(path: path)
        }
        self.init(target, string: link.string)
    }
}

extension WiredLink.Target {
    init(_ target: SharedLink.Target) {
        switch target {
        case let .thread(board, thread, post):
            // Boards are named without a leading slash in a link.
            let board = board.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.flatMap { $0.isEmpty ? nil : $0 }
            self = .thread(board: board, thread: thread.uppercased(), post: post?.uppercased())
        case let .file(path):
            self = .file(path: path)
        }
    }
}
