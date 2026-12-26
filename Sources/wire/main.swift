// wire — a terminal client for Wired 3 servers.

import Foundation
import WireCore
import WiredSwift

#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("wire: \(message)\n".utf8))
    exit(code)
}

/// The protocol description: the one given, the one built with the library, or the one
/// installed beside the program.
func loadSpec(hint: String?) -> P7Spec {
    if let hint {
        guard let spec = P7Spec(withUrl: URL(fileURLWithPath: hint)) else { fail("cannot read the protocol description \(hint)") }
        return spec
    }
    var candidates: [String] = []
    if let bundled = WiredProtocolSpec.bundledSpecURL()?.path { candidates.append(bundled) }
    let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    let directory = executable.resolvingSymlinksInPath().deletingLastPathComponent()
    candidates += [
        // Where SwiftPM puts the library's resources beside a program it built: a
        // ".resources" folder on Linux, a ".bundle" on macOS.
        directory.appendingPathComponent("WiredSwift_WiredSwift.resources/wired.xml").path,
        directory.appendingPathComponent("WiredSwift_WiredSwift.bundle/wired.xml").path,
        directory.appendingPathComponent("WiredSwift_WiredSwift.bundle/Contents/Resources/wired.xml").path,
        directory.appendingPathComponent("wired.xml").path,
        directory.appendingPathComponent("../share/wire/wired.xml").standardizedFileURL.path,
        // The release archives keep the program in lib/wire, two levels below the prefix.
        directory.appendingPathComponent("../../share/wire/wired.xml").standardizedFileURL.path,
        "/usr/share/wire/wired.xml",
        "/usr/local/share/wire/wired.xml",
        "/opt/homebrew/share/wire/wired.xml"
    ]
    for candidate in candidates where FileManager.default.fileExists(atPath: candidate) {
        if let spec = P7Spec(withUrl: URL(fileURLWithPath: candidate)) { return spec }
    }
    fail("cannot find the protocol description wired.xml (looked in: \(candidates.joined(separator: ", "))). Give it with --spec <file>.")
}

let environment = ProcessInfo.processInfo.environment

let options: Options
do {
    options = try Options.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    fail("\(error)\nTry: wire --help")
}
if options.help {
    print(Options.usage)
    exit(0)
}
if options.version {
    print("wire \(WireVersion.string) (\(WireVersion.build))")
    exit(0)
}

let interactive = !options.batch
if interactive, !Terminal.isInteractive {
    fail("standard input and output are not a terminal. Use --batch to drive wire from a script.")
}
if interactive, let refusal = Terminal.refusal {
    fail(refusal)
}

let paths = ConfigPaths(environment: environment, home: NSHomeDirectory())
let config: WireConfig
do {
    config = try ConfigStore.load(from: paths.configFile)
} catch {
    fail("\(error)")
}

// Who to connect to: a bookmark, an address, or a question.
var targetText = options.target
if targetText == nil {
    guard interactive, let answer = Terminal.ask("Server: ", secret: false), !CommandParser.trim(answer).isEmpty else {
        fail("no server given.\nTry: wire --help")
    }
    targetText = CommandParser.trim(answer)
}

var target: Target
var bookmark: Bookmark?
if let found = config.bookmark(named: targetText ?? "") {
    bookmark = found
    target = Target(host: found.host, port: found.port, login: found.login, password: found.password)
} else {
    do {
        target = try Target.parse(targetText ?? "")
    } catch {
        fail("\(targetText ?? ""): \(error)")
    }
}

if target.login == nil {
    if interactive, let answer = Terminal.ask("Login [guest]: ", secret: false) {
        let trimmed = CommandParser.trim(answer)
        target.login = trimmed.isEmpty ? "guest" : trimmed
    } else {
        target.login = "guest"
    }
}
if target.password == nil {
    if let fromEnvironment = environment["WIRE_PASSWORD"] {
        target.password = fromEnvironment
    } else if interactive {
        target.password = Terminal.ask("Password for \(target.login ?? "guest") (Enter for none): ", secret: true) ?? ""
    } else {
        target.password = ""
    }
}

let systemUser = environment["USER"] ?? environment["LOGNAME"] ?? NSUserName()
let nick = options.nick ?? bookmark?.nick ?? config.nick ?? (systemUser.isEmpty ? (target.login ?? "guest") : systemUser)
var icon: Data?
if let path = options.icon {
    switch IconFile.read(path) {
    case .success(let data): icon = data
    case .failure(let problem): fail(problem.description)
    }
}
let account = Account(host: target.host, port: target.port, login: target.login ?? "guest", password: target.password ?? "",
                      nick: nick, status: options.status ?? config.status ?? "", icon: icon)

let trust = KnownServerIdentities(fileURL: paths.knownServersFile)
if trust.isUnreadable {
    fail("cannot read \(trust.fileURL.path): it is not a JSON object of strings. Server identities cannot be checked: fix or remove the file.")
}

// The library logs on standard output; only its errors are of interest here.
Logger.setMaxLevel(options.debug ? .INFO : .FATAL)
if !options.debug { Logger.removeDestination(.Stdout) }

let spec = loadSpec(hint: options.spec)
let client = Client(spec: spec, account: account, trust: trust, config: config, paths: paths, options: options)

// Both are kept alive by the run loop below.
var batch: Batch?
var interface: Interface?
if interactive {
    let depth: ColorDepth = options.noColor ? .none : Terminal.colorDepth(environment: environment)
    interface = Interface(client: client, depth: depth, ringsBell: options.bell || config.bell == true)
    interface?.start()
} else {
    batch = Batch(client: client, linger: options.linger)
    batch?.start()
}

// The library keeps its timers on the main run loop.
RunLoop.main.run()
