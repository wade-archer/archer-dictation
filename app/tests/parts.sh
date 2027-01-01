#!/bin/bash
# Tests the app's own parts, all at the same time: bash parts.sh [folder to work in] [logic|download|pictures]
# Run ../build.sh first, for the icon. It works in ../../build/tests unless told otherwise, and its pictures of every window end up in there.
set -e
W="${1:-$(dirname "$0")/../../build/tests}"; ONLY="${2:-logic download pictures}"; mkdir -p "$W"; W="$(cd "$W" && pwd)"; cd "$(dirname "$0")/.."
T=(-target arm64-apple-macos15.0); H="$PWD/vendor/LuaSkin.framework/Headers"
newer() { [ ! -e "$1" ] || [ -n "$(find "${@:2}" -newer "$1" -type f | head -1)" ]; }     # only compile what has changed
for f in hs_core hs_input hs_draw hs_host; do newer "$W/$f.o" Sources/$f.m Sources/hs.h && clang -fobjc-arc "${T[@]}" -DTESTING -c "Sources/$f.m" -o "$W/$f.o" -I "$H" & done
if newer "$W/hammer" tests/parts.sh; then      # a stand-in for Hammerspoon that does nothing
  printf 'import AppKit\nlet a = NSApplication.shared\na.setActivationPolicy(.accessory)\nDispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }\na.run()\n' > "$W/hammer.swift"; swiftc -o "$W/hammer" "$W/hammer.swift" & fi
wait
if newer "$W/archer-dictation-test" Sources tests "$W"/hs_*.o; then
  mkdir -p "$W/m"; cp tests/parts.swift "$W/m/main.swift"
  swiftc -swift-version 5 "${T[@]}" -D TESTING -Onone -wmo -import-objc-header Sources/hs.h -Xcc -I"$H" -o "$W/archer-dictation-test" "$W/m/main.swift" tests/pictures.swift tests/whole.swift $(ls Sources/*.swift | grep -v main.swift) "$W"/hs_*.o -F vendor -framework LuaSkin -framework Cocoa -framework Carbon -framework AVFoundation -Xlinker -rpath -Xlinker "$PWD/vendor"
fi
echo "compiled after $SECONDS s"
rm -rf "${W:?}/logic" "${W:?}/download" "${W:?}/pictures"; mkdir -p "$W"/{logic,download,pictures}
P="$W/logic/Hammer.app/Contents"; mkdir -p "$P/MacOS"; cp "$W/hammer" "$P/MacOS/hammer"
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.archer.hammer</string><key>CFBundleExecutable</key><string>hammer</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' > "$P/Info.plist"; codesign -f -s - "$W/logic/Hammer.app" 2>/dev/null
ok=0; pids=()
for what in $ONLY; do case $what in
  logic) "$W/archer-dictation-test" logic "$W/logic" & ;;
  download) "$W/archer-dictation-test" download "$W/download" "$PWD/tests/model_server.py" & ;;
  pictures) for i in 0 1 2; do "$W/archer-dictation-test" pictures "$W/pictures" "$PWD/../build/app/Archer Dictation.app/Contents/Resources/AppIcon.icns" $i & pids+=($!); done; continue;;
esac; pids+=($!); done
for p in "${pids[@]}"; do wait $p || ok=1; done
bash tests/tidy.sh; [ $ok = 0 ] && echo "All good" || { echo "SOMETHING'S WRONG"; exit 1; }
