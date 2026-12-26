#!/usr/bin/env bash
# package-linux.sh — build wire for Linux and make the release packages.
#
# Usage: bash Scripts/package-linux.sh
#
# Meant for the swift:6.0-jammy container of the release workflow, with the
# packages file, dpkg-dev, rpm, liblz4-dev, libsqlite3-dev, libssl-dev and
# zlib1g-dev installed. Builds for the architecture it runs on. Root is not
# needed: run as any user, it makes the same packages (files owned by root,
# no group-writable folder).
#
# The packages carry the Swift runtime libraries. From the system they need
# the libraries of the Depends field below (and libxml2, of which the packages carry a
# spare copy), and glibc 2.35 or later because
# the runtime is the one of Ubuntu 22.04 (Ubuntu 22.04+, Debian 12+, Fedora 36+).
#
# Optional environment variables:
#   WIRE_MARKETING_VERSION  expected version      (default: read from the binary)
#   WIRE_BUILD_NUMBER       expected build number (default: read from the binary)
#   WIRE_MAINTAINER         Debian maintainer field
#   WIRE_DEPENDS            Debian depends field
#   WIRE_RPM_ENABLE         build the RPM package (1/0, default 1; needs rpmbuild)
#   WIRE_RPM_RELEASE        RPM release number (default 1)
#   WIRE_BUILD_JOBS         number of parallel build jobs (default: chosen by swift)
#
# Output, in dist/:
#   wire-<version>+<build>-linux-<arch>.tar.gz    bin/wire, lib/wire, share/wire
#   wire_<version>+<build>_<arch>.deb             /usr/bin/wire, /usr/lib/wire, /usr/share/wire
#   wire-<version>+<build>-<release>.<arch>.rpm   the same files
#
# In the package names a pre-release version is written with a tilde
# (3.0~beta.25+1) so that it sorts before the final 3.0 for dpkg and rpm.

set -euo pipefail
# The same modes whoever runs the script: a umask of 002 would make the folders of
# the packages writable by their group.
umask 022

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAINTAINER="${WIRE_MAINTAINER:-Wired Team <team@example.com>}"
# What ldd shows beside the libraries shipped in the package: SQLite and the TLS
# library are compiled in, and nothing uses libcurl.
DEPENDS="${WIRE_DEPENDS:-libc6 (>= 2.35), libgcc-s1, libstdc++6, liblz4-1, zlib1g}"
RPM_ENABLE="${WIRE_RPM_ENABLE:-1}"
RPM_RELEASE="${WIRE_RPM_RELEASE:-1}"

case "$(uname -m)" in
    x86_64)        DEB_ARCH=amd64; RPM_ARCH=x86_64;  FILE_ARCH_TOKEN=x86-64 ;;
    aarch64|arm64) DEB_ARCH=arm64; RPM_ARCH=aarch64; FILE_ARCH_TOKEN=aarch64 ;;
    *) echo "error: unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac

if [[ "$RPM_ENABLE" == "1" ]] && ! command -v rpmbuild >/dev/null 2>&1; then
    echo "error: rpmbuild is not installed; install the rpm package or set WIRE_RPM_ENABLE=0" >&2
    exit 1
fi

cd "$ROOT_DIR"

# ── Build ─────────────────────────────────────────────────────────────
BUILD_FLAGS=(-c release --product wire -Xswiftc -DGRDBCUSTOMSQLITE)
if [[ -n "${WIRE_BUILD_JOBS:-}" ]]; then
    BUILD_FLAGS+=(-j "$WIRE_BUILD_JOBS")
fi
swift build "${BUILD_FLAGS[@]}"
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/wire"
SPEC_SOURCE="$ROOT_DIR/.build/checkouts/WiredSwift/Sources/WiredSwift/Resources/wired.xml"

file "$BIN_PATH"
file "$BIN_PATH" | grep -q "$FILE_ARCH_TOKEN"
test -f "$SPEC_SOURCE"

