# Changelog

All notable changes to wire are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).
## [3.0-beta.31+58] - 2026-12-29

### Documentation
- Notes of 3.0 beta 31 ([`475a3ce`](https://github.com/nark/wire3/commit/475a3ce83afd9a86cda4dce5b965d909dd744af2))


### Features
- Chat about a thread, a post, a file or a folder ([`cbf100a`](https://github.com/nark/wire3/commit/cbf100a225a096a3855255c867e19c0c4bf380a2))

## [3.0-beta.29+56] - 2026-12-27

### Bug Fixes
- What an incomplete search says comes before its results, and Ctrl-G is silent when there is no mention ([`6127a7d`](https://github.com/nark/wire3/commit/6127a7d77ee04a611a0c25e57d227e119d846d16))

- The boards and the files are listed when their view is first shown ([`c16dc18`](https://github.com/nark/wire3/commit/c16dc183f628f32bbcdceec87f6664f9adc099bf))

- The name of a file on the server cannot drive the terminal in batch mode ([`1854657`](https://github.com/nark/wire3/commit/18546576f7fc9b11f0222597aa488d39a22e092e))

- Wire waits in the queue of a server as long as it takes, and shows the speed of the last seconds ([`a1c49fb`](https://github.com/nark/wire3/commit/a1c49fbc13f8c7ad0dd4ae6fe392dce8aedc8e49))


### Documentation
- Mentions, completion, search and cancelling in the README and the notes of beta 29 ([`ccd3b8f`](https://github.com/nark/wire3/commit/ccd3b8f3dd282531bd5d552002309b8306ef2c51))

- The limits of transfers in the notes of beta 29 ([`c8abd8b`](https://github.com/nark/wire3/commit/c8abd8b1b05805e237c596ddb99cc78c8ea7bbaf))

- The standard BSD 2-Clause text, and the original notice kept in NOTICE ([`73477f0`](https://github.com/nark/wire3/commit/73477f09b39faa6b44beef9f2da4d333a12a77c2))


### Features
- /cancel stops a transfer that runs or waits, and what is done is kept ([`54b0de6`](https://github.com/nark/wire3/commit/54b0de6a97cd5403a1f755f9bbbea8a4c371931e))

- /search looks for files everywhere or under a folder ([`ec72b48`](https://github.com/nark/wire3/commit/ec72b486a2ed6283fcc87e7cd670840bb2a6e453))

- Messages that name the user stand out, and nicknames are completed as in the other clients ([`6597d75`](https://github.com/nark/wire3/commit/6597d750e58d3d59113d46a21414b5ca670142b6))


### Refactoring
- The search being answered has a type of its own ([`0b8f2db`](https://github.com/nark/wire3/commit/0b8f2dba873756500625985b4addbb9bf15aa217))

## [3.0-beta.28+55] - 2026-12-25

### Bug Fixes
- Ctrl-C at the password never goes on with a login ([`3b9ffdb`](https://github.com/nark/wire3/commit/3b9ffdbd7715770e28fa01a69943578cf5402a99))

- Accents written apart are shown, and Ctrl-C at a question gives the code page back ([`afdfb74`](https://github.com/nark/wire3/commit/afdfb74a3e56f04776400de46cb0e1202dae3ffa))


### CI
- Interruptions and crashes of the trial are those of a real console ([`74dca41`](https://github.com/nark/wire3/commit/74dca41a9b8ff85574d899ff894959b4b94c5477))

- Says when the server of the trial ends too early, and keeps no compiled script ([`015d682`](https://github.com/nark/wire3/commit/015d682e139d5f87f5ec0d92edf3e8d940d9197c))

- The trial of the interface knows the limits of each console ([`d9b7883`](https://github.com/nark/wire3/commit/d9b788350b173cbe31e84ead37df04e08ddf9e96))

- The interface is driven and read back, in both kinds of console ([`54c4188`](https://github.com/nark/wire3/commit/54c418899664f5eed0990aad1297dee4a71e1b2f))

- The package finds the runtime of Swift ([`1bb2f6f`](https://github.com/nark/wire3/commit/1bb2f6faaed1a0af177c2f422f769d27c1001259))

- A wire to try on a machine without Swift ([`a8c3a2f`](https://github.com/nark/wire3/commit/a8c3a2f7abc57c6d4821fef4513919150fedf789))

- A server that ends while it starts is started again, and it is said ([`380b89b`](https://github.com/nark/wire3/commit/380b89ba8c01d9c695a742719194bef2dc7c124f))

- Says how the server of the trial ended ([`75f99cf`](https://github.com/nark/wire3/commit/75f99cf7bb94f3df644db7521c2a92eb54c7fb22))

- The trial keeps one session with Linux, and tries the server first ([`2a133ba`](https://github.com/nark/wire3/commit/2a133ba6f48bd79625cae5e6cb46780a21c87a82))

- The trial waits for the server to finish an upload, and repeats the large download ([`dde409d`](https://github.com/nark/wire3/commit/dde409dd031efe7c3ef4b12111d082137615f0a6))

- The server of the trial writes nowhere but in its log ([`56989a0`](https://github.com/nark/wire3/commit/56989a0258a80397552e51f4af80428022a9990e))

- Looks at the server on WSL 1, the only one of the arm64 runner ([`c643145`](https://github.com/nark/wire3/commit/c64314513e6620b848ec20d9581c38f9e5938b25))

- The server runs on a real Linux kernel ([`40dc28d`](https://github.com/nark/wire3/commit/40dc28d4e93e85da09df609fc13dacca9fa517de))

- Says where the installation of the server stops ([`ec4cf15`](https://github.com/nark/wire3/commit/ec4cf15c69cf412abf83c0db77725da1eb5f5c91))

- Linux is prepared first, and what runs there is bounded ([`3d24628`](https://github.com/nark/wire3/commit/3d246282451ec6015af49626ac7199bbc0ed8779))

- Build, tests and a whole session with a published server ([`8df557d`](https://github.com/nark/wire3/commit/8df557d520346a4f4200440d5826bc99212baa7e))


### Documentation
- The licence covers the present years ([`9ff48f0`](https://github.com/nark/wire3/commit/9ff48f0a0eba23064a5eda8308f6b9cbe831157c))


### Features
- The full-screen interface ([`67bc5f6`](https://github.com/nark/wire3/commit/67bc5f6d14ab43f2a940a6cd3f5b4b1dd374a7eb))

- Batch mode builds for Windows ([`8278975`](https://github.com/nark/wire3/commit/82789752d57c93063a7e34b404ddf7d9d9ad72dd))

## [3.0-beta.27+54] - 2026-12-24

### Bug Fixes
- People are listed in the order they arrived ([`3429551`](https://github.com/nark/wire3/commit/3429551aa291f3f8d590762714a2a6985a051873))


### Documentation
- What to know before installing 3.0 beta 27 ([`6879736`](https://github.com/nark/wire3/commit/6879736d42b49af4e788b0731f6a89b88c47ff83))

## [3.0-beta.26+53] - 2026-12-24

### Bug Fixes
- An upload is done once the server has the file, not when everything is sent ([`d3c611d`](https://github.com/nark/wire3/commit/d3c611d8baf01d21c464d59d3bc931c283dfd05e))


### Documentation
- What to know before installing 3.0 beta 26 ([`adc25fa`](https://github.com/nark/wire3/commit/adc25fa32eea5833eb64701dcce9de2caf9f74a9))


### Features
- --icon shows a picture beside the nickname ([`9e0c0d8`](https://github.com/nark/wire3/commit/9e0c0d8b296c161313553d0dcf6129a95cd1bab6))

- /postfile starts a thread with the content of a text file ([`7e68926`](https://github.com/nark/wire3/commit/7e6892614911bdf6f7857b8ff74abc9b6a8c78d5))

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


