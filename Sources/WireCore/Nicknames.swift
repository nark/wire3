// Nicknames in what is written: the rule every client shares, given by the application.

/// Nicknames that complete what is being typed. Places are counted in characters.
public struct NickCompletion {
    /// Where what a nickname replaces begins, its `@` included.
    public let start: Int
    /// Typed after a `@`, which the nickname then keeps.
    public let hasAt: Bool
    /// In the order they should be proposed.
    public let nicks: [String]
    /// The text once a nickname is chosen, and where the cursor goes.
    public let applying: (_ nick: String) -> (text: String, cursor: Int)

    public init(start: Int, hasAt: Bool, nicks: [String], applying: @escaping (_ nick: String) -> (text: String, cursor: Int)) {
        self.start = start
        self.hasAt = hasAt
        self.nicks = nicks
        self.applying = applying
    }
}

/// When a text names somebody, and what completes a nickname. WiredSwift holds the rule (`Mentions`) for all
/// the clients: there is none here, and nobody is named as long as the application has not given it.
public struct NickRule {
    /// True when `text` names `nick`; `others` are the nicknames it may be a part of.
    public var names: (_ nick: String, _ text: String, _ others: [String]) -> Bool
    /// What completes the word before `cursor`, on a press of Tab.
    public var completion: (_ text: String, _ cursor: Int, _ nicks: [String]) -> NickCompletion?

    public init(names: @escaping (_ nick: String, _ text: String, _ others: [String]) -> Bool,
                completion: @escaping (_ text: String, _ cursor: Int, _ nicks: [String]) -> NickCompletion?) {
        self.names = names
        self.completion = completion
    }

    public static let none = NickRule(names: { _, _, _ in false }, completion: { _, _, _ in nil })
}
