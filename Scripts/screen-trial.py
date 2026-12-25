#!/usr/bin/env python3
"""Drives the full-screen interface of wire as a person would, and reads its screen back.

    screen-trial.py --wire PATH --port PORT [--backend pty|conpty|classic] -- COMMAND...

COMMAND runs bash where the server is, as for session-trial.py, which starts the server.

  pty      macOS and Linux: a pseudo terminal. With --over, on another machine by SSH.
  conpty   Windows: the pseudo console, which is what Windows Terminal and SSH use.
  classic  Windows: the classic console window, read and typed into by its own functions.

What is read is what the console holds, not what is painted: fonts, colours on a real screen and a
real keyboard are for a person to judge.
"""

import argparse
import importlib.util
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
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
specification = importlib.util.spec_from_file_location("session_trial", os.path.join(HERE, "session-trial.py"))
trial = importlib.util.module_from_spec(specification)
specification.loader.exec_module(trial)
show, check, wait_until = trial.show, trial.check, trial.wait_until
WINDOWS = os.name == "nt"


# ---------------------------------------------------------------------------------------------- screen

def width_of(character):
    if unicodedata.combining(character) or character in "\u200d\ufe0f":
        return 0
    return 2 if unicodedata.east_asian_width(character) in "WF" else 1


class Screen:
    """A terminal, as far as the sequences of wire and of the pseudo console go."""

    def __init__(self, width, height, answer=lambda data: None):
        self.answer = answer
        self.alternate = False
        self.cursor_shown = True
        self.paste = False
        self.pending = ""
        self.colours = set()
        self.main = None
        self.width, self.height = width, height
        self.clear()

    def clear(self):
        self.cells = [[" "] * self.width for _ in range(self.height)]
        self.x = self.y = 0

    def resize(self, width, height):
        self.width, self.height = width, height
        rows = [(row + [" "] * width)[:width] for row in self.cells][-height:]
        self.cells = rows + [[" "] * width for _ in range(height - len(rows))]
        self.x, self.y = min(self.x, width - 1), min(self.y, height - 1)

    def rows(self):
        return ["".join(row) for row in self.cells]

    def feed(self, text):
        text = self.pending + text
        self.pending = ""
        i = 0
        while i < len(text):
            c = text[i]
            if c == "\x1b":
                match = re.compile(r"\x1b(?:\[([0-9;:?<=>!]*)([ -/]*)([@-~])|\]([^\x07\x1b]*)(?:\x07|\x1b\\)|([()#][0-9A-Za-z])|([=>78MDEHc]))").match(text, i)
                if match is None:
                    if len(text) - i < 200:
                        self.pending = text[i:]
                        return
                    i += 1
                    continue
                if match.group(3):
                    self.control(match.group(1), match.group(3))
                i = match.end()
                continue
            i += 1
            if c == "\r":
                self.x = 0
            elif c == "\n":
                self.line_feed()
            elif c == "\b":
                self.x = max(0, self.x - 1)
            elif c >= " ":
                self.put(c)

    def line_feed(self):
        if self.y == self.height - 1:
            self.cells.pop(0)
            self.cells.append([" "] * self.width)
        else:
            self.y += 1

    def put(self, c):
        w = width_of(c)
        if w == 0:
            x = min(self.x, self.width) - 1
            while x > 0 and self.cells[self.y][x] == "":
                x -= 1
            if x >= 0:
                self.cells[self.y][x] += c
            return
        if self.x + w > self.width:
            if self.alternate:
                self.x = self.width - w
            else:
                self.x = 0
                self.line_feed()
        self.cells[self.y][self.x] = c
        if w == 2:
            self.cells[self.y][self.x + 1] = ""
        self.x += w

    def control(self, parameters, final):
        private = parameters[:1] in ("?", ">", "=")
        numbers = [int(part) if part.isdigit() else 0 for part in re.split("[;:]", parameters.lstrip("?>=<"))] or [0]
        first = numbers[0]
        many = max(1, first)
        row = self.cells[self.y]
        if private:
            if final in "hl":
                on = final == "h"
                for number in numbers:
                    if number == 1049:
                        if on and not self.alternate:
                            self.main = (self.cells, self.x, self.y)
                            self.clear()
                        elif not on and self.alternate and self.main:
                            self.cells, self.x, self.y = self.main
                            self.resize(self.width, self.height)
                        self.alternate = on
                    elif number == 25:
                        self.cursor_shown = on
                    elif number == 2004:
                        self.paste = on
        elif final in "Hf":
            self.y = min(self.height, many) - 1
            self.x = min(self.width, max(1, numbers[1] if len(numbers) > 1 else 1)) - 1
        elif final == "G":
            self.x = min(self.width, many) - 1
        elif final == "d":
            self.y = min(self.height, many) - 1
        elif final == "A":
            self.y = max(0, self.y - many)
        elif final == "B":
            self.y = min(self.height - 1, self.y + many)
        elif final == "C":
            self.x = min(self.width - 1, self.x + many)
        elif final == "D":
            self.x = max(0, self.x - many)
        elif final == "J":
            if first == 2:
                self.cells = [[" "] * self.width for _ in range(self.height)]
            elif first == 0:
                row[self.x:] = [" "] * (self.width - self.x)
                for y in range(self.y + 1, self.height):
                    self.cells[y] = [" "] * self.width
        elif final == "K":
            start, end = {0: (self.x, self.width), 1: (0, self.x + 1), 2: (0, self.width)}.get(first, (0, 0))
            row[start:end] = [" "] * (min(end, self.width) - start)
        elif final == "X":
            end = min(self.width, self.x + many)
            row[self.x:end] = [" "] * (end - self.x)
        elif final == "P":
            del row[self.x:self.x + many]
            row.extend([" "] * (self.width - len(row)))
        elif final == "@":
            row[self.x:self.x] = [" "] * many
            del row[self.width:]
        elif final == "m":
            for index, number in enumerate(numbers):
                if number in (38, 48) and index + 1 < len(numbers):
                    self.colours.add({5: "palette", 2: "true"}.get(numbers[index + 1], "?"))
                    break
                if 30 <= number <= 37 or 90 <= number <= 97:
                    self.colours.add("basic")
        elif final == "c":
            self.answer("\x1b[?62;22c")
        elif final == "n" and first == 6:
            self.answer(f"\x1b[{self.y + 1};{self.x + 1}R")


