#!/usr/bin/env bash
#
# Installs the published packages of the server and of wire on a throwaway Debian or Ubuntu, as root,
# for Scripts/session-trial.py. The packages are checked against the digests written here.
#
# Read from standard input by the workflow for Windows: wsl -d trial -- bash -s < this file

set -euo pipefail

tag="v3.0-beta.25%2B51"
case "$(dpkg --print-architecture)" in
  amd64)
    server=f0718375414968dcdba7f6e1fadf27ae9e7dd5a0a74f865ed78a6a6e1aea2c69
    client=2f2d3eee70dab5c5a1849364030c3b632cdf63f1c19a755689763e66b04971c6 ;;
  arm64)
    server=0475eb63be1dc749a78743de6f3203949650fa00f37edad0fafa994ad1b81a20
    client=070b80270da4a66f1f4f49d15d7acb605d1df31559dd760577a0a84785f93559 ;;
  *) echo "No package for this processor" >&2; exit 1 ;;
esac
arch="$(dpkg --print-architecture)"

folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
export DEBIAN_FRONTEND=noninteractive
# Standard input is this script: nothing else may read it.
apt-get update -qq < /dev/null
apt-get install -y -qq --no-install-recommends ca-certificates curl < /dev/null > /dev/null
curl -fsSL --retry 3 -o "$folder/wired3.deb" "https://github.com/nark/WiredSwift/releases/download/$tag/wired3_3.0.beta25%2B51_$arch.deb" < /dev/null
curl -fsSL --retry 3 -o "$folder/wire.deb" "https://github.com/nark/wire3/releases/download/$tag/wire_3.0.beta.25%2B51_$arch.deb" < /dev/null
printf '%s  %s\n' "$server" "$folder/wired3.deb" "$client" "$folder/wire.deb" | sha256sum -c -
chmod 755 "$folder"
apt-get install -y -qq --no-install-recommends "$folder/wired3.deb" "$folder/wire.deb" < /dev/null > "$folder/log" 2>&1 || { tail -20 "$folder/log" >&2; exit 1; }
wired3 --version
wire --version
