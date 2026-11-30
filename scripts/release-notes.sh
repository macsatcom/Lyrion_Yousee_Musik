#!/bin/sh
# Usage: scripts/release-notes.sh <version>  - prints that version's CHANGELOG section
set -eu
V=${1:?usage: scripts/release-notes.sh <version>}
cd "$(dirname "$0")/.."
OUT=$(awk -v h="## $V" '$0==h{f=1;next} /^## /{f=0} f' CHANGELOG.md)
[ -n "$OUT" ] || { echo "no CHANGELOG section for $V" >&2; exit 1; }
printf '%s\n' "$OUT"