# ------------------------------------------------------------------------------------------ terminals

KEYS = {"left": "\x1b[D", "right": "\x1b[C", "up": "\x1b[A", "down": "\x1b[B", "home": "\x1b[H", "end": "\x1b[F",
        "pageup": "\x1b[5~", "pagedown": "\x1b[6~", "delete": "\x1b[3~", "backspace": "\x7f", "tab": "\t", "enter": "\r",
        "ctrl-left": "\x1b[1;5D", "ctrl-right": "\x1b[1;5C", "escape": "\x1b"}


class Stream:
    """What both pseudo terminals share: bytes one way, a screen the other."""

    def begin(self, width, height):
        self.lock = threading.Lock()
        self.raw = ""
        self.screen = Screen(width, height, self.write)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        import codecs
        decoder = codecs.getincrementaldecoder("utf-8")("replace")
        while True:
            data = self.read()
            if not data:
                return
            text = decoder.decode(data)
            with self.lock:
                self.raw += text
                self.screen.feed(text)

    def rows(self):
        with self.lock:
            return self.screen.rows()

    def type(self, text):
        self.write(text)

    def press(self, key):
        self.write(KEYS[key])

    def ctrl(self, letter):
        self.write(chr(ord(letter) - 96))

    def interrupt(self):
        self.ctrl("c")

    def alt(self, character):
        self.write("\x1b" + character)

    def paste(self, text):
        self.write("\x1b[200~" + text + "\x1b[201~")


class Pty(Stream):
    def __init__(self, command, environment, width, height):
        import fcntl, pty, struct, termios
        self.set = lambda w, h: fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", h, w, 0, 0))
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, 0, 0))
            os.execvpe(command[0], command, dict(environment, TERM="xterm-256color", COLORTERM="truecolor"))
        self.begin(width, height)

    def read(self):
        try:
            return os.read(self.fd, 65536)
        except OSError:
            return b""

    def write(self, text):
        os.write(self.fd, text.encode())

    def resize(self, width, height):
        with self.lock:
            self.screen.resize(width, height)
        self.set(width, height)

    def wait(self, seconds):
        def ended():
            try:
                return os.waitpid(self.pid, os.WNOHANG)[0] != 0
            except ChildProcessError:
                return True
        return wait_until(ended, seconds)

    def close(self):
        # What a terminal that closes does to the programs in it. Over SSH, the connection is cut.
        import signal
        os.killpg(self.pid, signal.SIGHUP)


