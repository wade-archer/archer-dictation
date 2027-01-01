#!/bin/bash
# Runs every test, nearly all at the same time. Takes about a minute, or a few on a small Mac. Uses a pretend Mac, so it never types into your apps, opens
# the mic or touches the installed copy. Needs Apple's command line tools (xcode-select --install).
T="$(cd "$(dirname "$0")" && pwd)"; W="$(mktemp -d)"; trap 'rm -rf "${W:?}"' EXIT
L="$(cd "$T/../app/vendor" && pwd)"
clang -fobjc-arc -w -o "$W/runlua" "$T/runlua.m" -F "$L" -I "$L/LuaSkin.framework/Headers" -framework LuaSkin -framework Foundation -Wl,-rpath,"$L" || exit 1
job() { local name="$1"; shift; ( "$@" > "$W/$name.txt" 2>&1; echo $? > "$W/$name.exit" ) & }
job scenarios "$W/runlua" "$T/run.lua" "$T" "$W/s"
AS_APP=1 job app "$W/runlua" "$T/run.lua" "$T" "$W/a"
job random1 "$W/runlua" "$T/random.lua" "$T" "$W/r1" 1 60
job random2 "$W/runlua" "$T/random.lua" "$T" "$W/r2" 61 120
job rough1 "$W/runlua" "$T/random.lua" "$T" "$W/r3" 1 60 rough
job rough2 "$W/runlua" "$T/random.lua" "$T" "$W/r4" 61 120 rough
job breaks python3 "$T/breaks.py" "$W/runlua" "$W"
job long python3 "$T/long_test.py" "$W/runlua" "$W"
job helper swiftc -O -D TESTING -target arm64-apple-macos15.0 -o "$W/mic" "$T/../src/dictation-mic.swift"
wait
job mic python3 "$T/mic_test.py" "$W/mic" "$W"; wait      # by itself: it measures real time, which a busy Mac would spoil
for name in scenarios app random1 random2 rough1 rough2 breaks helper mic long; do echo "== $name"; grep -vE "^ok|^$" "$W/$name.txt"; done
bad=""; for name in random1 random2 rough1 rough2; do grep -qE "^([0-9]+) of \1 sessions" "$W/$name.txt" || bad=1; done
if [ -n "$bad" ] || cat "$W"/{scenarios,app,breaks,mic,long}.txt | grep -qE "FAIL|MISSED" || cat "$W"/*.exit | grep -qv '^0$'; then echo; echo "Something is wrong: see above."; exit 1; fi
echo; echo "All good."
