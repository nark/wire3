# Contributing to wire

Thank you for your interest in contributing to wire, the terminal client of the Wired 3 suite.
This document covers setup, conventions, and the PR workflow.

---

## Table of Contents

- [Prerequisites](#prerequisites)
- [Getting started](#getting-started)
- [Code style](#code-style)
- [Commit conventions](#commit-conventions)
- [Pull request workflow](#pull-request-workflow)
- [Architecture overview](#architecture-overview)
- [Testing against a server](#testing-against-a-server)
- [Releases](#releases)

---

## Prerequisites

| Tool | Version | Install |
|------|---------|---------|
| Swift | 5.9+ | [swift.org](https://swift.org/download/) |
| SwiftLint | 0.63+ | `brew install swiftlint` |
| Git | any | system |

SwiftLint is also installed automatically in CI (GitHub Actions).

---

## Getting started

```bash
git clone https://github.com/nark/wire3.git
cd wire3

# Install the pre-commit hook (runs SwiftLint before each commit)
bash Scripts/install-hooks.sh

# Build the client
swift build --product wire

# Run the test suite
swift test
```

---

## Code style

This project uses **SwiftLint** to enforce a consistent code style.
Configuration is in `.swiftlint.yml` at the project root; the rules and
thresholds are those of WiredSwift.

### Quick reference

| Convention | Rule |
|-----------|------|
| Indentation | 4 spaces (no tabs) |
| Line length | 160 chars soft / 200 hard |
| Identifiers | `camelCase` |
| Comments and identifiers | English |
| `force_try` | Avoid — produces a warning; justify with a comment if unavoidable |

### Running the linter

```bash
# Check for violations
swiftlint lint

# Auto-fix stylistic violations
swiftlint --fix
```

CI fails if any **error**-level violation is introduced.
Warnings are reported as annotations on pull requests but do not block merges.

### Portability

wire runs on Linux, the BSDs and macOS, and the three are on the same footing.

- No AppKit, no Keychain, no `UserDefaults`: the configuration is plain files.
- C library imports go through `#if canImport(Glibc)` / `Musl` / `Darwin`.
- The interface is drawn with plain ANSI sequences and `termios`; no curses
  library and no third-party interface library.
- Anything that differs between platforms is written down in the
  *Platform notes* of the README.

---

## Commit conventions

This project follows [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>(<scope>): <short summary>
```

Common types: `feat`, `fix`, `test`, `refactor`, `chore`, `docs`, `perf`.
Scope examples: `core`, `tui`, `batch`, `client`, `transfers`, `trust`, `lint`, `ci`.

**Examples:**
```
feat(tui): show the transfer speed in the status line
fix(trust): refuse a server whose post-quantum key changed
test(core): cover the width of combined emoji
chore(lint): raise the type body threshold
```

The changelog is generated from these messages with
[git-cliff](https://git-cliff.org) (`cliff.toml`): `git cliff -o CHANGELOG.md`.

---

## Pull request workflow

1. Fork the repository and create a branch from `main`:
   ```bash
   git checkout -b feat/my-feature main
   ```
2. Make your changes and ensure the pre-commit hook passes.
3. Run the full test suite: `swift test`
4. Open a PR against `main`.  CI runs lint → build → tests, on macOS and Linux.
5. Address review comments; the PR is merged once CI is green.

> **Branch protection**: never commit directly to `main`.

A dependency added or removed goes in `Scripts/licences/components.json`; then run `python3 Scripts/third-party-licences.py update` after `swift package resolve`. CI fails when a dependency is missing from `THIRD_PARTY_LICENSES.txt`.

---

## Architecture overview

| Target | Role |
|--------|------|
| `WireCore` | Everything that can be tested without a terminal or a server: text width and wrapping, key decoding, line editing, command parsing, the client state machine, the screen layout, configuration and server identities. Depends on Foundation only. |
| `wire` | The program: terminal handling, the connection to the server through WiredSwift, transfers, the full-screen interface and the batch mode. |
| `WireCoreTests` | Unit tests of `WireCore`. |

```
Sources/WireCore/
├── Engine*.swift      Client state: takes what the user types and what the server says,
│                      updates the views, emits requests for the server
├── Command.swift      The / commands and their help
├── Layout.swift       What goes where on a screen of a given size
├── Grid.swift         Cells, styles, colour depth
├── TextWidth.swift    Display width of text, removal of control characters
├── Keys.swift         Bytes from the terminal to keys
├── LineEditor.swift   The input line and its history
├── Config.swift       Bookmarks, file locations
└── TrustStore.swift   Server identities (trust on first use)

Sources/wire/
├── Session.swift      Connection, login, reconnection; protocol messages to and from the engine
├── Transfers.swift    Downloads and uploads on their own connection
├── Interface.swift    Full-screen interface
├── Batch.swift        Batch mode
└── Terminal.swift     Raw mode, alternate screen, signals
```

`Engine` never touches a socket or a terminal: `Session` turns protocol
messages into `ServerEvent` values and performs the `Request` values the
engine emits. New behaviour goes in `WireCore` with a test whenever it can.

The protocol itself is defined by `wired.xml` in
[WiredSwift](https://github.com/nark/WiredSwift); protocol changes are
proposed there.

---

## Testing against a server

Unit tests need no server. To try the program, run your own `wired3` from
WiredSwift on a spare port and drive wire in batch mode, with a throw-away
configuration folder so that your own bookmarks and known servers are left
alone:

```bash
export XDG_CONFIG_HOME="$(mktemp -d)"
printf '/who\n/boards\n/files\n' | swift run wire --batch guest@127.0.0.1:4871
```

Do not run tests against a server you do not operate.

---

## Releases

The version and the build number are in `Sources/WireCore/Version.swift`;
they follow the suite (`3.0-beta.N`, tag `v3.0-beta.N+BUILD`).

- `Scripts/package-linux.sh` makes the Linux archive and the Debian and RPM
  packages for the architecture it runs on.
- `Scripts/package-macos.sh` makes the macOS archive (arm64 and x86_64).
- The *Build Packages* workflow runs both, for amd64 and arm64.
