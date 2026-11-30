#!/bin/sh
# Usage: scripts/build.sh <version>   e.g. scripts/build.sh 0.1.0
set -eu
V=${1:?usage: scripts/build.sh <version>}
cd "$(dirname "$0")/.."
prove -Ilib -It/lib t
sed -i "s#<version>[^<]*</version>#<version>$V</version>#" lib/Plugins/Music247e/install.xml
mkdir -p build
ZIP="build/Music247e-$V.zip"
rm -f "$ZIP"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -r lib/Plugins/Music247e "$STAGE/Music247e"
find "$STAGE" -name '.*' -not -path "$STAGE" -exec rm -rf {} + 2>/dev/null || true
(cd "$STAGE" && zip -qr -X "$OLDPWD/$ZIP" Music247e)
SHA=$(sha1sum "$ZIP" | cut -d' ' -f1)
URL="https://github.com/macsatcom/Lyrion_Yousee_Musik/releases/download/plugin-v$V/Music247e-$V.zip"
sed -i -e "s#\(<plugin name=\"Music247e\" version=\"\)[^\"]*#\1$V#" \
       -e "s#<url>[^<]*</url>#<url>$URL</url>#" \
       -e "s#<sha>[^<]*</sha>#<sha>$SHA</sha>#" repo.xml
echo "zip:  $ZIP"
echo "sha1: $SHA"
