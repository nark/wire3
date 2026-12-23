#!/usr/bin/env python3
"""A real session of `wire --batch` with a real wired3 server, checked from both sides.

    session-trial.py --wire PATH --port PORT [--host 127.0.0.1] -- COMMAND...

COMMAND runs bash where the server is, and reads its script on standard input: for instance
`wsl -d Ubuntu-22.04 -- bash -s` or `docker exec -i NAME bash -s`. The packages of wired3 and of wire
must be installed there: the second is a witness, another client that says what reached the server.

The server is a new one, in a folder of its own, that registers with no tracker. Its password is made
by itself, read from its log, and never printed. Everything is removed at the end.
"""

import argparse
import base64
import hashlib
import json
import os
import queue
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import time

WINDOWS = os.name == "nt"
password = ""
failures = 0


def show(text):
    if password:
        text = text.replace(password, "********")
    print(text, flush=True)


def check(what, passed, detail=""):
    global failures
    failures += 0 if passed else 1
    show(("  ok      " if passed else "  FAILED  ") + what + (f": {detail}" if detail and not passed else ""))
    return passed


class Remote:
    """The system of the server, by one bash that lasts as long as the trial.

    One, and not one per command: version 1 of WSL ends what runs in the others when one ends."""

    def __init__(self, command):
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                        # Not in the console of this script, which screen-trial.py watches.
                                        creationflags=0x08000000 if WINDOWS else 0)
        self.answers = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        self._send("T=$(mktemp -d)")

    def _read(self):
        for line in self.process.stdout:
            self.answers.put(line)
        self.answers.put(None)

    def _send(self, line):
        self.process.stdin.write((line + "\n").encode())
        self.process.stdin.flush()

    @staticmethod
    def _encoded(script):
        return base64.b64encode(script.encode()).decode()

    def start(self, script):
        """Leaves a script running."""
        name = secrets.token_hex(4)
        self._send(f"echo {self._encoded(script)} | base64 -d > $T/{name}; bash $T/{name} < /dev/null > /dev/null 2>&1 &")

    def run(self, script, required=True):
        mark = secrets.token_hex(8)
        self._send(f"echo {self._encoded(script)} | base64 -d > $T/run; bash $T/run < /dev/null > $T/out 2> $T/err; "
                   f'echo "{mark} $? $(base64 -w0 $T/out) $(base64 -w0 $T/err)"')
        while True:
            line = self.answers.get(timeout=120)
            if line is None:
                raise RuntimeError("the system of the server is gone")
            fields = line.decode(errors="replace").rstrip("\r\n").split(" ")
            if fields[0] == mark:
                break
        code, output, errors = int(fields[1]), *(base64.b64decode(field).decode(errors="replace") for field in fields[2:4])
        if required and code != 0:
            raise RuntimeError(f"on the server ({code}): {errors[-600:]}")
        return output

    def close(self):
        self._send("rm -rf $T; exit")
        self.process.stdin.close()
        self.process.wait(timeout=30)


