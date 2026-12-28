# wire

An interactive terminal client for the **Wired 3** protocol, written in portable Swift for Linux, the BSDs, macOS and Windows. It gives the chats, private messages, boards and files of a Wired server in a full-screen text interface, and has a batch mode for scripts.

- Public chats, private messages, boards, file browsing and search, downloads and uploads with resume
- Messages that name you stand out, and nicknames are completed after `@`
- Chat about a thread, a post, a file or a folder: `/chat` says its title and its link, and every client shows it as a short block that opens it
- Full-screen interface drawn with plain ANSI sequences: no curses, no third-party interface library
- Works in a plain 80x24 terminal, over SSH, in tmux or screen; follows window resizes
- Server identity checked at every connection (trust on first use), post-quantum key exchange when the server offers it
- Automatic reconnection with increasing delays
- Batch mode: commands on standard input, events as plain lines on standard output
- Configuration in plain files under `~/.config/wire/`; no keychain, no desktop dependency

wire is part of the Wired 3 suite, with [WiredSwift](https://github.com/nark/WiredSwift) (library and server) and [WiredBot](https://github.com/nark/WiredBot) (chatbot). Source and issues: <https://github.com/nark/wire3>.

---

## Table of Contents

1. [Requirements](#requirements)
2. [Building](#building)
3. [Installing](#installing)
4. [CLI Usage](#cli-usage)
5. [The Interface](#the-interface)
   - [Keys](#keys)
   - [Mentions](#mentions)
   - [Commands](#commands)
   - [Boards](#boards)
   - [Files and Transfers](#files-and-transfers)
   - [Chat About Something](#chat-about-something)
6. [Configuration Files](#configuration-files)
   - [Bookmarks](#bookmarks)
   - [Known Servers](#known-servers)
7. [Batch Mode](#batch-mode)
8. [Colours and Terminals](#colours-and-terminals)
9. [Platform Notes](#platform-notes)
10. [Troubleshooting](#troubleshooting)
11. [License](#license)

---

## Requirements

**Linux**
- Swift 5.9+
- `zlib1g-dev`, `liblz4-dev`, `libssl-dev`, `libsqlite3-dev` (needed to build WiredSwift)

**macOS**
- Xcode 15+ or Swift 5.9+ command line tools
- macOS 13+
- Terminal.app, iTerm2 or any other terminal program

**BSD**
- A Swift 5.9+ toolchain for your system, and the same libraries as on Linux
- See [Platform Notes](#platform-notes): the BSD build has not been verified yet

Any terminal that understands ANSI sequences; 80x24 or more is comfortable.

---

## Building

```bash
# Clone the repository
git clone https://github.com/nark/wire3.git
cd wire3

# Build the client
swift build --product wire -c release

# Binary is located at
.build/release/wire

# Run the tests
swift test
```

On Linux, build with the flag the rest of the suite uses:

```bash
swift build --product wire -c release -Xswiftc -DGRDBCUSTOMSQLITE
```

The program can be run from the build folder as it is.

---

## Installing

**From source** — the binary and the protocol description it reads at start:

```bash
sudo bash Scripts/install.sh                # /usr/local/bin/wire, /usr/local/share/wire/wired.xml
bash Scripts/install.sh "$HOME/.local"      # for yourself only
```

or by hand:

```bash
sudo cp .build/release/wire /usr/local/bin/wire
sudo mkdir -p /usr/local/share/wire
sudo cp .build/checkouts/WiredSwift/Sources/WiredSwift/Resources/wired.xml /usr/local/share/wire/
```

wire looks for `wired.xml` beside the program, in `../share/wire/` relative to the program, in `/usr/share/wire/`, `/usr/local/share/wire/` and `/opt/homebrew/share/wire/`. `--spec <file>` names another one.

**From the release files**

| File | For |
|------|-----|
| `wire_<version>_amd64.deb`, `wire_<version>_arm64.deb` | Debian, Ubuntu: `sudo apt install ./wire_<version>_amd64.deb` |
| `wire-<version>-1.x86_64.rpm`, `wire-<version>-1.aarch64.rpm` | Fedora, RHEL and relatives: `sudo dnf install ./wire-<version>-1.x86_64.rpm` |
| `wire-<version>-linux-amd64.tar.gz`, `wire-<version>-linux-arm64.tar.gz` | Any Linux with glibc 2.35 or later: unpack anywhere, run `bin/wire` |
| `wire-<version>-macos.tar.gz` | macOS 13+, Apple silicon and Intel: unpack anywhere, run `bin/wire` |

The Linux files carry the Swift runtime libraries they need, so Swift does not have to be installed. They are built on Ubuntu 22.04 and need glibc 2.35 or later (Ubuntu 22.04, Debian 12, Fedora 36 and newer), with `liblz4`, `libxml2`, `zlib` and `libstdc++` from the system; the packages declare them. The macOS binary is not notarized: a copy downloaded with a browser is held back by Gatekeeper until the quarantine mark is removed (`xattr -d com.apple.quarantine wire-*-macos.tar.gz` before unpacking), or build from source.

---

## CLI Usage

```
Usage: wire [options] [wired://]user[:password]@host[:port]
       wire [options] host
       wire [options] bookmark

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
```

**Examples:**
```bash
# Ask for the login and the password
wire chat.example.org

# Login in the address, password asked without echo
wire alice@chat.example.org

# Another port, a nickname and a status
wire --nick Alice --status "back at 5" alice@chat.example.org:4872

# A saved bookmark
wire home
```

The default port is 4871. An IPv6 address is written between brackets: `wire alice@[2001:db8::1]:4871`.

A password can be written in the address (`wire alice:secret@host`), but it then shows in the process list and in the shell history: prefer the prompt. wire never stores a password by itself.

**Exit status:** 0 after `/quit` or the end of a batch; 1 for a wrong argument or an unreadable file; 2 when the connection was refused (wrong login or password, changed server identity) or a batch never got connected; 130 and 143 when a batch is stopped by an interrupt or a termination signal.

---

## The Interface

```
== The Workshop | #Public Chat | Welcome to the workshop ===========================
21:04 -- You are in Public Chat with 3 others.                  | Ada
21:04 -- Topic: Welcome to the workshop (set by Ada)            | Bip
21:04 <Ada> hello                                               | Grace
21:05 * Grace waves                                             | you
21:05 @ <Grace> you, the new build is in /Uploads               |
                                                                |
-- 1:server [2:#Public Chat] 3:@Bip(1) 4:boards 5:files  1 private unread | you --
> hello everyone
```

- **Title line** — server name, the view shown, and the topic of a chat.
- **Conversation** — what was said, wrapped to the width; older lines scroll back.
- **User list** — on the right in a chat view; hidden when the terminal is narrower than 60 columns.
- **Status line** — the views with their unread counts (the one shown is between brackets), how many messages that name you are still to be seen, the transfer in progress, and your nickname or the state of the connection (`connecting...`, `DISCONNECTED, retry 3 in 8 s`).
- **Input line** — what you type. A line starting with `/` is a command; anything else is said in the view shown.

There is one view for the server messages, one per chat joined, one per person you exchange private messages with, one for the boards and one for the files. The boards and the files are listed when you first go to their view.

### Keys

| Key | Action |
|-----|--------|
| `Enter` | Send the line |
| `Left`, `Right`, `Home`, `End` | Move in the line (also `Ctrl-B`, `Ctrl-F`, `Ctrl-A`, `Ctrl-E`) |
| `Alt-Left`, `Alt-Right`, `Ctrl-Left`, `Ctrl-Right` | Move by word (also `Alt-B`, `Alt-F`) |
| `Backspace`, `Delete` | Erase before, under the cursor (`Ctrl-D` also erases under the cursor) |
| `Ctrl-U`, `Ctrl-K` | Erase to the start, to the end of the line |
| `Ctrl-W`, `Alt-Backspace` | Erase the word before the cursor |
| `Up`, `Down` | Previous and next line of the history |
| `Tab` | Complete a command, a nickname or a file name; again, the next nickname |
| `Ctrl-G` | Go to the next message that names you |
| `Ctrl-O` | Open the last thing shared in the view shown (see [Chat About Something](#chat-about-something)) |
| `PgUp`, `PgDn` | Scroll the conversation |
| `Ctrl-N`, `Ctrl-P` | Next and previous view |
| `Alt-1` … `Alt-9` | Go to a view by its number |
| `Ctrl-L` | Redraw the screen |
| `Ctrl-C` | Quit |

Pasted text is entered as one line; its line breaks become spaces.

`Tab` completes what is before the cursor. At the start of a line, `/jo` becomes `/join ` and `/book` becomes `/bookmark` (what `/bookmark` and `/bookmarks` share); a short form is replaced by the full name (`/ls` becomes `/files `). After `/msg`, `/query` and `/whois` it completes a nickname, between quotes when the nickname has spaces. After `/files`, `/cd`, `/info` and `/get` it completes a name of the folder shown in the files view, without asking the server. After `/cancel` it completes the name of a transfer.

Anywhere else it completes a nickname, after `@` and a few letters, or without it: `hello @an` becomes `hello @Ana `, and `an` at the start of a line becomes `Ana: `. The nicknames are those of the room shown, in the order people came; on the boards, those who write in the thread come first. When several fit, `Tab` writes what they share, then each of them in turn, and the status line lists them.

### Mentions

A message that holds your nickname, with or without `@`, has an `@` in front of it and is in bold. The rule is that of the other Wired clients: whole words only, whatever the case and the accents, never in a web or mail address.

- Until the message has been on your screen, its view carries `@` and a count in the status line: `2:#Public Chat(5,@1)` is five unread messages, one of which names you.
- `Ctrl-G`, or `/mention`, goes to the next one, the oldest first.
- On the boards, new threads and replies that name you count too. The board and the thread are marked with `@` in their lists, and `Ctrl-G` opens the thread at the post. What a reply quotes with `>` does not count.
- `--bell`, or `"bell": true` in `config.json`, rings the bell of the terminal when a message names you, once in two seconds at most. It is off otherwise.

### Commands

| Command | Effect |
|---------|--------|
| `/help [command]` | List the commands, or explain one |
| `/quit` | Leave |
| `/rooms` | List the public chats of the server |
| `/join <room name or number>` | Join a chat |
| `/leave [room]` | Leave the chat shown, or the one named |
| `/msg <nick> <text>` | Send a private message |
| `/query <nick>` | Open the conversation with someone |
| `/me <text>` | Say something as an action |
| `/nick <name>` | Change nickname |
| `/status [text]` | Change, or clear, the status |
| `/topic [text]` | Show, or set, the topic of the chat |
| `/who` | List the people in the chat |
| `/whois <nick>` | Information about someone |
| `/broadcast <text>` | Message to everyone connected (needs the privilege) |
| `/boards` | List the boards |
| `/threads [board or number]` | List the threads of a board |
| `/read <number>` | Read a thread |
| `/reply <text>` | Reply in the thread shown |
| `/post <board or number> \| <subject> \| <text>` | Start a thread |
| `/postfile <board or number> \| <subject> \| <local path>` | Start a thread with the content of a text file, for a text of several lines |
| `/files [path or number]` | List a folder |
| `/cd <path, number or ..>` | Change folder |
| `/search [folder] <words>` | Search files by name, on the whole server or under a folder |
| `/info [path or number]` | Information about a file; without argument, about the server |
| `/get <path or number> [local path]` | Download a file |
| `/put <local path> [remote folder]` | Upload a file |
| `/transfers` | The transfers of the session |
| `/cancel [number, file name or all]` | Stop a transfer, running or waiting |
| `/chat [what] [\| #room or @nick] [\| comment]` | Chat about a thread, a post, a file or a folder |
| `/link [what]` | Print the link of a thread, a post, a file or a folder |
| `/open [number or link] [get]` | Open what was shared in a chat: the thread, the file in its folder; `get` downloads a file |
| `/mention` | Go to the next message that names you |
| `/win <number or name>`, `/next`, `/prev` | Change view |
| `/close` | Close the view shown |
| `/clear` | Empty the view shown |
| `/bookmark <name>` | Save this server as a bookmark |
| `/bookmarks` | List the bookmarks |
| `/reconnect` | Reconnect now |

Most commands have short forms (`/j`, `/m`, `/b`, `/ls`, `/q`…): `/help` shows them.

### Boards

`/boards` lists the boards with a number each. In the boards view a number alone opens what it designates: a board in the list of boards, a thread in the list of threads. `/reply` answers in the thread being read, and

```
/post Announcements | Maintenance on Sunday | The server restarts at 10:00.
```

starts a thread.

The posts of a thread have numbers, the thread itself being 1: `/chat 3` talks about the third post, `/chat` about the thread.

### Files and Transfers

`/files` lists the root folder; a number alone opens a folder or shows the information of a file. `/get 3` downloads the third entry, `/put notes.txt` uploads into the folder shown.

- A download is written in the folder given by `--downloads` (the current folder by default), first as `<name>.wirepart`, renamed when complete. Running `/get` again resumes from the partial file.
- A download never replaces an existing file: give another local path as second argument.
- An upload that was interrupted resumes where the server says it stopped.
- The progress and the speed are shown in the status line.
- `/cancel` stops a transfer, whether it runs or waits in the queue of the server, which gives the place to the next one. What was received or sent is kept: the same `/get` or `/put` resumes it. With several transfers, `/cancel` alone lists them with their numbers; give a number, a file name, or `all`.
- One file at a time; folders are not transferred in this version.

`/search annual report` looks for files and folders on the whole server. A folder before the words limits the search to what is under it, at any depth: `/search . report` in the folder shown, `/search ./Old report` or `/search /Docs report` in another one; quote a folder that has spaces. The results have numbers, to open or to `/get`, and `/files` goes back to the folder that was shown.

A server gives 1000 results at most, and wire says so when it is reached. A server older than 3.0 beta 29 searches everywhere: wire leaves out what is not in the folder, and warns you when some of it may be missing.

### Chat About Something

`/chat` talks about a thread, a post, a file or a folder in a chat or a private message. Nothing is copied: the message carries its title and a link, and each reader sees it according to their own rights. It is the « Chat » of the other Wired clients (« Discuter » in French, « Chatten » in German).

What to talk about:

- In the boards view: nothing for the thread being read, or the number of a post (`/chat 2`); in a list of threads, the number of one.
- In the files view: the number of a file or a folder of the list, or nothing for the folder shown.
- Anywhere: a path of the server (`/chat /Docs/report.pdf`), a link (`wired3:///...`), or, in a chat or a conversation, the number of something already shared there.

Where it goes: the chat or the conversation shown; from the boards or the files, the one shown last (the public chat at first). `#room` names another chat you are in, `@nick` sends it as a private message. A comment goes after another `|`; a comment that begins with `#` or `@` takes an empty place: `/chat 2 || @Ana look`. The view it went to is then shown.

```
/chat                                  the thread being read, in the chat shown last
/chat 3 | @Ana | the plan for Sunday   post 3, as a private message to Ana
/chat 2 | #Back Room                   entry 2 of the files view, in the room "Back Room"
```

What is said is the comment, if there is one, then a line `<title> — <link>`. In the chat view such a line is shown as a block of two rows: its number, its kind and its title, then what the server says of it — the board, who wrote it, when and the number of replies for a thread or a post; the size or the number of items and the folder for a file or a folder; « This post no longer exists », « This file no longer exists », or « Content not available » when you may not read the board or see the file.

```
21:05 <Ana> [1] thread: Plans for 2027
                Welcome · Thread by Ana · 2026-12-28 19:44 · 3 replies · /open 1
21:06 <Bip> [2] file: report.pdf
                1.5 MB · /Docs · /open 2, /open 2 get
```

`/open 1` opens it: the thread in the boards view, at the post shared; a file in the files view, its folder listed and its number given; a folder, listed. `/open 2 get` downloads a file. `Ctrl-O` opens the last thing shared in the view shown. The same link keeps the same number for the whole session.

`/link` prints the link of what it is given, with the server in it (and the port when it is not 4871), to be pasted outside Wired: `wired3://chat.example.org/Docs/report.pdf`. A link to another server than the one it was said on stays text, as a link inside a sentence does.

---

## Configuration Files

wire keeps two files in its configuration folder, both readable by their owner only (mode 0600, folder 0700):

| File | Content |
|------|---------|
| `config.json` | The bookmarks, and a few choices made by hand: `nick`, `status`, `downloads`, `bell` |
| `known_servers.json` | The identity of each server already visited |

The folder is `$XDG_CONFIG_HOME/wire` when `XDG_CONFIG_HOME` is set to an absolute path, and `~/.config/wire` otherwise — on Linux, on the BSDs, **on macOS and on Windows** (`%USERPROFILE%\.config\wire`): wire does not use `~/Library`, the keychain or the user defaults, so that the same files can be copied from one machine to another.

### Bookmarks

`/bookmark home` saves the server you are connected to; `wire home` connects to it again. The file can also be edited by hand:

```json
{
  "bookmarks" : [
    {
      "name" : "home",
      "host" : "chat.example.org",
      "port" : 4871,
      "login" : "alice",
      "nick" : "Alice"
    }
  ]
}
```

wire never writes a password in this file. You may add a `"password"` field yourself, knowing that it is stored in clear; wire keeps it when the bookmark is saved again for the same server and login.

### Known Servers

At the first connection to a server, wire records the fingerprint of its identity key and says so. At every later connection the fingerprint is compared: if it differs, the connection is **refused**, with both fingerprints and an explanation. Either the operator reinstalled the server or changed its key — ask them — or something stands between you and the server.

To accept a new identity after checking with the operator, remove the lines of that server from `known_servers.json` (`"host:port"`, and `"host:port#pq"` for the post-quantum key) and connect again.

An older server that does not prove its identity is accepted with a notice; nothing can be recorded for it.

---

## Batch Mode

`wire --batch` shows no screen. It reads one command per line on standard input, exactly as typed in the interface, and prints what happens on standard output, one event per line. Diagnostics go to standard error.

```bash
printf '/who\n/boards\n' | wire --batch guest@chat.example.org
```

```
[server] -- Connecting to guest@chat.example.org:4871...
[server] -- Connected to The Workshop as guest.
[#Public Chat] -- You are in Public Chat with 2 others.
[#Public Chat] -- 3 in Public Chat:
[#Public Chat] --   Ada
[#Public Chat] --   Bip
[#Public Chat] --   guest
[boards] == Boards
[boards]    1  Announcements
```

Every line starts with the view it belongs to, between brackets: `[server]`, `[#Room]`, `[@nick]`, `[boards]`, `[files]`. Then:

| Prefix | Meaning |
|--------|---------|
| `<nick> text` | Something said |
| `* nick text` | An action |
| `@@ <nick> text` | Something names you: said again on one line, after the line itself |
| `-- text` | Information |
| `!! text` | An error |
| `== text` | A heading |
| `=> number kind link` | Something shared: given after the line that shares it |

Things to know:

- Commands start once the login is complete and the first chat is joined. If that does not happen within 60 seconds, wire exits with status 2.
- A message that names you gives its usual line, unchanged, then one that begins with `@@`, with its whole text: `[#Public Chat] @@ <Ada> guest, are you there?`. On the boards: `[boards] @@ <Ada> subject | text`. These lines are there since 3.0 beta 29: a script that has no use for them ignores what begins with `@@`.
- The boards and the files are listed when asked for only: `/win boards` prints nothing by itself.
- A line that shares something (`<Ana> Plans — wired3:///?board=Welcome&thread=…`) is printed as it was said, then followed by a line `=> 1 thread wired3:///?board=…`: its number for `/open`, its kind as the link says it (`thread`, `post`, or `file` for a file or a folder), and the link. Batch mode does not ask the server about it: `/open 1` does what it does in the interface. These lines are there since 3.0 beta 31.
- The headings of the posts of a thread begin with their number since 3.0 beta 31: `== 2  Ana, 2026-12-28 19:44`.
- The password comes from the address, from the bookmark or from the `WIRE_PASSWORD` environment variable; nothing is asked.
- A line without `/` is said in the view shown, as in the interface: use `/win`, `/join` or `/query` to choose it.
- `/sleep <seconds>` pauses the reading of commands; `/wait` waits for the transfers in progress.
- At the end of the input wire waits for the transfers, keeps listening for `--linger` seconds (1 by default), then exits.

```bash
# Download a file from a script
printf '/get /Docs/readme.txt\n' | WIRE_PASSWORD=secret wire --batch --downloads /tmp alice@chat.example.org

# Listen to a chat for an hour
wire --batch --linger 3600 guest@chat.example.org < /dev/null
```

---

## Colours and Terminals

wire chooses its colours from the environment:

| Condition | Result |
|-----------|--------|
| `NO_COLOR` set to anything, `--no-color`, or `TERM` empty or `dumb` | No colour and no text attribute |
| `COLORTERM=truecolor` or `24bit`, or `TERM` containing `truecolor` or `direct` | 24-bit colours |
| `TERM` containing `256color`, or `TERM_PROGRAM` being `Apple_Terminal` or `iTerm.app` | 256 colours |
| Anything else | The 8 basic colours |

Frames are drawn with plain ASCII characters (`=`, `-`, `|`), and nothing relies on colour alone: the interface is fully usable without it. Text is expected in UTF-8; wide characters (CJK, emoji) take two columns.

Text received from the server is cleaned before it is shown: control characters, escape sequences and bidirectional overrides are removed, so that a message cannot move the cursor or repaint the screen.

When wire ends — `/quit`, `Ctrl-C`, a termination signal, or a crash — the terminal is put back as it was: normal screen, cooked mode, cursor shown.

---

## Platform Notes

wire is the same program on every platform; these are the differences.

| | Linux | macOS | BSD |
|---|-------|-------|-----|
| Status | Supported | Supported | Expected to work; not verified yet |
| Configuration folder | `$XDG_CONFIG_HOME/wire` or `~/.config/wire` | The same (not `~/Library`) | The same |
| Passwords | Never stored by wire | Never stored by wire; the keychain is not used | Never stored by wire |
| Build | `-Xswiftc -DGRDBCUSTOMSQLITE`, system libraries listed above | Plain `swift build` | As Linux |
| Release files | `.deb`, `.rpm`, `.tar.gz` for amd64 and arm64 | `.tar.gz`, arm64 and x86_64 in one binary, not notarized | Build from source |
| Protocol description | `/usr/share/wire/wired.xml` in the packages | `share/wire/wired.xml` in the archive | Installed by `Scripts/install.sh` |

**macOS terminals**

- *Terminal.app*: to move by word with `Option-Left` / `Option-Right` and to use `Alt-1`…`Alt-9`, `Alt-B`, `Alt-F`, tick **Use Option as Meta key** in Settings > Profiles > Keyboard. Without it, `Option-Left` and `Option-Right` still work with the default key table; `Ctrl-N` / `Ctrl-P` change view in any case.
- *iTerm2*: set **Left Option key** to **Esc+** in Settings > Profiles > Keys for the same result.
- Terminal.app reports itself through `TERM_PROGRAM` and gets 256 colours; iTerm2 sets `COLORTERM=truecolor` and gets 24-bit colours.

**Windows** — x86-64 and ARM64, from 3.0 beta 29. Windows 11 with Windows Terminal is the place to use it. Extract the zip where you like and run `wire.exe` from a terminal; nothing else is needed, no administrator right is asked for. The program is not signed: the first time, Windows may show "Windows protected your PC". Choose **More info**, then **Run anyway**.

- The interface and the batch mode are the same as elsewhere. The interface needs a console that understands escape sequences: Windows Terminal, or the classic console window from Windows 10 1703 on, not set to its legacy mode. Otherwise, and in the window of Git Bash (mintty), wire says so and stops: use Windows Terminal, or `--batch`.
- Colours are 24-bit; `NO_COLOR` and `--no-color` turn them off.
- `Alt-1` to `Alt-9` need the digits themselves: with `Shift` on a French keyboard. `Ctrl-N` and `Ctrl-P` change view on any keyboard. The digits of the keypad with `Alt` are for Windows, which makes characters of them.
- Copying is done by the console: select with the mouse. While a selection is being made in the classic window, Windows holds the program back.
- A text of several lines is pasted as one message where the console marks what is pasted: Windows Terminal, and the classic window of recent versions of Windows 11. On older ones each line is sent as if it had been typed.
- When the window is closed, or on `Ctrl-Break`, wire disconnects first. If it is killed from the Task Manager, nothing can put the console back: close that window.
- The configuration folder is `%USERPROFILE%\.config\wire`, or `%XDG_CONFIG_HOME%\wire` when that variable holds a full path with its drive. Its files are protected by an access list for your account alone; on a FAT or exFAT volume they are not written.
- Commands are read, and lines written, in UTF-8. In Windows PowerShell 5, set `$OutputEncoding = [Text.UTF8Encoding]::new($false)` before piping commands with accents.
- `/put C:\Users\me\notes.txt` works as it is. Between quotes `\` is an escape character: write `/put "C:/Users/me/my notes.txt"`.
- A file whose name on the server means something else on Windows (`NUL.txt`, `a:b.txt`) is saved under a close name (`_NUL.txt`, `a_b.txt`).
- `Scripts/session-trial.py` tries a whole session against a server in WSL, `Scripts/screen-trial.py` the interface, in a pseudo console and in a classic window.

**tmux and screen** — the interface works inside both. For 24-bit colours in tmux, the outer terminal and tmux must both announce them (`COLORTERM=truecolor` must reach wire); otherwise wire uses 256 colours when `TERM` says so.

---

## Troubleshooting

**"cannot find the protocol description wired.xml"**
The program was copied without its data file. Install it as shown in [Installing](#installing), or give it:
```bash
wire --spec /path/to/wired.xml alice@chat.example.org
```

**"The identity of host:port is not the one recorded at the first connection"**
See [Known Servers](#known-servers). Do not remove the recorded identity before knowing why it changed.

**"host:port closed the connection while the login was being checked"**
Wrong login or wrong password: the server closes the connection without saying which, so wire stops instead of trying again. Check both; a server may also ban an address after repeated failures.

**Connection refused or timing out**
- Check the address and the port (4871 by default)
- The account must exist on the server and be allowed to connect
- The port must be reachable (firewall, NAT)

**Arrow keys or Alt keys print letters**
See the terminal settings in [Platform Notes](#platform-notes). `Ctrl-A`, `Ctrl-E`, `Ctrl-B`, `Ctrl-F`, `Ctrl-N` and `Ctrl-P` work everywhere.

**The screen is garbled after a resize or after another program wrote on the terminal**
`Ctrl-L` redraws everything.

**Odd column alignment with emoji**
Terminals do not all agree on the width of some emoji sequences. wire counts them as two columns; a terminal that draws them differently shifts the rest of that line only.

**Seeing what is exchanged**
```bash
wire --batch --debug guest@chat.example.org < /dev/null
```
prints the name of every message received on standard error.

---

## License

BSD 2-Clause license, free for personal and commercial use; see [LICENSE](LICENSE).
