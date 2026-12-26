#!/usr/bin/env bash
# package-macos.sh — build wire for macOS and make the release archive.
#
# Usage: bash Scripts/package-macos.sh
#
# Optional environment variables:
#   WIRE_MARKETING_VERSION  expected version      (default: read from the binary)
#   WIRE_BUILD_NUMBER       expected build number (default: read from the binary)
#   WIRE_ARCHS              architectures to build (default: "arm64 x86_64")
#   APPLE_SIGN_IDENTITY     codesign identity; without it the binary is ad-hoc signed
#
# Output: dist/wire-<version>+<build>-macos.tar.gz holding
#   bin/wire  share/wire/wired.xml  README.md  LICENSE  NOTICE  THIRD_PARTY_LICENSES.txt  CHANGELOG.md

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCHS="${WIRE_ARCHS:-arm64 x86_64}"
cd "$ROOT_DIR"

ARCH_FLAGS=()
for arch in $ARCHS; do ARCH_FLAGS+=(--arch "$arch"); done

swift build -c release --product wire "${ARCH_FLAGS[@]}"
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/wire"
SPEC="$ROOT_DIR/.build/checkouts/WiredSwift/Sources/WiredSwift/Resources/wired.xml"
test -x "$BIN_PATH"
test -f "$SPEC"

# The version is in the source: what the binary says is what is packaged.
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

NAME="wire-${MARKETING}+${BUILD}-macos"
STAGE="$ROOT_DIR/dist/$NAME"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/share/wire"
cp "$BIN_PATH" "$STAGE/bin/wire"
cp "$SPEC" "$STAGE/share/wire/wired.xml"
cp "$ROOT_DIR/README.md" "$ROOT_DIR/LICENSE" "$ROOT_DIR/NOTICE" "$ROOT_DIR/THIRD_PARTY_LICENSES.txt" "$ROOT_DIR/CHANGELOG.md" "$STAGE/"

if [[ -n "${APPLE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$APPLE_SIGN_IDENTITY" "$STAGE/bin/wire"
else
    codesign --force --sign - "$STAGE/bin/wire"
fi

file "$STAGE/bin/wire"
# The packaged layout must work on its own, away from the build directory.
"$STAGE/bin/wire" --version

tar -C "$ROOT_DIR/dist" -czf "$ROOT_DIR/dist/$NAME.tar.gz" "$NAME"
echo "Archive: $ROOT_DIR/dist/$NAME.tar.gz"