class Server:
    """wired3 in a folder of its own. The commands of the trial never name another one."""

    def __init__(self, remote, port):
        self.remote = remote
        self.port = port
        self.folder = remote.run("mktemp -d /tmp/wired-trial.XXXXXX").strip()
        assert self.folder.startswith("/tmp/wired-trial.")
        remote.run(f"""set -e
mkdir -p '{self.folder}/etc' '{self.folder}/files/Uploads'
cat > '{self.folder}/etc/config.ini' <<'END'
[server]
files = files
name = Trial Server
description = Only for this trial
port = {port}

[settings]
trackers = []
register_with_trackers = false

[advanced]
compression = ALL
cipher = SECURE_ONLY
checksum = SECURE_ONLY

[security]
strict_identity = yes
END
""")

    def log(self):
        return self.remote.run(f"cat '{self.folder}/wired.log' 2>/dev/null || true")

    def start(self):
        """On version 1 of WSL, which only imitates Linux, the server sometimes ends by itself while it
        starts. It is started again, and this is said: the trial is about the client."""
        log = self.log()
        for attempt in range(10):
            before = log.count("listening on port")
            self.remote.start(f"cd '{self.folder}' && wired3 --working-directory '{self.folder}' --spec /usr/share/wired3/wired.xml > /dev/null 2> errors\n"
                              "echo \"ended with status $?\" > ended\n")
            for _ in range(60):
                time.sleep(0.5)
                log = self.log()
                ended = self.remote.run(f"cat '{self.folder}/ended' 2>/dev/null || true").strip()
                if ended:
                    break
                if log.count("listening on port") > before:
                    return log
            if not ended:
                break
            show(f"  note    the server {ended} while it started (attempt {attempt + 1})")
            self.remote.run(f"rm -f '{self.folder}/ended'")
        state = self.remote.run(f"tail -c 3000 '{self.folder}/errors'; ps ax", required=False)
        raise RuntimeError("the server does not start: " + re.sub(r"PASSWORD: \S+", "PASSWORD: ********", log)[-1500:] + state)

    def logins(self):
        return len(re.findall(r"Login from \S+ as 'admin' succeeded", self.log()))

    def stop(self):
        self.remote.run(f"""pid=$(cat '{self.folder}/wired3.pid')
kill $pid || exit 1
for i in $(seq 40); do kill -0 $pid 2>/dev/null || exit 0; sleep 0.25; done
kill -9 $pid; sleep 1; rm -f '{self.folder}/wired3.pid'""")
        wait_until(lambda: self.remote.run(f"cat '{self.folder}/ended' 2>/dev/null || true").strip())
        self.remote.run(f"rm -f '{self.folder}/ended'")

    def sha256(self, path):
        return self.remote.run(f"sha256sum < '{self.folder}/files{path}'", required=False).split(" ")[0].strip()