class ConPty(Stream):
    def __init__(self, command, environment, width, height):
        import ctypes
        from ctypes import wintypes
        self.c = ctypes
        self.k = k = ctypes.WinDLL("kernel32", use_last_error=True)
        k.CreatePseudoConsole.argtypes = [wintypes.DWORD, wintypes.HANDLE, wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(ctypes.c_void_p)]
        k.ResizePseudoConsole.argtypes = [ctypes.c_void_p, wintypes.DWORD]
        k.ClosePseudoConsole.argtypes = [ctypes.c_void_p]
        k.UpdateProcThreadAttribute.argtypes = [ctypes.c_void_p, wintypes.DWORD, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
                                                ctypes.c_void_p, ctypes.c_void_p]
        k.InitializeProcThreadAttributeList.argtypes = [ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, ctypes.POINTER(ctypes.c_size_t)]
        k.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
        k.ReadFile.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p]
        k.WriteFile.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p]

        class StartupInfo(ctypes.Structure):
            _fields_ = [("cb", wintypes.DWORD), ("r1", wintypes.LPWSTR), ("desktop", wintypes.LPWSTR), ("title", wintypes.LPWSTR),
                        ("x", wintypes.DWORD * 8), ("show", wintypes.WORD), ("r2", wintypes.WORD), ("r3", ctypes.c_void_p),
                        ("handles", wintypes.HANDLE * 3), ("attributes", ctypes.c_void_p)]

        class ProcessInformation(ctypes.Structure):
            _fields_ = [("process", wintypes.HANDLE), ("thread", wintypes.HANDLE), ("pid", wintypes.DWORD), ("tid", wintypes.DWORD)]

        def pipe():
            reading, writing = wintypes.HANDLE(), wintypes.HANDLE()
            if not k.CreatePipe(ctypes.byref(reading), ctypes.byref(writing), None, 0):
                raise ctypes.WinError(ctypes.get_last_error())
            return reading, writing

        theirs_in, self.input = pipe()
        self.output, theirs_out = pipe()
        self.console = ctypes.c_void_p()
        if k.CreatePseudoConsole(height << 16 | width, theirs_in, theirs_out, 0, ctypes.byref(self.console)) != 0:
            raise RuntimeError("no pseudo console")
        size = ctypes.c_size_t()
        k.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(size))
        self.attributes = ctypes.create_string_buffer(size.value)
        k.InitializeProcThreadAttributeList(self.attributes, 1, 0, ctypes.byref(size))
        k.UpdateProcThreadAttribute(self.attributes, 0, 0x20016, self.console, ctypes.sizeof(ctypes.c_void_p), None, None)
        information, startup = ProcessInformation(), StartupInfo()
        startup.cb = ctypes.sizeof(startup)
        startup.attributes = ctypes.addressof(self.attributes)
        # Without this, a program started from one whose output goes to a pipe inherits that pipe.
        startup.x[7] = 0x100
        block = ctypes.create_unicode_buffer("".join(f"{key}={value}\0" for key, value in environment.items()) + "\0")
        if not k.CreateProcessW(None, ctypes.create_unicode_buffer(subprocess.list2cmdline(command)), None, None, False,
                                0x00080000 | 0x00000400, block, None, ctypes.byref(startup), ctypes.byref(information)):
            raise ctypes.WinError(ctypes.get_last_error())
        self.process, self.pid = information.process, information.pid
        k.CloseHandle(theirs_in)
        k.CloseHandle(theirs_out)
        self.begin(width, height)

    def read(self):
        buffer, count = self.c.create_string_buffer(65536), self.c.c_ulong()
        if not self.k.ReadFile(self.output, buffer, len(buffer), self.c.byref(count), None):
            return b""
        return buffer.raw[:count.value]

    def write(self, text):
        data, count = text.encode(), self.c.c_ulong()
        self.k.WriteFile(self.input, data, len(data), self.c.byref(count), None)

    def resize(self, width, height):
        with self.lock:
            self.screen.resize(width, height)
        self.k.ResizePseudoConsole(self.console, height << 16 | width)

    def wait(self, seconds):
        return self.k.WaitForSingleObject(self.process, int(seconds * 1000)) == 0

    def close(self):
        # It waits for what is left to be read: the reading thread is there for that.
        self.k.ClosePseudoConsole(self.console)


