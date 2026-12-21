# Security Policy

## Supported Versions

Only the latest release of wire receives security fixes.

| Version | Supported |
|---------|-----------|
| 3.0.x   | ✅        |
| < 3.0   | ❌        |

## Reporting a Vulnerability

**Do not open a public GitHub issue for security vulnerabilities.**

Please use [GitHub Private Vulnerability Reporting](https://github.com/nark/wire3/security/advisories/new) to report security issues confidentially. This keeps the disclosure private until a fix is available.

A problem in the protocol, the cryptography or the connection code belongs to the library: report it to [WiredSwift](https://github.com/nark/WiredSwift/security/advisories/new) instead. If you are not sure where it belongs, report it here.

### What to include

- A clear description of the vulnerability
- Steps to reproduce (proof-of-concept code if applicable)
- Affected versions, operating system and terminal program
- Estimated impact (data exposure, denial of service, terminal manipulation, etc.)

### What to expect

| Step | Timeline |
|------|----------|
| Acknowledgement | Within 72 hours |
| Triage & severity assessment | Within 7 days |
| Patch + coordinated disclosure | Within 90 days |

You will be credited in the release notes and GitHub Security Advisory unless you request otherwise.

## Attack Surface

wire is a client: it connects to servers its user chooses and shows what they and their users send. The protocol and the cryptography are implemented by [WiredSwift](https://github.com/nark/WiredSwift). Key areas of concern in wire itself:

- **Text shown on the terminal** (`Sources/WireCore/TextWidth.swift`, `Grid.swift`) — nicknames, messages, topics, board posts and file names come from other people; control characters, escape sequences and bidirectional overrides are removed before anything is drawn
- **Server identity** (`Sources/WireCore/TrustStore.swift`) — trust on first use: the identity of a server is recorded in `known_servers.json` at the first connection and a connection is refused when it changes
- **Files written by transfers** (`Sources/wire/Transfers.swift`) — a download is written under the downloads folder, to a name taken from the last component of the remote path, and never replaces an existing file
- **Configuration files** (`Sources/WireCore/Config.swift`) — written with mode 0600 in a 0700 folder; a password is only stored when the user writes it there by hand
- **Passwords** — read without echo, never written to the configuration by wire, never printed; a password given on the command line is visible to the other users of the machine (process list, shell history)

## Out of Scope

The following are not considered security vulnerabilities for this project:

- Attacks requiring access to the user's account or machine
- A server operator reading what is sent to their own server
- The first connection to a server being intercepted (trust on first use cannot detect it; compare the fingerprint with the operator)
- Issues in third-party dependencies (report those upstream)
- Theoretical attacks without a working proof of concept
