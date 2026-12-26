// The rule of nicknames of the library, as the engine takes it.

import WireCore
import WiredSwift

extension NickRule {
    static let shared = NickRule(names: { nick, text, others in
        Mentions.contains(nick, in: text, others: others)
    }, completion: { text, cursor, nicks in
        let index = text.index(text.startIndex, offsetBy: min(max(0, cursor), text.count))
        guard let found = Mentions.completion(in: text, at: index, nicks: nicks, isAsked: true) else { return nil }
        return NickCompletion(start: text[..<found.range.lowerBound].count, hasAt: found.hasAt, nicks: found.nicks) { nick in
            let (whole, cursor) = found.applying(nick, to: text)
            return (whole, whole[..<cursor].count)
        }
    })
}