class Classic:
    """The console window this script runs in, shared with wire. Keys are the events of a keyboard."""

    VIRTUAL = {"left": 0x25, "up": 0x26, "right": 0x27, "down": 0x28, "home": 0x24, "end": 0x23, "pageup": 0x21, "pagedown": 0x22,
               "delete": 0x2E, "backspace": 0x08, "tab": 0x09, "enter": 0x0D, "escape": 0x1B, "ctrl-left": 0x25, "ctrl-right": 0x27}
    TEXT = {"backspace": "\b", "tab": "\t", "enter": "\r", "escape": "\x1b"}

    def __init__(self, command, environment, width, height):
        import ctypes
        from ctypes import wintypes
        self.c, self.w = ctypes, wintypes
        self.k = k = ctypes.WinDLL("kernel32", use_last_error=True)
        self.u = ctypes.WinDLL("user32", use_last_error=True)
        k.CreateFileW.restype = wintypes.HANDLE
        k.GetConsoleWindow.restype = wintypes.HWND
        self.input = wintypes.HANDLE(k.CreateFileW("CONIN$", 0xC0000000, 3, None, 3, 0, None))
        self.resize(width, height)
        self.found = self.modes()
        self.process = subprocess.Popen(command, env=environment)
        self.pid = self.process.pid
        self.raw = ""

    def _output(self):
        # The active buffer changes with the alternate screen: opened each time.
        return self.w.HANDLE(self.k.CreateFileW("CONOUT$", 0xC0000000, 3, None, 3, 0, None))

    def _info(self, handle):
        class Info(self.c.Structure):
            _fields_ = [("width", self.c.c_short), ("height", self.c.c_short), ("x", self.c.c_short), ("y", self.c.c_short),
                        ("attributes", self.c.c_ushort), ("left", self.c.c_short), ("top", self.c.c_short), ("right", self.c.c_short),
                        ("bottom", self.c.c_short), ("mx", self.c.c_short), ("my", self.c.c_short)]
        info = Info()
        self.k.GetConsoleScreenBufferInfo(handle, self.c.byref(info))
        return info

    def modes(self):
        output, i, o = self._output(), self.w.DWORD(), self.w.DWORD()
        self.k.GetConsoleMode(self.input, self.c.byref(i))
        self.k.GetConsoleMode(output, self.c.byref(o))
        self.k.CloseHandle(output)
        return i.value, o.value, self.k.GetConsoleCP(), self.k.GetConsoleOutputCP()

    def rows(self):
        output = self._output()
        info = self._info(output)
        width, rows = info.right - info.left + 1, []
        for y in range(info.top, info.bottom + 1):
            buffer, count = self.c.create_string_buffer(width * 8), self.w.DWORD()
            self.k.ReadConsoleOutputCharacterW(output, buffer, width, self.w.DWORD((y & 0xFFFF) << 16 | info.left & 0xFFFF), self.c.byref(count))
            rows.append(buffer.raw[:count.value * 2].decode("utf-16-le", "replace"))
        self.k.CloseHandle(output)
        return rows

    def _key(self, virtual, unit, state=0):
        class Key(self.c.Structure):
            _fields_ = [("kind", self.c.c_ushort), ("pad", self.c.c_ushort), ("down", self.c.c_int), ("repeat", self.c.c_ushort),
                        ("virtual", self.c.c_ushort), ("scan", self.c.c_ushort), ("unit", self.c.c_ushort), ("state", self.c.c_uint)]
        records = (Key * 2)()
        for record, down in zip(records, (1, 0)):
            record.kind, record.down, record.repeat = 1, down, 1
            record.virtual, record.unit, record.state = virtual, unit, state
            record.scan = self.u.MapVirtualKeyW(virtual, 0)
        count = self.w.DWORD()
        self.k.WriteConsoleInputW(self.input, records, 2, self.c.byref(count))

    def type(self, text):
        # AltGr is Alt and Control together for Windows: the character must win over the shortcut.
        for character in text:
            if character in "@#€{}[]\\|":
                self._key({"@": 0x30, "€": 0x45, "#": 0x33}.get(character, 0x34), ord(character), 0x0001 | 0x0008)
                continue
            data = character.encode("utf-16-le")
            for index in range(0, len(data), 2):
                unit = int.from_bytes(data[index:index + 2], "little")
                virtual = self.u.VkKeyScanW(unit) & 0xFF if len(data) == 2 and unit < 0x80 else 0
                self._key(0 if virtual == 0xFF else virtual, unit)

    def press(self, key):
        state = (0x0008 if key.startswith("ctrl-") else 0) | (0x0100 if self.VIRTUAL[key] in range(0x21, 0x2F) else 0)
        self._key(self.VIRTUAL[key], ord(self.TEXT.get(key, "\0")), state)

    def ctrl(self, letter):
        self._key(ord(letter.upper()), ord(letter) - 96, 0x0008)

    def interrupt(self, event=0):
        """Ctrl-C, or Ctrl-Break, when the console itself takes care of it. It goes to every program of
        the window, and this one must live on."""
        if not hasattr(self, "survive"):
            Classic.survive = self.c.WINFUNCTYPE(self.c.c_int, self.c.c_ulong)(lambda event: 1)
            self.k.SetConsoleCtrlHandler(Classic.survive, True)
        self.k.GenerateConsoleCtrlEvent(event, 0)

    def alt(self, character):
        self._key(ord(character.upper()), ord(character), 0x0002)

    paste = None

    def resize(self, width, height):
        """Moves the edge of the window, as with the mouse."""
        class Rectangle(self.c.Structure):
            _fields_ = [("left", self.c.c_long), ("top", self.c.c_long), ("right", self.c.c_long), ("bottom", self.c.c_long)]
        window = self.w.HWND(self.k.GetConsoleWindow())
        for _ in range(3):
            columns, lines = self.size()
            if (columns, lines) == (width, height):
                break
            outer, inner = Rectangle(), Rectangle()
            self.u.GetWindowRect(window, self.c.byref(outer))
            self.u.GetClientRect(window, self.c.byref(inner))
            cell = inner.right / columns, inner.bottom / lines
            self.u.SetWindowPos(window, None, 0, 0, int(outer.right - outer.left + (width - columns) * cell[0]),
                                int(outer.bottom - outer.top + (height - lines) * cell[1]), 0x0002 | 0x0004)
            time.sleep(0.7)

    def size(self):
        output = self._output()
        info = self._info(output)
        self.k.CloseHandle(output)
        return info.right - info.left + 1, info.bottom - info.top + 1

    def wait(self, seconds):
        try:
            self.process.wait(seconds)
            return True
        except subprocess.TimeoutExpired:
            return False


