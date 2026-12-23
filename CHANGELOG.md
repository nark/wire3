# Changelog

All notable changes to wire are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).
## [3.0-beta.25+51] - 2026-12-23

### Bug Fixes
- The packages install on systems with a newer libxml2 ([`228f4ab`](https://github.com/nark/wire3/commit/228f4abb8d39d2c7d3435720f67c1ef0890f9aa6))

- The identities of servers are kept by WiredSwift, and one that cannot be saved is said ([`37c9d78`](https://github.com/nark/wire3/commit/37c9d7857f45e4869c18f53660651958bb4c37fc))

- The package workflow parses again ([`e5a8759`](https://github.com/nark/wire3/commit/e5a87599fd31419faae83cd1452ced28aae1463f))

- Linux packages built as any user, with the dependencies ldd shows ([`b0386e0`](https://github.com/nark/wire3/commit/b0386e0addf69d26a7b9d4b5ba2c497d13cf3dad))

- Refused logins stop instead of retrying, no phantom user during a transfer ([`93f519b`](https://github.com/nark/wire3/commit/93f519b0da0724234686f525371e409967be65df))


### CI
- The package workflow can leave out the macOS archive ([`8d8197c`](https://github.com/nark/wire3/commit/8d8197cc321680ef3fe15574021f7345339a0b9b))

- Build and test on macOS and Linux, packages for Linux and macOS ([`b42360a`](https://github.com/nark/wire3/commit/b42360ab103d7286958a95eb765e222de15678f1))


### Documentation
- What to know before installing 3.0 beta 25 ([`4bde42f`](https://github.com/nark/wire3/commit/4bde42f78832d4effe7f65184be035dea16e0566))

- README, contributing guide, security policy, code of conduct and templates ([`983a701`](https://github.com/nark/wire3/commit/983a7015e42a05c6f75657828f9a81709863ab0b))


### Features
- Tab completes commands, nick arguments and file names ([`588ebfa`](https://github.com/nark/wire3/commit/588ebfa7a7b2dff5d28b78ee4f2d63e539cd3126))

- Wire, a terminal client for Wired 3 servers ([`a4a8063`](https://github.com/nark/wire3/commit/a4a8063d8fbac9d0e81028de51c2642d62c2669a))


