#!/bin/bash
# The iPad screenshots for the docs: PNGs of IPadScreenshotTests (build/screenshots, fetched) made JPEG of at most 1400 px on the Mac (sips) and put
# into docs/images/ipad/<prefix>-<name>.jpg – the address of a server is never in them (no settings, no sign-in).
#   scripts/ipad-shots.sh <folder of PNGs> <name> …     e.g. scripts/ipad-shots.sh build/screenshots ipad-01-photos-across-light (in ios/; the JPEGs go to ../../docs/images/ipad)
set -euo pipefail
cd "$(dirname "$0")/.."
prefix=matpaper folder=$1
shift 1
host=${MAC_HOST:-mac-mini}
remote=$(ssh "$host" 'mktemp -d')
(cd "$folder" && tar -cf - $(printf '%s.png ' "$@")) | ssh "$host" "cd $remote && tar -xf - && for f in *.png; do sips -Z 1400 -s format jpeg -s formatOptions 78 \"\$f\" --out \"\${f%.png}.jpg\" >/dev/null; done && tar -cf - *.jpg"  \
  | (mkdir -p ../docs/images/ipad && cd ../docs/images/ipad && tar -xf - && for f in ipad-*.jpg; do mv "$f" "$prefix-${f#ipad-}"; done)
ssh "$host" "rm -rf $remote"
ls -la ../docs/images/ipad | grep "$prefix-"