# ---------------------------------------------------------------------------------------------- trial

class Session:
    """One run of wire, inside a wrapper that says how the console was before and after."""

    def __init__(self, options, arguments, variables, width=100, height=30):
        self.options = options
        wire = [options.wire, *arguments]
        environment = {key: value for key, value in os.environ.items() if key not in ("WIRE_PASSWORD", "NO_COLOR")}
        if options.backend == "classic":
            self.terminal = Classic(wire, dict(environment, **variables), width, height)
        elif options.over:
            pairs = ";".join(f"{key}={value}" for key, value in variables.items()) or "none"
            quoted = " ".join(f'"{part}"' for part in [options.modes, pairs, *wire])
            self.terminal = Pty([*options.over.split(" "), f"powershell -NoProfile -ExecutionPolicy Bypass -File {quoted}"],
                                environment, width, height)
        elif options.backend == "conpty":
            command = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", os.path.join(HERE, "console-modes.ps1"), "none", *wire]
            self.terminal = ConPty(command, dict(environment, **variables), width, height)
        else:
            # Without PENDIN, which macOS sets by itself when the mode of the terminal changes.
            script = 'state() { stty -g | sed "s/lflag=20000/lflag=/"; }; echo "BEFORE $(state) ."; '
            script += '"$@"; status=$?; echo "AFTER $(state) ."; echo "STATUS $status ."; sleep 0.3'
            self.terminal = Pty(["sh", "-c", script, "sh", *wire], dict(environment, **variables), width, height)

    def rows(self):
        return self.terminal.rows()

    def text(self):
        return "\n".join(self.rows())

    def see(self, what, seconds=20):
        test = what if callable(what) else (lambda: re.search(what, self.text()) is not None)
        return wait_until(test, seconds)

    def legible(self, text):
        """What the functions that read a classic window give for a text: a mark for each character
        outside the basic plane. The window itself holds the character."""
        if self.options.backend != "classic":
            return text
        return "".join("\ufffd" if ord(character) > 0xFFFF else character for character in text)

    def input_row(self):
        return self.rows()[-1].rstrip()

    def dump(self):
        for row in self.rows():
            show("    |" + row.rstrip())

    def expect(self, name, what, seconds=20):
        good = check(name, self.see(what, seconds))
        if not good:
            self.dump()
        return good

    def ended(self, name, status, code_page=True):
        """The console is as it was, and the program gave the expected status.

        The runtime of Swift changes the code page of the output at the start and gives it back at the
        end, which a crash prevents: `code_page` leaves it out."""
        terminal = self.terminal
        good = check(f"{name}: wire ends", terminal.wait(25))
        if isinstance(terminal, Classic):
            check(f"{name}: status {status}", terminal.process.returncode == status, f"{terminal.process.returncode}")
            now = terminal.modes()
            kept = 4 if code_page else 3
            check(f"{name}: the console is set as before", now[:kept] == terminal.found[:kept], f"{terminal.found} then {now}")
            # The ordinary screen has nothing of the interface.
            if not check(f"{name}: ordinary screen", not self.rows()[0].startswith("== Trial Server")):
                self.dump()
            return
        time.sleep(0.5)
        with terminal.lock:
            raw, screen = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)", " ", terminal.raw), terminal.screen
        before, after = re.search(r"BEFORE (.*?) \.", raw), re.search(r"AFTER (.*?) \.", raw)
        code = re.search(r"STATUS (\S+) \.", raw)
        good &= check(f"{name}: status {status}", bool(code) and code.group(1) == str(status), code.group(1) if code else "none")
        kept = None if code_page else 3
        same = bool(before and after) and before.group(1).split()[:kept] == after.group(1).split()[:kept]
        good &= check(f"{name}: the console is set as before", same,
                      f"{before and before.group(1)} then {after and after.group(1)}")
        good &= check(f"{name}: ordinary screen, cursor shown, no bracketed paste",
                      not screen.alternate and screen.cursor_shown and not screen.paste)
        if not good:
            self.dump()


