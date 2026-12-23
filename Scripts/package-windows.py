#!/usr/bin/env python3
"""Gathers in one folder what wire needs on a Windows without Swift. To be run on Windows.

    package-windows.py --arch x86_64|arm64 --build .build/release --out package

The libraries are those the program really loads: the import tables are read, from wire.exe on, and
each library is looked for in the runtime of Swift, then among the files Visual C++ lets programs carry
(its Redist folder), then in Windows itself, which is left where it is. Anything else is an error.
"""

import argparse
import glob
import hashlib
import os
import re
import shutil
import struct
import subprocess
import sys
import urllib.request

MACHINES = {"x86_64": 0x8664, "arm64": 0xAA64}

# Texts that no checkout holds, at the versions the runtime of Swift 6.2.4 is made of.
SWIFT = "https://raw.githubusercontent.com/swiftlang/{}/swift-6.2.4-RELEASE/{}"
TEXTS = [
    ("swift", SWIFT.format("swift", "LICENSE.txt"), "770af8291f708538d8ff885a0bbc4e045cd700531741c4f99528d435c14d7f55"),
    ("swift-corelibs-foundation, swift-corelibs-libdispatch", SWIFT.format("swift-corelibs-foundation", "LICENSE"),
     "0ca84095d1de77cad1a866ebbad28f8db98a0826c6055d92b0608c5baa1643e2"),
    ("swift-foundation, swift-foundation-icu", SWIFT.format("swift-foundation", "LICENSE.md"),
     "2245a990b635558be210fb3eb4f8a6f7a49aebc0fefbf5859146a65ddc7ddcf3"),
    ("ICU 74.1", "https://raw.githubusercontent.com/unicode-org/icu/release-74-1/LICENSE",
     "17510cf7a58b4879b887ec05a45d72cf1b73544dd9ec7e72f20110ed104229ee"),
    ("libxml2 2.11.5", "https://raw.githubusercontent.com/GNOME/libxml2/v2.11.5/Copyright",
     "c5c63674f8a83c4d2e385d96d1c670a03cb871ba2927755467017317878574bd"),
    ("BoringSSL", "https://raw.githubusercontent.com/google/boringssl/0226f30467f540a3f62ef48d453f93927da199b6/LICENSE",
     "827c8d8fc207c2392794eef9e00fe246f9f61fdcc132556c275be3dd8c3cd97f"),
]
# Libraries of the runtime of Swift the texts above cover. Another one needs its own first.
COVERED = re.compile(r"^(swift\w+|dispatch|BlocksRuntime|Foundation|FoundationEssentials|FoundationInternationalization|"
                     r"FoundationXML|_FoundationICU)\.dll$", re.I)

CHECKOUTS = [
    ("WiredSwift", "WiredSwift/LICENSE"),
    ("SocketSwift", "WiredSwift/Vendor/SocketSwift/LICENSE"),
    ("mlkem-native", "WiredSwift/Sources/CWiredPQ/vendor/mlkem-native/LICENSE"),
    ("mldsa-native", "WiredSwift/Sources/CWiredPQ/vendor/mldsa-native/LICENSE"),
    ("AEXML", "AEXML/LICENSE"),
    ("CryptoSwift", "CryptoSwift/LICENSE"),
    ("Queuer", "Queuer/LICENSE"),
    ("swift-crypto", "swift-crypto/LICENSE.txt"),
    ("swift-crypto (notice)", "swift-crypto/NOTICE.txt"),
]


def fail(message):
    print(f"package-windows: {message}", file=sys.stderr)
    sys.exit(1)


def imports(path, machine):
    """The libraries a PE file asks for, those it loads later included."""
    with open(path, "rb") as file:
        data = file.read()
    start = struct.unpack_from("<I", data, 0x3C)[0]
    if data[:2] != b"MZ" or data[start:start + 4] != b"PE\0\0":
        fail(f"{path} is not a program")
    found, sections, _, _, _, optional = struct.unpack_from("<HHIIIH", data, start + 4)
    if found != machine:
        fail(f"{path} is for another processor ({found:#x})")
    header = start + 24
    if struct.unpack_from("<H", data, header)[0] != 0x20B:
        fail(f"{path} is not a 64-bit program")
    table = [struct.unpack_from("<IIII", data, header + optional + 40 * i + 8) for i in range(sections)]

    def offset(address):
        for size, base, raw_size, raw in table:
            if base <= address < base + max(size, raw_size):
                return address - base + raw
        fail(f"{path}: an address leads nowhere")

    def text(address):
        begin = offset(address)
        return data[begin:data.index(b"\0", begin)].decode("ascii")

    names = []
    # Directory entries 1 and 13; size of a descriptor; where the name is in it.
    for entry, size, field in ((1, 20, 12), (13, 32, 4)):
        address = struct.unpack_from("<I", data, header + 112 + 8 * entry)[0]
        while address:
            name = struct.unpack_from("<I", data, offset(address) + field)[0]
            if name == 0:
                break
            names.append(text(name))
            address += size
    return names


