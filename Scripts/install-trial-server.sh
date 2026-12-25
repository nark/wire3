#!/usr/bin/env bash
#
# Installs the published packages of the server and of wire on a throwaway Debian or Ubuntu, as root,
# for Scripts/session-trial.py. The packages are checked against the digests written here.
#
# Read from standard input by the workflow for Windows: wsl -d trial -- bash -s < this file

set -euo pipefail

tag="v3.0-beta.27%2B54"
case "$(dpkg --print-architecture)" in
  amd64)
    server=8fe6c6655513e7c0afb65f2279fdda4f2e922a098302c6c449e5634a6e78bf10
    client=d55793a72d3ea0eb5891c3b3739bc2eb5bbf99825968017a91b8e7fb0d72937b ;;
  arm64)
    server=a4b290ad6589b50106507d5b00580b5195cff12e0ae4c236988b155681014705
    client=fa491da77b52c420c6642cc1fe720f3b186a00d9ae0d9c32c4ce8f1a94e33c18 ;;
  *) echo "No package for this processor" >&2; exit 1 ;;
esac
arch="$(dpkg --print-architecture)"

folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
export DEBIAN_FRONTEND=noninteractive
# Standard input is this script: nothing else may read it.
apt-get update -qq < /dev/null
apt-get install -y -qq --no-install-recommends ca-certificates curl < /dev/null > /dev/null
curl -fsSL --retry 3 -o "$folder/wired3.deb" "https://github.com/nark/WiredSwift/releases/download/$tag/wired3_3.0.beta27%2B54_$arch.deb" < /dev/null
curl -fsSL --retry 3 -o "$folder/wire.deb" "https://github.com/nark/wire3/releases/download/$tag/wire_3.0.beta.27%2B54_$arch.deb" < /dev/null
printf '%s  %s\n' "$server" "$folder/wired3.deb" "$client" "$folder/wire.deb" | sha256sum -c -
chmod 755 "$folder"
apt-get install -y -qq --no-install-recommends "$folder/wired3.deb" "$folder/wire.deb" < /dev/null
wired3 --version
wire --version
