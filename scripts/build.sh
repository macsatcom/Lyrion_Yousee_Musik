#!/bin/sh
# Usage: scripts/build.sh <version>   e.g. scripts/build.sh 0.1.0
# Writes only to build/; tracked files are never modified.
set -eu
V=${1:?usage: scripts/build.sh <version>}
cd "$(dirname "$0")/.."
prove -Ilib -It/lib t
ROOT=$PWD
mkdir -p build
ZIP="build/Music247e-$V.zip"
rm -f "$ZIP"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -r lib/Plugins/Music247e "$STAGE/Music247e"
find "$STAGE" -name '.*' -not -path "$STAGE" -exec rm -rf {} + 2>/dev/null || true
sed -i "s#<version>[^<]*</version>#<version>$V</version>#" "$STAGE/Music247e/install.xml"
grep -q "<version>$V</version>" "$STAGE/Music247e/install.xml" || { echo "staged install.xml version mismatch" >&2; exit 1; }
(cd "$STAGE" && zip -qr -X "$ROOT/$ZIP" Music247e)
SHA=$(sha1sum "$ZIP" | cut -d' ' -f1)
URL="https://github.com/macsatcom/Lyrion_Yousee_Musik/releases/download/plugin-v$V/Music247e-$V.zip"
sed -e "s#@VERSION@#$V#" -e "s#@URL@#$URL#" -e "s#@SHA1@#$SHA#" repo.xml.in > build/repo.xml
echo "zip:  $ZIP"
echo "repo: build/repo.xml"
echo "sha1: $SHA"
