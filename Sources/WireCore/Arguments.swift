// The command line.

public struct Options: Equatable {
    public var target: String?
    public var nick: String?
    public var status: String?
    public var icon: String?
    public var batch = false
    public var help = false
    public var version = false
    public var debug = false
    public var noColor = false
    public var bell = false
    public var downloads: String?
    public var spec: String?
    /// Batch mode: seconds to keep listening after the last command.
    public var linger: Double = 1

    public init() {}

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    public static let usage = """
    Usage: wire [options] [wired://]user[:password]@host[:port]
           wire [options] host
           wire [options] bookmark

    A terminal client for Wired 3 servers. Without a login or a password in the
    address, wire asks for them; the password is not shown while typed.

    Options:
      --nick <name>       nickname shown to the others (default: your user name)
      --status <text>     status line shown beside the nickname
      --icon <file>       picture shown beside the nickname: a small PNG or JPEG file
      --downloads <dir>   where /get writes files (default: the current directory)
      --batch             no screen: read commands on standard input, print what
                          happens as plain lines on standard output
      --linger <seconds>  batch mode: time to keep listening after the last
                          command (default: 1)
      --spec <file>       protocol description to use instead of the bundled wired.xml
      --bell              ring the bell of the terminal when a message names you
                          (also: "bell": true in config.json)
      --no-color          no colour and no text attribute (also: NO_COLOR set)
      --debug             print the name of every message received on standard error
      --help, -h          show this help
      --version, -V       show the version

    In batch mode the password is taken from the address, from the bookmark or
    from the WIRE_PASSWORD environment variable; nothing is asked.

    Inside wire, /help lists the commands.
    """

    public static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var index = 0
        var positional: [String] = []
        var onlyPositional = false

        func value(for name: String, inline: String?) throws -> String {
            if let inline { return inline }
            index += 1
            guard index < arguments.count else { throw ParseError(description: "\(name) needs a value") }
            return arguments[index]
        }

        while index < arguments.count {
            let argument = arguments[index]
            if onlyPositional || !argument.hasPrefix("-") || argument == "-" {
                positional.append(argument)
                index += 1
                continue
            }
            if argument == "--" {
                onlyPositional = true
                index += 1
                continue
            }
            var name = argument
            var inline: String?
            if argument.hasPrefix("--"), let equal = argument.firstIndex(of: "=") {
                name = String(argument[..<equal])
                inline = String(argument[argument.index(after: equal)...])
            }
            switch name {
            case "--help", "-h": options.help = true
            case "--version", "-V": options.version = true
            case "--batch": options.batch = true
            case "--debug": options.debug = true
            case "--no-color": options.noColor = true
            case "--bell": options.bell = true
            case "--nick": options.nick = try value(for: name, inline: inline)
            case "--status": options.status = try value(for: name, inline: inline)
            case "--icon": options.icon = try value(for: name, inline: inline)
            case "--downloads": options.downloads = try value(for: name, inline: inline)
            case "--spec": options.spec = try value(for: name, inline: inline)
            case "--linger":
                let text = try value(for: name, inline: inline)
                guard let seconds = Double(text), seconds >= 0, seconds <= 3600 else {
                    throw ParseError(description: "--linger needs a number of seconds, not \"\(text)\"")
                }
                options.linger = seconds
            default:
                throw ParseError(description: "unknown option \(name)")
            }
            index += 1
        }
        guard positional.count <= 1 else {
            throw ParseError(description: "only one server can be given (got \(positional.count) arguments)")
        }
        options.target = positional.first
        return options
    }
}
