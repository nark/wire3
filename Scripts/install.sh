#!/usr/bin/env bash
# install.sh — build wire and install it under a prefix.
#
# Usage: bash Scripts/install.sh [prefix]        (default prefix: /usr/local)
#
# Installs <prefix>/bin/wire and <prefix>/share/wire/wired.xml (the protocol
# description wire reads at start). Use sudo if the prefix needs it:
#   sudo bash Scripts/install.sh
# or install for yourself only:
#   bash Scripts/install.sh "$HOME/.local"

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PREFIX="${1:-/usr/local}"

cd "$ROOT_DIR"
swift build -c release --product wire
BIN_DIR="$(swift build -c release --show-bin-path)"
SPEC="$ROOT_DIR/.build/checkouts/WiredSwift/Sources/WiredSwift/Resources/wired.xml"

if [[ ! -f "$SPEC" ]]; then
    echo "error: $SPEC not found (run: swift package resolve)" >&2
    exit 1
fi

install -d "$PREFIX/bin" "$PREFIX/share/wire"
install -m 0755 "$BIN_DIR/wire" "$PREFIX/bin/wire"
install -m 0644 "$SPEC" "$PREFIX/share/wire/wired.xml"

echo "Installed $PREFIX/bin/wire and $PREFIX/share/wire/wired.xml"
"$PREFIX/bin/wire" --version
