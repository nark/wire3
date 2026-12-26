#!/usr/bin/env python3
"""Gathers in one folder what wire needs on a Windows without Swift. To be run on Windows.

    package-windows.py --arch x86_64|arm64 --build .build/release --out package
        [--zip dist] [--expect-version 3.0-beta.29 --expect-build 56]

With --zip, the folder is also packed as wire-VERSION-BUILD-windows-amd64|arm64.zip, with its SHA-256 sum beside it.
The version is the one wire.exe gives; another one than expected is an error.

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
import zipfile

MACHINES = {"x86_64": 0x8664, "arm64": 0xAA64}

# The names other packages of wire give to the processors.
PACKAGE_ARCHES = {"x86_64": "amd64", "arm64": "arm64"}

# THIRD_PARTY_LICENSES.txt says it all. These are the texts of the runtime of Swift 6.2.4 at the exact versions it is
# made of, which differ a little from those of the packages for Linux. To look at again with another version of Swift.
RUNTIME_LICENCES = os.path.join("Scripts", "licences", "windows")
# Libraries of the runtime of Swift the texts above cover. Another one needs its own first.
COVERED = re.compile(r"^(swift\w+|dispatch|BlocksRuntime|Foundation|FoundationEssentials|FoundationInternationalization|"
                     r"FoundationXML|_FoundationICU)\.dll$", re.I)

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


def pack(folder, destination, name):
    """One zip with one folder in it, and its sum in the form of sha256sum."""
    os.makedirs(destination, exist_ok=True)
    path = os.path.join(destination, f"{name}.zip")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for parent, _, names in sorted(os.walk(folder)):
            for file in sorted(names):
                source = os.path.join(parent, file)
                archive.write(source, f"{name}/{os.path.relpath(source, folder)}".replace(os.sep, "/"))
    with open(path, "rb") as file:
        digest = hashlib.sha256(file.read()).hexdigest()
    with open(f"{path}.sha256", "w", encoding="ascii", newline="\n") as file:
        file.write(f"{digest}  {name}.zip\n")
    print(f"{path}: {os.path.getsize(path) / 1e6:.1f} MB")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--arch", choices=MACHINES, required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--zip", metavar="FOLDER")
    parser.add_argument("--expect-version")
    parser.add_argument("--expect-build")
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

    program = os.path.join(options.build, "wire.exe")
    line = subprocess.run([program, "--version"], stdout=subprocess.PIPE, check=True).stdout.decode().strip()
    said = re.fullmatch(r"wire (\S+) \((\d+)\)", line)
    if not said:
        fail(f"wire.exe --version says {line!r}")
    version, build = said.groups()
    if options.expect_version not in (None, "", version) or options.expect_build not in (None, "", build):
        fail(f"wire.exe is {version} ({build}), not {options.expect_version} ({options.expect_build})")

    os.makedirs(options.out)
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
    for name in ("LICENSE", "NOTICE", "THIRD_PARTY_LICENSES.txt", "README.md", "CHANGELOG.md"):
        shutil.copy2(os.path.join(root, name), options.out)
    shutil.copytree(os.path.join(root, RUNTIME_LICENCES), os.path.join(options.out, "licenses"))

    commit = subprocess.run(["git", "-C", root, "rev-parse", "HEAD"], stdout=subprocess.PIPE, check=True).stdout.decode().strip()
    lines = [f"wire {version} ({build}) for Windows {options.arch}", f"Commit {commit}", "",
             "Libraries beside the program, and which file asks for them first:"]
    lines += [f"  {name}  ({origin}; {user})" for name, origin, user in sorted(carried)]
    lines += ["", "The files of Visual C++ are Microsoft's, from its Redist folder, unchanged.",
              "Asked from Windows itself:", "  " + ", ".join(sorted(left))]
    with open(os.path.join(options.out, "BUILD.txt"), "w", encoding="utf-8", newline="\r\n") as file:
        file.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    total = sum(os.path.getsize(os.path.join(folder, name)) for folder, _, names in os.walk(options.out) for name in names)
    print(f"{total / 1e6:.1f} MB in {options.out}")
    if options.zip:
        pack(options.out, options.zip, f"wire-{version}-{build}-windows-{PACKAGE_ARCHES[options.arch]}")


if __name__ == "__main__":
    main()
