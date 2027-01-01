#!/bin/bash
# The whole app, opened again and again: bash whole.sh [folder parts.sh has compiled into]. Run ../build.sh and parts.sh first.
# Needs the speech model of the app you have installed, which it only reads.
T="$(cd "$(dirname "$0")" && pwd)"; W="$(cd "${1:-$T/../../build/tests}" && pwd)"; C="$T/../../build/app/Archer Dictation.app/Contents"; M="ggml-large-v3-turbo-q5_0.bin"
[ -x "$W/archer-dictation-test" ] && [ -d "$C" ] || { echo "First: build.sh, then parts.sh"; exit 1; }
[ -f "$HOME/Library/Application Support/Archer Dictation/models/$M" ] || { echo "This needs the speech model, which Archer Dictation downloads when you first open it"; exit 1; }
H="$W/whole"; rm -rf "${W:?}/whole"; mkdir -p "$H/Helpers"; cp -R "$C/Resources/Lua" "$H/Lua"; cp -R "$C/Helpers/Transcriber.app" "$C/Helpers/speech-check" "$H/Helpers/"
( swiftc -O -D TESTING -target arm64-apple-macos15.0 -o "$H/Helpers/dictation-mic" "$T/../../src/dictation-mic.swift" ) &
( say -v Karen -o "$H/hello.aiff" "Let's meet for a coffee at nine." && afconvert -f WAVE -d LEI16@16000 -c 1 "$H/hello.aiff" "$H/hello.wav" ) & wait
keep() { echo '{"log": true}' > "$H/$1/Library/Application Support/Archer Dictation/settings.json"; }
home() { mkdir -p "$H/$1/Library/Application Support/Archer Dictation/models"; cp "$H/hello.wav" "$H/$1/"; [ -z "$2" ] || ln -s "$HOME/Library/Application Support/Archer Dictation/models/$M" "$H/$1/Library/Application Support/Archer Dictation/models/$M"; }
opened() { [ -z "$1" ] || { mkdir -p "$H/$1/Library/Application Support/Archer Dictation"; echo '{"keepReady": true}' > "$H/$1/Library/Application Support/Archer Dictation/settings.json"; echo '{"welcomed":true,"finished":true,"askedLogin":true}' > "$H/$1/saved.json"; }; }
go() { local home="$1" what="$2"; shift 2; HIDDEN=1 PLAY="$H/$home/speak.wav" "$W/archer-dictation-test" whole "$H/$home" "$H/Helpers" "$T" "$@" what="$what" 2>&1; local r=$?; [ $r = 0 ] || [ "$what$r" = killed137 ] || echo "  WRONG  $what ended with $r"
  sleep 1; pgrep -fl "$H/Helpers.*" | grep -q "$H/$home" && echo "  WRONG  $what: something of it is still running"; return 0; }
( home new; exec 3< <(python3 -I "$T/model_server.py" < <(sleep 60)); read -r port size sum <&3; go new halfway "http://127.0.0.1:$port/slow/" $size $sum; go new again "http://127.0.0.1:$port/plain/" $size $sum ) > "$H/1.txt" &
( home usual yes; keep usual; go usual first; go usual login ) > "$H/2.txt" &
( home later yes; opened later; go later late; go later revoked ) > "$H/3.txt" &
( home early; exec 3< <(python3 -I "$T/model_server.py" < <(sleep 60)); read -r port size sum <&3; go early early "http://127.0.0.1:$port/slow/" $size $sum; home fails; go fails fails "http://127.0.0.1:$port/gone/" $size $sum ) > "$H/5.txt" &
( home off yes; opened off; go off off ) > "$H/6.txt" &
( home other yes; opened other; go other killed; home none; opened none; go none lost ) > "$H/4.txt" 2>/dev/null & wait      # one of these is killed on purpose
cat "$H"/[1-6].txt; sleep 1; pgrep -fl "$H/Helpers" && echo "  WRONG  helpers are left running"
bash "$T/tidy.sh"; n="$(cat "$H"/[1-6].txt | grep -c "right, 0 wrong")"; if cat "$H"/[1-6].txt | grep -q WRONG || [ "$n" != 11 ]; then echo "SOMETHING'S WRONG ($n of 11)"; exit 1; fi; echo "All good"
