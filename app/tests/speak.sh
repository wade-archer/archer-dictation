#!/bin/bash
# speak.sh [folder to work in] [parts]: the app's own layer by itself, and the whole program with real speech, all at once. Run ../build.sh
# first. Needs the speech model of the app you have installed, which it only reads. Pictures of the pill and the notes end up in learning.
H="$(cd "$(dirname "$0")" && pwd)"; W="${1:-$H/../../build/tests/speak}"; W="$(mkdir -p "$W" && cd "$W" && pwd)"; P="$H/../.."; V="$H/../vendor"; B="$HOME/Library/Application Support/Archer Dictation"; RUN="$W/archer-dictation-layer"
[ -x "$RUN" ] && [ -z "$(find "$H/run.m" "$H/../Sources" -name '*.[mh]' -newer "$RUN")" ] || clang -fobjc-arc -Wall -DTESTING -o "$RUN" "$H/run.m" "$H"/../Sources/hs_*.m -F "$V" -I "$V/LuaSkin.framework/Headers" -framework LuaSkin -framework Cocoa -framework Carbon -framework AVFoundation -Wl,-rpath,"$(cd "$V" && pwd)" -target arm64-apple-macos15.0 || exit 1
mkdir -p "$W/bin"; swiftc -O -D TESTING -target arm64-apple-macos15.0 -o "$W/bin/dictation-mic" "$P/src/dictation-mic.swift" || exit 1
[ -f "$B/models/ggml-large-v3-turbo-q5_0.bin" ] || { echo "This needs the speech model, which Archer Dictation downloads when you first open it"; exit 1; }
E="$(ls -d "$P"/build/app/*.app/Contents/Helpers 2>/dev/null | head -1)"; [ -n "$E" ] || { echo "First: build.sh"; exit 1; }; cp -R "$E/Transcriber.app" "$E/speech-check" "$W/bin/" || exit 1
PARTS="${2:-layer basics long learning}"
for part in $PARTS; do
  D="$W/$part"; rm -rf "${D:?}"; mkdir -p "$D/base/models"; ln -s "$B/models/ggml-large-v3-turbo-q5_0.bin" "$D/base/models/"
  if [ $part = layer ]; then set -- "$H/layer"; else set -- "$H/speak"; printf '{"keepReady": true, "history": false, "key": "fn", "log": true}' > "$D/base/settings.json"; fi
  ( HIDDEN=1 PLAY="$D/speak.wav" "$RUN" "$1" lua="$H/../Lua" program="$P/spoon/ArcherDictation.spoon" programs="$W/bin" base="$D/base" scratch="$D" part=$part name="Archer Dictation" > "$D/out.txt" 2>&1; echo $? > "$D/exit" ) &
done; wait
# what the tests found. The faults they cause on purpose aren't worth a fright, so those are left out
show() { awk '/^ERROR .*: expected fault$/ {skip = 1; next} skip && (/^stack traceback:/ || /^\t/) {next} {skip = 0; print}' "$1"; }
bash "$H/tidy.sh"; bad=0; for part in $PARTS; do echo "== $part"; show "$W/$part/out.txt"; [ -f "$W/$part/base/log.txt" ] && grep -E "ERROR|took too long" "$W/$part/base/log.txt" && bad=1; [ "$(cat "$W/$part/exit")" = 0 ] || bad=1; done; [ $bad = 0 ] && echo "All good" || echo "SOMETHING'S WRONG"; exit $bad