def remote_text(server, path):
    return server.remote.run(f"cat '{path}'")


def questions_and_screen(options, server, home, witness_log, password):
    show("== Questions at the start")
    session = Session(options, [], {"XDG_CONFIG_HOME": home})
    terminal = session.terminal
    if not session.expect("asks for the server", r"Server: *$|Server: "):
        return None
    terminal.type(f"{options.host}:{options.port}")
    terminal.press("enter")
    session.expect("asks for the login", r"Login \[guest\]: ")
    terminal.type("admin")
    terminal.press("enter")
    session.expect("asks for the password", r"Password for admin")
    terminal.type(password)
    time.sleep(0.5)
    check("the password is not shown", password not in session.text() and password[:4] not in session.text())
    terminal.press("enter")

    show("== The screen")
    if not session.expect("the title, the chat and the users", lambda: "Trial Server" in session.rows()[0]
                          and "Public Chat" in session.rows()[0] and "Witness" in session.text()):
        return None
    rows = session.rows()
    check("the screen has its whole size", len(rows) == 30 and all(row[80] == "|" for row in rows[1:28]), "separator of the user list")
    check("status line and input line", rows[28].startswith("-- ") and "2:#Public Chat" in rows[28] and rows[29].startswith(">"))
    session.dump()

    show("== Typing")
    word = secrets.token_hex(4)
    line = f"{word} é è ç à ù ^ ê ï € @ # ñ ß 日本 🙂 ok"
    terminal.type(line)
    session.expect("accents, AltGr characters, Japanese and an emoji are on the input line",
                   lambda: re.sub(r"\s+", "", session.legible(line)) in re.sub(r"\s+", "", session.input_row()))
    terminal.press("enter")
    check("the other client received them", wait_until(lambda: f"> {line}" in server.remote.run(f"cat '{witness_log}'")))
    session.expect("they are shown in the chat, and the user list stays in its place",
                   lambda: any(word in row and row[-19:].startswith("|") or word in row and "|" in row[60:] for row in session.rows()[1:28]))
    row = next((row for row in session.rows()[1:28] if word in row), "")
    show("    |" + row.rstrip())

    def edited(name, text):
        session.expect(name, lambda: session.input_row() == ("> " + text).rstrip())

    terminal.type("one two tree")
    terminal.press("left")
    terminal.press("left")
    terminal.press("left")
    terminal.type("h")
    edited("arrows", "one two three")
    terminal.press("home")
    terminal.type("0 ")
    terminal.press("end")
    terminal.type(" 4")
    edited("Home and End", "0 one two three 4")
    terminal.press("backspace")
    terminal.press("backspace")
    edited("Backspace", "0 one two three")
    terminal.press("ctrl-left")
    terminal.type("x")
    edited("Ctrl and an arrow move by a word", "0 one two xthree")
    terminal.press("backspace")
    terminal.press("delete")
    edited("Delete", "0 one two hree")
    terminal.ctrl("w")
    edited("Ctrl-W", "0 one hree")
    terminal.ctrl("a")
    terminal.ctrl("k")
    edited("Ctrl-A, Ctrl-K", "")
    terminal.press("up")
    session.expect("the arrow up recalls the last line", lambda: word in session.input_row())
    terminal.ctrl("u")
    edited("Ctrl-U", "")
    terminal.type("/jo")
    terminal.press("tab")
    session.expect("Tab completes a command", lambda: "/join" in session.input_row())
    terminal.ctrl("u")
    terminal.type("e\u0301")
    if options.backend != "classic":
        session.expect("a letter and its combining accent", lambda: unicodedata.normalize("NFC", session.input_row()) == "> é")
    word = secrets.token_hex(4)
    terminal.type(" " + word)
    terminal.press("enter")
    check("a letter and its combining accent are sent", wait_until(
        lambda: f"> é {word}" in unicodedata.normalize("NFC", remote_text(server, witness_log))))

    if terminal.paste:
        pasted = secrets.token_hex(4)
        terminal.paste(f"{pasted} first\r\nsecond é 🙂")
        session.expect("a pasted text of two lines stays on the input line",
                       lambda: pasted in session.input_row() and "first" in session.input_row() and "second" in session.input_row())
        time.sleep(1)
        check("and is not sent", pasted not in server.remote.run(f"cat '{witness_log}'"))
        terminal.ctrl("u")

    show("== Views, scrolling, size")
    terminal.alt("1")
    session.expect("Alt-1", lambda: "[1:server" in session.rows()[28])
    terminal.alt("2")
    session.expect("Alt-2", lambda: "[2:#Public Chat" in session.rows()[28])
    terminal.ctrl("p")
    session.expect("Ctrl-P", lambda: "[1:server" in session.rows()[28])
    terminal.ctrl("n")
    session.expect("Ctrl-N", lambda: "[2:#Public Chat" in session.rows()[28])
    terminal.type("/help")
    terminal.press("enter")
    session.expect("a long text", r"Ctrl-C quits|Up/Down recall it")
    bottom = session.rows()[1:28]
    terminal.press("pageup")
    session.expect("Page Up", lambda: session.rows()[1:28] != bottom and "Ctrl-C quits" not in session.text())
    terminal.press("pagedown")
    session.expect("Page Down", lambda: [row[:80] for row in session.rows()[1:28]] == [row[:80] for row in bottom])
    before = session.rows()
    terminal.ctrl("l")
    time.sleep(1)
    check("Ctrl-L draws the same screen", session.rows() == before)

    for width, height, users in ((72, 20, True), (50, 12, False), (120, 35, True), (100, 30, True)):
        terminal.resize(width, height)
        if options.backend == "classic":
            # The screen of the machine and the scroll bar have their say on the size of a window.
            asked, (width, height) = (width, height), terminal.size()
            users = width >= 60
            show(f"          a window of {asked[0]} by {asked[1]} was asked, it is {width} by {height}")

        def fits():
            rows = session.rows()
            return (len(rows) == height and rows[0].startswith("== Trial Server") and rows[0].rstrip().endswith("=") and
                    rows[height - 2].startswith("-- ") and rows[height - 1].startswith(">") and
                    len(rows[0].rstrip()) == width and ("| Witness" in "\n".join(rows)) == users)
        session.expect(f"{width} by {height}", fits)
    return session