class Wire:
    """One run of the program under test: lines in, lines out."""

    alone = False  # with nothing but Windows in its path

    def __init__(self, program, address, home, secret, arguments=()):
        environment = dict(os.environ, WIRE_PASSWORD=secret, XDG_CONFIG_HOME=home)
        if Wire.alone:
            windows = os.environ["SystemRoot"]
            environment["PATH"] = f"{windows}\\System32;{windows}"
        self.process = subprocess.Popen([program, "--batch", *arguments, address], env=environment,
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.lines = []
        self.errors = b""
        self.waiting = queue.Queue()
        self.readers = [threading.Thread(target=self._read, daemon=True), threading.Thread(target=self._read_errors, daemon=True)]
        for reader in self.readers:
            reader.start()

    def _read(self):
        for line in self.process.stdout:
            text = line.decode("utf-8", errors="replace").rstrip("\r\n")
            self.lines.append(text)
            self.waiting.put(text)

    def _read_errors(self):
        self.errors = self.process.stderr.read()

    def send(self, line):
        self.process.stdin.write((line + "\n").encode())
        self.process.stdin.flush()

    def expect(self, pattern, seconds=60):
        """The next line, not seen yet, that matches."""
        end = time.time() + seconds
        while time.time() < end:
            try:
                line = self.waiting.get(timeout=0.2)
            except queue.Empty:
                if self.process.poll() is not None and self.waiting.empty():
                    return None
                continue
            if re.search(pattern, line):
                return line
        return None

    def finish(self, seconds=90):
        try:
            self.process.stdin.close()
        except OSError:
            pass
        try:
            code = self.process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            self.process.kill()
            code = "no end"
        for reader in self.readers:
            reader.join(10)
        return code

    def tell(self, name):
        """The last lines about a transfer, without its progress."""
        for line in [line for line in self.lines if name in line and "%" not in line][-4:]:
            show("    | " + line)

    def dump(self):
        for line in self.lines[-40:]:
            show("    | " + line)
        for line in self.errors.decode(errors="replace").splitlines()[-10:]:
            show("    ! " + line)


def wait_until(condition, seconds=20):
    end = time.time() + seconds
    while time.time() < end:
        if condition():
            return True
        time.sleep(0.5)
    return False


def is_private(path):
    """Whether nobody but the user (and the system) may open a file."""
    if not WINDOWS:
        return os.stat(path).st_mode & 0o077 == 0
    text = subprocess.run(["icacls", path], stdout=subprocess.PIPE).stdout.decode(errors="replace")
    entries = re.findall(r"([^\\\s:]+):\S*\(F\)", text)
    user = subprocess.run(["whoami"], stdout=subprocess.PIPE).stdout.decode(errors="replace").strip().split("\\")[-1]
    return [entry.lower() for entry in entries] == [user.lower()] and "(I)" not in text


def check_libraries(process, folder):
    """Every library loaded comes with the program or is a part of Windows, whatever else this machine has."""
    text = subprocess.run(["powershell", "-NoProfile", "-Command",
                           f"(Get-Process -Id {process.pid}).Modules | "
                           "ForEach-Object { $_.FileName + '|' + $_.FileVersionInfo.ProductName }"],
                          stdout=subprocess.PIPE).stdout.decode(errors="replace")
    # The file system of Windows makes no difference of case, and may give short names.
    folder = os.path.realpath(folder).lower() + os.sep
    windows = os.environ["SystemRoot"].lower() + os.sep
    own, strangers, count = [], [], 0
    for line in text.splitlines():
        path, _, product = line.strip().partition("|")
        if not path:
            continue
        count += 1
        if os.path.realpath(path).lower().startswith(folder):
            own.append(os.path.basename(path))
        elif not (path.lower().startswith(windows) and "Windows" in product):
            strangers.append(line.strip())
    show(f"          {len(own)} files of the package loaded, {count - len(own) - len(strangers)} of Windows")
    check("no library comes from elsewhere", not strangers, "; ".join(strangers))
    present = {name.lower() for name in os.listdir(folder) if name.lower().endswith((".dll", ".exe"))}
    missing = present - {name.lower() for name in own}
    check("every library of the package is used", bool(own) and not missing, ", ".join(sorted(missing)))


def digest(path):
    if not os.path.isfile(path):
        return "no file"
    result = hashlib.sha256()
    with open(path, "rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            result.update(block)
    return result.hexdigest()


def first_session(options, server, home, work):
    show("== Session: encryption, chat, files")
    outgoing, incoming = os.path.join(work, "à envoyer"), os.path.join(work, "reçus")
    os.mkdir(outgoing)
    os.mkdir(incoming)
    word, answer = secrets.token_hex(6), secrets.token_hex(6)

    # The witness: another client, on the system of the server, that listens to the same chat.
    log = f"{server.folder}/witness.log"
    server.remote.start(
        f"export XDG_CONFIG_HOME='{server.folder}/witness' WIRE_PASSWORD=; "
        f"(for i in $(seq 600); do [ -f '{server.folder}/say' ] && break; sleep 0.5; done; cat '{server.folder}/say'; sleep 5)"
        f" | wire --batch --nick Witness guest@127.0.0.1:{server.port} > '{log}' 2>&1\n")
    wait_until(lambda: "You are in" in server.remote.run(f"cat '{log}' 2>/dev/null || true"))

    wire = Wire(options.wire, f"admin@{options.host}:{options.port}", home, password,
                ["--nick", "Trial", "--downloads", incoming])
    try:
        if not check("connects and logs in", wire.expect(r"Connected to Trial Server") is not None):
            return
        check("the server saw the login", wait_until(lambda: server.logins() == 1))
        check("records the identity of the server", any("its identity was recorded" in line for line in wire.lines))
        check("joins the chat", wire.expect(r"You are in Public Chat") is not None)
        wire.send("/info")
        exchange, cipher = wire.expect(r"Key exchange "), wire.expect(r"Cipher ")
        show(f"          {(exchange or '').strip()} / {(cipher or '').strip()}")
        check("the session is encrypted, with the post-quantum exchange",
              bool(exchange and "ML-KEM-768" in exchange and cipher and re.search(r"AES|CHACHA", cipher, re.I) and "NONE" not in cipher.upper()))
        wire.send("/win 2")

        wire.send(f"Message {word} from the trial: é, ü, 日本, 🙂")
        seen = wait_until(lambda: f"<Trial> Message {word} from the trial: é, ü, 日本, 🙂" in server.remote.run(f"cat '{log}'"))
        check("the other client received the message, accents included", seen)
        server.remote.run(f"printf 'Answer {answer}: ça marche ✓\\n' > '{server.folder}/say.new' && mv '{server.folder}/say.new' '{server.folder}/say'")
        check("its answer is received", wire.expect(f"<Witness> Answer {answer}: ça marche ✓", 30) is not None)

        # Line ends, an end-of-file character and zeroes: a text-mode file would change them.
        files = {
            "small.bin": b"\r\n\n\r\x1a\x00" * 7 + os.urandom(1000),
            "empty.txt": b"",
            "Été à Zürich 日本.txt": "Accents dans le nom et dans le texte : é\r\n".encode() * 50,
            "large.bin": os.urandom(options.megabytes << 20),
        }
        for name, content in files.items():
            local = os.path.join(outgoing, name)
            with open(local, "wb") as file:
                file.write(content)
            expected = hashlib.sha256(content).hexdigest()
            wire.send(f'/put "{local.replace(chr(92), "/")}" /Uploads')
            wire.send("/wait")
            wire.send("/whois Trial")
            wire.expect(r"Client", 600)
            # wire says "done" once everything is sent, and the server gives the file its name a moment
            # later: asked for in between, it answers "internal error". Not the matter of this trial.
            uploaded = wait_until(lambda: server.sha256(f"/Uploads/{name}") == expected)
            if not check(f"{name} ({len(content)} bytes): on the server", uploaded):
                wire.tell(name)
            wire.send(f'/get "/Uploads/{name}"')
            wire.send("/wait")
            wire.send("/whois Trial")
            wire.expect(r"Client", 600)
            if not check(f"{name}: downloaded back", digest(os.path.join(incoming, name)) == expected):
                wire.tell(name)
        # Again and again: what depends on the moment shows sooner or later.
        for number in range(options.repeat):
            again = f"large-{number}.bin"
            wire.send(f'/get "/Uploads/large.bin" "{os.path.join(incoming, again).replace(chr(92), "/")}"')
            wire.send("/wait")
            wire.send("/whois Trial")
            wire.expect(r"Client", 600)
            if not check(f"large.bin: downloaded again as {again}", digest(os.path.join(incoming, again)) == expected):
                wire.tell("large.bin")

        # Typed as on Windows, with backslashes and no quotes.
        if WINDOWS:
            local = os.path.join(work, "plain.bin")
            shutil.copy(os.path.join(outgoing, "small.bin"), local)
            wire.send(f"/put {local} /Uploads")
            wire.send("/wait")
            wire.send("/whois Trial")
            wire.expect(r"Client", 60)
            check("a path with backslashes is understood", wait_until(lambda: server.sha256("/Uploads/plain.bin") == digest(local)))

        # Names that are ordinary where the server runs, and are not files on Windows.
        for name, local in (("a:b.txt", "a_b.txt"), ("NUL.txt", "_NUL.txt")):
            server.remote.run(f"printf '{name}' > '{server.folder}/files/Uploads/{name}'")
            wire.send(f'/get "/Uploads/{name}"')
            wire.send("/wait")
            wire.send("/whois Trial")
            wire.expect(r"Client", 60)
            kept = os.path.join(incoming, local if WINDOWS else name)
            check(f"{name} is saved as {os.path.basename(kept)}", digest(kept) == hashlib.sha256(name.encode()).hexdigest())

        if options.package:
            check_libraries(wire.process, os.path.dirname(options.wire))
        wire.send("/bookmark trial")
        check("saves a bookmark", wire.expect(r"Bookmark \"trial\" saved") is not None)
        wire.send("/quit")
        code = wire.finish()
        check("ends with status 0", code == 0, f"status {code}")
        # The library prints on standard output: every line there must be one of batch mode.
        check("standard output only has the lines of batch mode", all(line.startswith("[") for line in wire.lines))
    finally:
        wire.finish(5)
        if failures:
            wire.dump()
        server.remote.run(f"touch '{server.folder}/say'")

    config = os.path.join(home, "wire", "config.json")
    for path in (config, os.path.join(home, "wire", "known_servers.json")):
        check(f"{os.path.basename(path)} is for the user alone", os.path.isfile(path) and is_private(path))
    if os.path.isfile(config):
        with open(config, encoding="utf-8") as file:
            check("the bookmark has no password", password not in file.read())


def refused(options, server, home, secret, pattern, what):
    """A run that must end with status 2, without a session, and say why."""
    logins = server.logins()
    wire = Wire(options.wire, f"admin@{options.host}:{options.port}", home, secret)
    try:
        wire.send("this must never be said")
    except OSError:
        pass
    code = wire.finish()
    good = check(f"{what}: ends with status 2", code == 2, f"status {code}")
    good &= check(f"{what}: no session was opened", not any("Connected to" in line for line in wire.lines))
    good &= check(f"{what}: says why", any(re.search(pattern, line) for line in wire.lines))
    good &= check(f"{what}: the server saw no login", server.logins() == logins)
    if not good:
        wire.dump()


def accepted(options, home, what):
    wire = Wire(options.wire, f"admin@{options.host}:{options.port}", home, password)
    connected = wire.expect(r"Connected to") is not None
    code = wire.finish()
    if not check(what, connected and code == 0, f"status {code}"):
        wire.dump()


def main():
    global password
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--wire", help="the program to try; without it, only the server is started and stopped")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--package", action="store_true",
                        help="Windows: the program must do with the libraries beside it")
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--megabytes", type=int, default=40)
    parser.add_argument("--repeat", type=int, default=2, help="more downloads of the large file")
    parser.add_argument("command", nargs="+")
    options = parser.parse_args()
    if options.port == 4871:
        parser.error("4871 is the port of real servers")
    if options.host not in ("127.0.0.1", "localhost"):
        parser.error("the server of the trial is on this machine")

    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    Wire.alone = options.package
    if options.wire:
        options.wire = os.path.abspath(options.wire)
    work = tempfile.mkdtemp(prefix="wire-trial-")
    home = os.path.join(work, "config")
    known = os.path.join(home, "wire", "known_servers.json")
    remote = Remote(options.command)
    server = Server(remote, options.port)
    running = False
    try:
        found = re.search(r"INITIAL ADMIN PASSWORD: (\S+)", server.start())
        running = True
        if not found:
            raise RuntimeError("the server gave no password")
        password = found.group(1)
        if os.environ.get("GITHUB_ACTIONS"):
            print(f"::add-mask::{password}", flush=True)
        show("== " + server.remote.run("wired3 --version").strip() + ", " + server.remote.run("uname -srm").strip())

        if not options.wire:
            server.stop()
            running = False
            server.start()
            running = True
            check("the server starts, stops and starts again", True)
            sys.exit(0)

        first_session(options, server, home, work)
        if not os.path.isfile(known):
            raise RuntimeError("no identity was recorded: the rest would prove nothing")

        show("== A wrong password")
        refused(options, server, home, secrets.token_hex(8), "wrong login or password|refused the login", "wrong password")

        show("== Another identity than the one recorded")
        with open(known, "rb") as file:
            recorded = file.read()
        check("two identities are recorded", len(json.loads(recorded)) == 2)
        for what, keys in (("other classical key", "wired-identity.key"), ("other post-quantum key", "wired-identity-pq.key"),
                           ("both keys changed", "wired-identity.key wired-identity-pq.key")):
            server.stop()
            running = False
            server.remote.run(f"set -e; cd '{server.folder}'; mkdir kept; for key in {keys}; do mv $key kept/; done")
            server.start()
            running = True
            refused(options, server, home, password, r"recorded:", what)
            with open(known, "rb") as file:
                check(f"{what}: what was recorded is unchanged", file.read() == recorded)
            server.stop()
            running = False
            server.remote.run(f"set -e; cd '{server.folder}'; mv -f kept/* .; rmdir kept")
            server.start()
            running = True
        accepted(options, home, "with its own keys back, the server is accepted")
    except Exception as error:
        check("the trial goes to its end", False, str(error))
    finally:
        if running:
            server.stop()
        remote.run(f"rm -rf '{server.folder}'", required=False)
        remote.close()
        shutil.rmtree(work, ignore_errors=True)
        show("== " + ("Everything passed" if failures == 0 else f"{failures} FAILED"))
    sys.exit(0 if failures == 0 else 1)


if __name__ == "__main__":
    main()