def folder_index(folder):
    return {name.lower(): os.path.join(folder, name) for name in os.listdir(folder)}


def visual_c(arch):
    short = {"x86_64": "x64", "arm64": "arm64"}[arch]
    found = glob.glob(rf"C:\Program Files*\Microsoft Visual Studio\*\*\VC\Redist\MSVC\*\{short}\Microsoft.VC*.CRT")
    if not found:
        fail("the Redist folder of Visual C++ is not on this machine")

    def version(path):
        number = re.search(r"MSVC\\(\d[\d.]*)\\", path)
        return [int(part) for part in number.group(1).split(".")] if number else [0]
    return max(found, key=version)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--arch", choices=MACHINES, required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--out", required=True)
    options = parser.parse_args()

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    checkouts = os.path.join(root, ".build", "checkouts")
    machine = MACHINES[options.arch]
    swift = next((folder for folder in os.environ["PATH"].split(os.pathsep)
                  if os.path.isfile(os.path.join(folder, "swiftCore.dll"))), None)
    if swift is None:
        fail("the runtime of Swift is not in the path")
    runtime, redist = folder_index(swift), folder_index(visual_c(options.arch))
    system = folder_index(os.path.join(os.environ["SystemRoot"], "System32"))

    if os.path.exists(options.out):
        fail(f"{options.out} exists already")
    os.makedirs(os.path.join(options.out, "licenses"))

    program = os.path.join(options.build, "wire.exe")
    shutil.copy2(program, options.out)
    pending, seen, carried, left, problems = [("wire.exe", program)], set(), [], set(), []
    while pending:
        user, path = pending.pop()
        for name in imports(path, machine):
            key = name.lower()
            if key in seen:
                continue
            seen.add(key)
            if key in runtime and key not in redist:
                if not COVERED.match(name):
                    problems.append(f"{name}, asked for by {user}, has no licence text here")
                source, origin = runtime[key], "Swift"
            elif key in redist:
                source, origin = redist[key], "Visual C++"
            elif key.startswith(("api-ms-win-", "ext-ms-win-")) or key in system:
                if re.match(r"(vcruntime|msvcp|concrt|vccorlib|mfc|swift)", key):
                    problems.append(f"{name}, asked for by {user}, is not a part of Windows, though this machine has it")
                left.add(key)
                continue
            else:
                problems.append(f"{name}, asked for by {user}, is nowhere")
                continue
            shutil.copy2(source, options.out)
            carried.append((os.path.basename(source), origin, user))
            pending.append((name, source))

    if problems:
        fail("; ".join(problems))

    shutil.copy2(os.path.join(checkouts, "WiredSwift", "Sources", "WiredSwift", "Resources", "wired.xml"), options.out)
    shutil.copy2(os.path.join(root, "LICENSE"), options.out)

    def write(title, content):
        name = re.sub(r"[^\w.-]+", "-", title).strip("-")
        with open(os.path.join(options.out, "licenses", f"{name}.txt"), "wb") as file:
            file.write(content)

    for title, path in CHECKOUTS:
        with open(os.path.join(checkouts, *path.split("/")), "rb") as file:
            write(title, file.read())
    with open(os.path.join(checkouts, "WiredSwift", "Vendor", "Zlib", "include", "nioextras-zlib.h"), encoding="utf-8") as file:
        header = file.read()
    write("zlib (altered by SwiftNIO and Wired)", header[:header.index("*/") + 2].encode())
    for title, address, expected in TEXTS:
        content = urllib.request.urlopen(address, timeout=60).read()
        if hashlib.sha256(content).hexdigest() != expected:
            fail(f"{address} is not the expected text")
        write(title, content)

    commit = subprocess.run(["git", "-C", root, "rev-parse", "HEAD"], stdout=subprocess.PIPE, check=True).stdout.decode().strip()
    lines = [f"wire for Windows {options.arch}, a build for trials and not a release.", f"Commit {commit}", "",
             "Libraries beside the program, and which file asks for them first:"]
    lines += [f"  {name}  ({origin}; {user})" for name, origin, user in sorted(carried)]
    lines += ["", "The files of Visual C++ are Microsoft's, from its Redist folder, unchanged.",
              "Asked from Windows itself:", "  " + ", ".join(sorted(left))]
    with open(os.path.join(options.out, "BUILD.txt"), "w", encoding="utf-8", newline="\r\n") as file:
        file.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    total = sum(os.path.getsize(os.path.join(folder, name)) for folder, _, names in os.walk(options.out) for name in names)
    print(f"{total / 1e6:.1f} MB in {options.out}")


main()