def run(options):
    password = ""
    work = tempfile.mkdtemp(prefix="wire-screen-")
    remote = trial.Remote(options.command)
    server = trial.Server(remote, options.port)
    running = False
    base = options.work or work
    slash = "\\" if options.over or WINDOWS else "/"
    try:
        log = server.start()
        running = True
        password = trial.password = re.search(r"INITIAL ADMIN PASSWORD: (\S+)", log).group(1)
        if os.environ.get("GITHUB_ACTIONS"):
            print(f"::add-mask::{password}", flush=True)
        witness_log = f"{server.folder}/witness.log"

        def witness():
            remote.start(f"export XDG_CONFIG_HOME='{server.folder}/witness' WIRE_PASSWORD=; "
                         f"(for i in $(seq 2400); do [ -f '{server.folder}/say' ] && break; sleep 0.5; done)"
                         f" | wire --batch --nick Witness guest@127.0.0.1:{server.port} > '{witness_log}' 2>&1\n")
            wait_until(lambda: "You are in" in remote.run(f"cat '{witness_log}' 2>/dev/null || true"))

        def present(nick):
            """Whether the witness still sees somebody, from what it was told."""
            lines = remote.run(f"cat '{witness_log}'").splitlines()
            joined = sum(f"{nick} joined" in line for line in lines)
            left = sum(bool(re.search(f"{nick} (left|disconnected)", line)) for line in lines)
            return joined > left

        witness()
        home = base + slash + "config-" + secrets.token_hex(4)
        address = f"admin@{options.host}:{options.port}"

        session = questions_and_screen(options, server, home, witness_log, password)
        if session is None:
            raise RuntimeError("the interface does not come")
        if options.backend != "classic":
            check("24-bit colours", "true" in session.terminal.screen.colours, str(session.terminal.screen.colours))
        session.terminal.ctrl("c")
        session.ended("Ctrl-C", 0)

        show("== Ways out")
        variables = {"XDG_CONFIG_HOME": home, "WIRE_PASSWORD": password}
        started = Session(options, ["--nick", "Leaver", address], dict(variables, NO_COLOR="1"))
        if started.expect("connects without a question", lambda: "Leaver" in started.text() and "Witness" in started.text()):
            if options.backend != "classic":
                check("NO_COLOR: no colour", not started.terminal.screen.colours, str(started.terminal.screen.colours))
            started.terminal.type("/quit")
            started.terminal.press("enter")
        started.ended("/quit", 0)

        refused = Session(options, [address], dict(variables, WIRE_PASSWORD=secrets.token_hex(8)))
        refused.ended("wrong password", 2)
        if options.backend != "classic":
            check("wrong password: the explanation stays on the ordinary screen",
                  "wrong login or password" in re.sub(r"\s+", " ", refused.text()))

        if WINDOWS or options.over:
            asked = Session(options, [address], {"XDG_CONFIG_HOME": home})
            asked.see(r"Password for admin")
            asked.terminal.type("secret")
            time.sleep(0.5)
            asked.terminal.interrupt()
            # STATUS_CONTROL_C_EXIT
            asked.ended("Ctrl-C at the password", 0xC000013A if options.backend == "classic" else -1073741510)

        if WINDOWS:
            ways_out_of_windows(options, address, variables)
        if options.backend != "classic":
            closed = Session(options, ["--nick", "Closer", address], variables)
            closed.see(lambda: "Closer" in closed.text() and "Witness" in closed.text())
            closed.terminal.close()
            check("the window closes: wire ends and the server is told", wait_until(lambda: not present("Closer"), 20))
    except Exception as error:
        check("the trial goes to its end", False, f"{type(error).__name__}: {error}")
    finally:
        ended = remote.run(f"cat '{server.folder}/ended' 2>/dev/null || true", required=False).strip()
        if ended:
            # What failed after that says nothing of the interface. Seen on version 1 of WSL.
            check("the server lives to the end of the trial", False, f"it {ended}")
            running = False
        if running:
            remote.run(f"touch '{server.folder}/say'", required=False)
            time.sleep(1)
            server.stop()
        remote.run(f"rm -rf '{server.folder}'", required=False)
        remote.close()
        shutil.rmtree(work, ignore_errors=True)
        show("== " + ("Everything passed" if trial.failures == 0 else f"{trial.failures} FAILED"))
    return 0 if trial.failures == 0 else 1