mapfile -t SWIFT_DEPS < <(ldd "$BIN_PATH" | awk '/=> \// {print $3}' | grep '/swift/' | sort -u)
if [[ ${#SWIFT_DEPS[@]} -eq 0 ]]; then
    echo "error: no Swift runtime library found in the ldd output" >&2
    ldd "$BIN_PATH" || true
    exit 1
fi

XML_LIB="$(ldd "$BIN_PATH" | awk '$1 == "libxml2.so.2" {print $3}')"
if [[ -z "$XML_LIB" ]]; then
    echo "error: libxml2.so.2 not found" >&2
    exit 1
fi
mapfile -t XML_LIBS < <(ldd "$XML_LIB" | awk '$1 ~ /^lib(icuuc|icudata|lzma)\.so/ {print $3}')

# The libraries for the program found under $1. The libxml2 of the system, which the system
# keeps up to date, is preferred; the copy of the package is for systems without a usable one.
FIND_LIBRARIES='for folder in /usr/lib/$(uname -m)-linux-gnu /usr/lib64 /usr/lib; do
    [ -e "$folder/libxml2.so.2" ] && found=1
done
[ -n "${found:-}" ] || libraries="$libraries:$libraries/compat"
export LD_LIBRARY_PATH="$libraries${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"'

# ── Version: what the binary says is what is packaged ─────────────────
VERSION_LINE="$("$BIN_PATH" --version)"                 # "wire 3.0-beta.25 (1)"
MARKETING="$(echo "$VERSION_LINE" | awk '{print $2}')"
BUILD="$(echo "$VERSION_LINE" | sed -E 's/.*\(([^)]*)\).*/\1/')"
if [[ -n "${WIRE_MARKETING_VERSION:-}" && "$WIRE_MARKETING_VERSION" != "$MARKETING" ]]; then
    echo "error: the binary says version $MARKETING, expected $WIRE_MARKETING_VERSION (update Sources/WireCore/Version.swift)" >&2
    exit 1
fi
if [[ -n "${WIRE_BUILD_NUMBER:-}" && "$WIRE_BUILD_NUMBER" != "$BUILD" ]]; then
    echo "error: the binary says build $BUILD, expected $WIRE_BUILD_NUMBER (update Sources/WireCore/Version.swift)" >&2
    exit 1
fi
FULL_VERSION="${MARKETING}+${BUILD}"
TILDE='~'
PACKAGE_VERSION="${MARKETING//-/$TILDE}+${BUILD}"

OUT_DIR="$ROOT_DIR/dist"
WORK_DIR="$ROOT_DIR/.tmp/package-$DEB_ARCH"
rm -rf "$WORK_DIR"
mkdir -p "$OUT_DIR" "$WORK_DIR"

# Lays the files out under a prefix: bin/wire starts lib/wire/wire-bin with the
# Swift runtime libraries shipped beside it.
stage() {
    local prefix="$1" launcher="$2"
    mkdir -p "$prefix/bin" "$prefix/lib/wire" "$prefix/share/wire"
    cp "$BIN_PATH" "$prefix/lib/wire/wire-bin"
    chmod 0755 "$prefix/lib/wire/wire-bin"
    cp "${SWIFT_DEPS[@]}" "$prefix/lib/wire/"
    chmod 0644 "$prefix/lib/wire/"*.so*
    # A spare libxml2, for systems that only have a later one (Ubuntu 26.04).
    mkdir -p "$prefix/lib/wire/compat"
    install -m 0644 "$XML_LIB" "${XML_LIBS[@]}" "$prefix/lib/wire/compat/"
    cp "$SPEC_SOURCE" "$prefix/share/wire/wired.xml"
    chmod 0644 "$prefix/share/wire/wired.xml"
    printf '%s\n' "$launcher" > "$prefix/bin/wire"
    chmod 0755 "$prefix/bin/wire"
}

# ── Archive ───────────────────────────────────────────────────────────
TAR_NAME="wire-${FULL_VERSION}-linux-${DEB_ARCH}"
TAR_STAGE="$WORK_DIR/$TAR_NAME"
stage "$TAR_STAGE" '#!/bin/sh
# Starts wire from wherever this archive was unpacked.
self="$0"
while [ -L "$self" ]; do
    target="$(readlink "$self")"
    case "$target" in
        /*) self="$target" ;;
        *) self="$(dirname "$self")/$target" ;;
    esac
done
here="$(cd "$(dirname "$self")/.." && pwd)"
libraries="$here/lib/wire"
'"$FIND_LIBRARIES"'
exec "$here/lib/wire/wire-bin" "$@"'
cp "$ROOT_DIR/README.md" "$ROOT_DIR/LICENSE" "$ROOT_DIR/NOTICE" "$ROOT_DIR/THIRD_PARTY_LICENSES.txt" "$ROOT_DIR/CHANGELOG.md" "$TAR_STAGE/"
"$TAR_STAGE/bin/wire" --version
tar -C "$WORK_DIR" -czf "$OUT_DIR/$TAR_NAME.tar.gz" "$TAR_NAME"

# ── Debian package ────────────────────────────────────────────────────
DEB_NAME="wire_${PACKAGE_VERSION}_${DEB_ARCH}.deb"
DEB_STAGE="$WORK_DIR/deb-stage"
SYSTEM_LAUNCHER='#!/bin/sh
libraries=/usr/lib/wire
'"$FIND_LIBRARIES"'
exec /usr/lib/wire/wire-bin "$@"'
stage "$DEB_STAGE/usr" "$SYSTEM_LAUNCHER"
mkdir -p "$DEB_STAGE/DEBIAN" "$DEB_STAGE/usr/share/doc/wire"
cp "$ROOT_DIR/README.md" "$ROOT_DIR/THIRD_PARTY_LICENSES.txt" "$ROOT_DIR/CHANGELOG.md" "$DEB_STAGE/usr/share/doc/wire/"
# copyright holds everything: it is the one file a system set up without documentation keeps.
{ cat "$ROOT_DIR/LICENSE"; echo; echo; cat "$ROOT_DIR/NOTICE"; echo; echo; cat "$ROOT_DIR/THIRD_PARTY_LICENSES.txt"; } > "$DEB_STAGE/usr/share/doc/wire/copyright"

printf '%s\n' \
    "Package: wire" \
    "Version: ${PACKAGE_VERSION}" \
    "Section: net" \
    "Priority: optional" \
    "Architecture: ${DEB_ARCH}" \
    "Maintainer: ${MAINTAINER}" \
    "Depends: ${DEPENDS}" \
    "Recommends: libxml2" \
    "Homepage: https://github.com/nark/wire3" \
    "Description: terminal client for Wired 3 servers" \
    " wire is an interactive text-mode client for the Wired 3 protocol: public" \
    " chats, private messages, boards, files and transfers, with a batch mode" \
    " for scripts." \
    > "$DEB_STAGE/DEBIAN/control"

dpkg-deb --build --root-owner-group "$DEB_STAGE" "$OUT_DIR/$DEB_NAME"

VERIFY_DIR="$WORK_DIR/verify"
mkdir -p "$VERIFY_DIR"
dpkg-deb -x "$OUT_DIR/$DEB_NAME" "$VERIFY_DIR"
file "$VERIFY_DIR/usr/lib/wire/wire-bin" | grep -q "$FILE_ARCH_TOKEN"
test -x "$VERIFY_DIR/usr/bin/wire"
test -f "$VERIFY_DIR/usr/share/wire/wired.xml"
grep -q 'libxml2' "$VERIFY_DIR/usr/share/doc/wire/copyright"
# The extracted program must start with the libraries of the package alone.
LD_LIBRARY_PATH="$VERIFY_DIR/usr/lib/wire" "$VERIFY_DIR/usr/lib/wire/wire-bin" --version
if LD_LIBRARY_PATH="$VERIFY_DIR/usr/lib/wire" ldd "$VERIFY_DIR/usr/lib/wire/wire-bin" | grep -E '/swift/|not found'; then
    echo "error: the packaged program still needs a library that is not in the package" >&2
    exit 1
fi
if dpkg-deb --contents "$OUT_DIR/$DEB_NAME" | awk '$1 ~ /^.....w/ || $2 != "root/root"' | grep .; then
    echo "error: the package holds group-writable or non-root entries" >&2
    exit 1
fi

# ── RPM package ───────────────────────────────────────────────────────
if [[ "$RPM_ENABLE" == "1" ]]; then
    RPM_NAME="wire-${PACKAGE_VERSION}-${RPM_RELEASE}.${RPM_ARCH}.rpm"
    RPM_ROOT="$WORK_DIR/rpm-root"
    RPMBUILD_DIR="$WORK_DIR/rpmbuild"
    SPEC_PATH="$RPMBUILD_DIR/SPECS/wire.spec"

    mkdir -p "$RPM_ROOT" "$RPMBUILD_DIR/BUILD" "$RPMBUILD_DIR/RPMS" "$RPMBUILD_DIR/SRPMS" \
        "$RPMBUILD_DIR/SOURCES" "$RPMBUILD_DIR/SPECS"
    stage "$RPM_ROOT/usr" "$SYSTEM_LAUNCHER"
    mkdir -p "$RPM_ROOT/usr/share/licenses/wire"
    install -m 0644 "$ROOT_DIR/LICENSE" "$ROOT_DIR/NOTICE" "$ROOT_DIR/THIRD_PARTY_LICENSES.txt" "$RPM_ROOT/usr/share/licenses/wire/"
    tar -C "$RPM_ROOT" -czf "$RPMBUILD_DIR/SOURCES/rootfs.tar.gz" .

    # The libraries of the package are its own business: announced to the system, another
    # program could be told that it has a libxml2.
    OWN_LIBS="$(cd "$RPM_ROOT/usr/lib/wire" && find . -name '*.so*' -printf '%f\n' | sort -u | sed 's/\./\\\\./g; s/+/\\\\+/g' | paste -sd '|' -)"
    {
        echo '%global debug_package %{nil}'
        echo '%global _build_id_links none'
        echo '%global __provides_exclude_from ^/usr/lib/wire/.*$'
        echo '%global __requires_exclude_from ^/usr/lib/wire/compat/.*$'
        printf '%%global __requires_exclude ^(%s)[(]\n' "$OWN_LIBS"
        echo "Name:           wire"
        echo "Version:        ${PACKAGE_VERSION}"
        echo "Release:        ${RPM_RELEASE}"
        echo "Summary:        Terminal client for Wired 3 servers"
        echo "License:        BSD-2-Clause"
        echo "URL:            https://github.com/nark/wire3"
        echo "BuildArch:      ${RPM_ARCH}"
        echo "Source0:        rootfs.tar.gz"
        echo "Recommends:     libxml2.so.2()(64bit)"
        echo ""
        echo "%description"
        echo "wire is an interactive text-mode client for the Wired 3 protocol: public"
        echo "chats, private messages, boards, files and transfers, with a batch mode"
        echo "for scripts."
        echo ""
        echo "%prep"
        echo "%setup -q -c -T"
        echo "tar -xzf %{SOURCE0} -C ."
        echo ""
        echo "%build"
        echo ""
        echo "%install"
        echo "mkdir -p %{buildroot}"
        echo "cp -a . %{buildroot}/"
        echo ""
        echo "%files"
        echo "%license /usr/share/licenses/wire"
        echo "/usr/bin/wire"
        echo "/usr/lib/wire"
        echo "/usr/share/wire"
    } > "$SPEC_PATH"

    rpmbuild -bb "$SPEC_PATH" \
        --define "_topdir $RPMBUILD_DIR" \
        --define "dist %{nil}"
    cp "$RPMBUILD_DIR/RPMS/$RPM_ARCH/"*.rpm "$OUT_DIR/$RPM_NAME"
    file "$OUT_DIR/$RPM_NAME" | grep -Eq "${RPM_ARCH}|x86-64|RPM"
    grep -q '^/usr/share/licenses/wire/THIRD_PARTY_LICENSES.txt$' <<< "$(rpm -qp --licensefiles "$OUT_DIR/$RPM_NAME")"
    if rpm -qp --provides "$OUT_DIR/$RPM_NAME" | grep '\.so'; then
        echo "error: the RPM announces its private libraries" >&2
        exit 1
    fi
fi

ls -l "$OUT_DIR"
