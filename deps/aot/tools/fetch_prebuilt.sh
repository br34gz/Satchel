#!/bin/bash
# [Satchel] Fetch the recorded speed-up code for this checkout's Linux engine.
#
# Recording needs an Apple silicon Mac. On an Intel Mac, or to save the fifteen
# minutes, download what GitHub's "Record speed-up code" job published for the
# same engine commit and put it where the app build links it from.
#
#   deps/aot/tools/fetch_prebuilt.sh
#
# Exits with an error, and leaves the build's empty stand-in alone, if nothing
# has been published for this engine yet.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
SHA="$(git -C "$REPO/deps/ish" rev-parse --short=12 HEAD)"
TAG="speedup-$SHA"
URL="https://github.com/br34gz/Satchel/releases/download/$TAG/libish_aot.a.zip"
TMP="$(mktemp -d)"

echo "Linux engine: $SHA"
echo "Fetching $URL"
if ! curl -fL --retry 3 -o "$TMP/libish_aot.a.zip" "$URL"; then
    echo "Nothing published for this engine yet. Run the 'Record speed-up code' job on GitHub first." >&2
    exit 1
fi
mkdir -p "$REPO/deps/aot-prebuilt" "$REPO/deps/libs"
unzip -o -q "$TMP/libish_aot.a.zip" -d "$REPO/deps/aot-prebuilt"
cp "$REPO/deps/aot-prebuilt/libish_aot.a" "$REPO/deps/libs/libish_aot.a"
ls -lh "$REPO/deps/libs/libish_aot.a"
[ -f "$REPO/deps/aot-prebuilt/summary.txt" ] && tail -3 "$REPO/deps/aot-prebuilt/summary.txt"
echo "Speed-up code installed. Build the app now."