def processes(name):
    text = subprocess.run(["tasklist", "/fi", f"imagename eq {name}", "/fo", "csv", "/nh"], stdout=subprocess.PIPE,
                          stdin=subprocess.DEVNULL, creationflags=0x08000000).stdout.decode(errors="replace")
    return [int(number) for number in re.findall(rf'"{re.escape(name)}","(\d+)"', text, re.I)]


def ways_out_of_windows(options, address, variables):
    """A crash and Ctrl-Break, which only Windows has in this form."""
    import ctypes
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.restype = ctypes.c_void_p
    # No window that asks what to do about a crash; the programs started from here inherit it.
    kernel.SetErrorMode(3)
    crashed = Session(options, ["--nick", "Crasher", address], variables)
    crashed.see(lambda: "Crasher" in crashed.text() and "Witness" in crashed.text())
    for pid in processes(os.path.basename(options.wire)):
        handle = ctypes.c_void_p(kernel.OpenProcess(0x1F0FFF, False, pid))
        # A thread that starts nowhere: an exception like that of any crash.
        kernel.CreateRemoteThread(handle, None, ctypes.c_size_t(0), ctypes.c_void_p(16), None, 0, None)
        kernel.CloseHandle(handle)
    # STATUS_ACCESS_VIOLATION
    crashed.ended("a crash", -1073741819 if options.backend != "classic" else 0xC0000005, code_page=False)

    if options.backend == "classic":
        broken = Session(options, ["--nick", "Breaker", address], variables)
        broken.see(lambda: "Breaker" in broken.text() and "Witness" in broken.text())
        broken.terminal.interrupt(1)
        broken.ended("Ctrl-Break", 0)


def inside(options):
    """The part of the classic trial that runs in the window itself."""
    code = 1
    with open(options.report, "w", encoding="utf-8", buffering=1) as report:
        sys.stdout = sys.stderr = report
        try:
            code = run(options)
        finally:
            report.write(f"INSIDE {code}\n")
    return code


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--wire", required=True)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--backend", choices=("pty", "conpty", "classic"), default="conpty" if WINDOWS else "pty")
    parser.add_argument("--over", help="pty: the ssh command that runs wire on a Windows; --wire, --modes and --work are paths there")
    parser.add_argument("--modes", help="with --over: where console-modes.ps1 is")
    parser.add_argument("--work", help="with --over: a folder for what the trial writes")
    parser.add_argument("--report", help=argparse.SUPPRESS)
    parser.add_argument("command", nargs="+")
    options = parser.parse_args()
    if options.port == 4871 or options.host not in ("127.0.0.1", "localhost"):
        parser.error("the server of the trial is on this machine, and not on the port of real ones")
    if options.over is None:
        options.wire = os.path.abspath(options.wire)
    if options.report:
        return inside(options)
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    if options.backend != "classic":
        return run(options)

    # A window of its own, of the classic kind whatever the default of the machine is.
    report = os.path.join(tempfile.mkdtemp(prefix="wire-classic-"), "report.txt")
    arguments = [argument for argument in sys.argv[1:]]
    subprocess.Popen(["conhost.exe", sys.executable, "-I", os.path.abspath(__file__), "--report", report, *arguments],
                     creationflags=0x00000010).wait(900)
    with open(report, encoding="utf-8") as file:
        text = file.read()
    show(re.sub(r"INSIDE \d+\n", "", text))
    return 0 if "INSIDE 0" in text else 1


sys.exit(main())
