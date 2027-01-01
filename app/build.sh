#!/bin/bash
# Builds Archer Dictation.app in ../build/app. Needs a Mac with Apple silicon, macOS 15 and Apple's command line tools (xcode-select --install).
#   build.sh install  builds it, puts it in Applications in place of the one there, and opens it. To try what you've changed
#   build.sh undo     takes it out again, so the one from the website can go back in. Your words, settings and speech model stay
#   build.sh          only builds it, for the tests
# To give it to others, with a paid Apple Developer membership ("Developer ID Application" certificate):
#   build.sh signed   signed with that certificate. First signing.sh open <folder>, then SIGNING=<folder> build.sh signed, then signing.sh close
#   build.sh send     uploads that one to Apple's check, waits for the yes, attaches it and zips it again. Needs no key, but Apple's
#                     sign-in, and macOS only lets anyone read that while the screen is unlocked
#   build.sh ship     signed and send in one go
#   build.sh finish   when Apple took too long to wait for: attaches its yes and zips it again. Needs neither key nor sign-in
#   build.sh check    what's still missing for that
# LOOP=1 makes a test version for a Mac without a microphone: it also takes a loopback sound device for one.
# The speech engine, whisper.cpp, comes out of the app you have installed. If you have none, or for a build for others, from Homebrew
# (brew install whisper-cpp).
set -e
cd "$(dirname "$0")"
HOW="${1:-try}"; KEY="${PROFILE:-archerworks}"; NAME="Archer Dictation"; ID=au.com.archerworks.dictation; OWN="$(cd .. && pwd)/.signature"
case "$HOW" in try|install|undo|signed|send|ship|finish|check) ;; *) sed -n 2,17p build.sh; exit 1;; esac
VERSION="${AS:-$(sed -n 's/^obj.version = "\(.*\)"/\1/p' ../spoon/ArcherDictation.spoon/init.lua)}"      # AS=2.0.1 is for trying an update
OUT="${OUT:-../build/app}"; APP="$OUT/$NAME.app"; C="$APP/Contents"; ME="$(security find-identity -v 2>/dev/null | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)"
ZIP="$OUT/$(tr 'A-Z ' 'a-z-' <<<"$NAME")-$VERSION-mac.zip"
zip_it() { rm -f "$ZIP"; ditto -c -k --norsrc --keepParent "$APP" "$ZIP"; shasum -a 256 "$ZIP" | cut -d' ' -f1 > "$ZIP.sha256"; echo "Zipped $(basename "$ZIP") ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"; }
finish() {      # Apple's yes is attached, so the app also opens on a Mac that's offline
  xcrun stapler staple "$APP" || { echo "NOT READY: Apple hasn't said yes to this build yet"; exit 1; }
  local said; said="$(spctl -a -vv "$APP" 2>&1 || true)"; echo "$said"; grep -q "source=Notarized Developer ID" <<<"$said" || { echo "NOT READY: macOS would still stop it"; exit 1; }
  zip_it; echo "READY"
}
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
signed_in() { xcrun notarytool history --keychain-profile $KEY >/dev/null 2>&1 && echo "ok       Apple's sign-in is saved" && return 0
  echo "MISSING  Apple's sign-in. If the screen is locked, it's only out of reach. If not, save it: xcrun notarytool store-credentials $KEY"; return 1; }
send() {
  [ ! -f "$OUT/TEST VERSION" ] || { echo "NOT SENT: that's a test version. The real one comes from build.sh signed"; exit 1; }
  [ -f "$ZIP" ] && codesign --verify --deep --strict "$APP" || { echo "NOT SENT: there's nothing signed in $OUT"; exit 1; }
  [ -z "$(find Sources Lua vendor licenses Info.plist icon.swift ../spoon ../src ../licenses ../LICENSE -type f -newer "$ZIP" | head -1)" ] || { echo "NOT SENT: the source has changed since that was built"; exit 1; }
  signed_in || exit 1
  xcrun notarytool submit "$ZIP" --keychain-profile $KEY --wait | tee "$T/apple.txt"
  grep -q "status: Accepted" "$T/apple.txt" || { xcrun notarytool log "$(sed -n 's/^ *id: //p' "$T/apple.txt" | head -1)" --keychain-profile $KEY; echo "NOT READY: no yes from Apple. If it's only slow, build.sh finish later"; exit 1; }
  finish
}
installed() { TO="/Applications/$NAME.app"; if [ -d "$HOME/Applications/$NAME.app" ] || { [ ! -d "$TO" ] && [ ! -w /Applications ]; }; then TO="$HOME/Applications/$NAME.app"; fi; [ -d "$TO" ]; }
close() {       # the one that's installed, after making sure macOS lets this program take it out
  rm -rf "${TO:?}.moved"; { mv "$TO" "$TO.moved" && mv "$TO.moved" "$TO"; } 2>/dev/null || { echo "macOS doesn't let this program change what's in Applications. Allow that in System Settings, Privacy & Security, App Management. Or drag $NAME from Applications to the Bin, and run this again"; exit 1; }
  if pkill -x "${NAME:0:16}"; then for _ in $(seq 50); do pgrep -x "${NAME:0:16}" >/dev/null || break; sleep 0.1; done; fi
}
forget() { tccutil reset All $ID >/dev/null || true; }      # what you allowed it in System Settings. Only works while it's still there
if [ "$HOW" = undo ]; then installed || { echo "$NAME isn't installed"; exit 0; }
  close; forget; mv "$TO" "$T/before.app"; echo "It's out. Your words, settings and speech model are still there. Now open the $NAME you downloaded, or download it again"; exit 0; fi
if [ "$HOW" = finish ]; then finish; exit 0; fi
if [ "$HOW" = send ]; then send; exit 0; fi
if [ "$HOW" = ship ] && [ -n "$LOOP" ]; then echo "The real one mustn't listen to a loopback"; exit 1; fi
if [ "$HOW" = signed ] || [ "$HOW" = ship ]; then
  KH="$SIGNING/home"; [ -n "$SIGNING" ] && [ -d "$KH" ] || { echo "First: signing.sh open <folder>, then SIGNING=<folder>. Otherwise macOS asks for your password 14 times"; exit 1; }
  ME="$(HOME="$KH" security find-identity -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: .*\)".*/\1/p' | head -1)"; [ -n "$ME" ] || { echo "MISSING  the copy of the key in $SIGNING"; exit 1; }
fi
if [ "$HOW" = ship ] || [ "$HOW" = check ]; then
  bad=0
  [ -n "$ME" ] && echo "ok       $ME" || { echo "MISSING  the certificate Developer ID Application"; bad=1; }
  security find-certificate -a -c "Developer ID Certification Authority" 2>/dev/null | grep -q labl || { echo "MISSING  Apple's certificate that vouches for it: Developer ID Certification Authority G2 (apple.com/certificateauthority)"; bad=1; }
  signed_in || bad=1
  [ "$HOW" = check ] && exit $bad; [ $bad = 0 ] || exit 1
fi
[ "$(uname -m)" = arm64 ] || { echo "This needs a Mac with Apple silicon"; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "First install Apple's command line tools: xcode-select --install"; exit 1; }
THEIRS=; for e in /Applications/*.app/Contents/Helpers/Transcriber.app/Contents/MacOS "$HOME"/Applications/*.app/Contents/Helpers/Transcriber.app/Contents/MacOS; do [ -n "$THEIRS" ] || [ ! -x "$e/whisper-cli" ] || THEIRS="$e"; done      # whatever name it has
if [ "$HOW" = signed ] || [ "$HOW" = ship ]; then THEIRS=; fi
[ -n "$THEIRS" ] || [ -x "$(brew --prefix whisper-cpp 2>/dev/null)/bin/whisper-cli" ] || { echo "The speech engine is missing. Install the app from archerworks.com.au/marketplace/archer-dictation, it's taken from there. Or: brew install whisper-cpp"; exit 1; }
[ "$HOW" != install ] || bash signing.sh own "$OWN"
rm -rf "${OUT:?}"; mkdir -p "$C/MacOS" "$C/Helpers/Transcriber.app/Contents/MacOS" "$C/Frameworks" "$C/Resources/Lua" "$C/Resources/Licences"

# 1. everything that's compiled, side by side
TARGET=(-target arm64-apple-macos15.0); H="$PWD/vendor/LuaSkin.framework/Headers"; pids=()
for f in hs_core hs_input hs_draw hs_host; do clang -fobjc-arc -O2 -Wall "${TARGET[@]}" -c "Sources/$f.m" -o "$T/$f.o" -I "$H" & pids+=($!); done
cp ../src/{dictation-mic,speech-check}.swift "$T/"
{ [ "$HOW" = signed ] || [ "$HOW" = ship ]; } && [ -z "$LOOP$AS" ] || touch "$OUT/TEST VERSION"
[ -n "$LOOP" ] && sed -i '' -e 's/  if !lidClosed() {/  if false {/' -e 's/let wired = \[/let wired = [kAudioDeviceTransportTypeVirtual, /' "$T/dictation-mic.swift"
for p in dictation-mic speech-check; do swiftc -O "${TARGET[@]}" -o "$C/Helpers/$p" "$T/$p.swift" & pids+=($!); done
{ swift icon.swift "$T/AppIcon.iconset" && iconutil -c icns -o "$C/Resources/AppIcon.icns" "$T/AppIcon.iconset"; } & pids+=($!)
for p in "${pids[@]}"; do wait "$p"; done
swiftc -O -wmo -swift-version 5 "${TARGET[@]}" -module-name ArcherDictation -import-objc-header Sources/hs.h -Xcc -I"$H" -o "$C/MacOS/$NAME" Sources/*.swift "$T"/hs_*.o \
  -F vendor -framework LuaSkin -framework Cocoa -framework Carbon -framework AVFoundation -Xlinker -rpath -Xlinker "@executable_path/../Frameworks"
strip -x "$C/MacOS/$NAME" "$C/Helpers/dictation-mic" "$C/Helpers/speech-check"

# 2. Lua, without the parts only a programmer needs, and the program
L="$C/Frameworks/LuaSkin.framework"
ditto --arch arm64 vendor/LuaSkin.framework "$L"
for part in Headers Modules PrivateHeaders Versions/A/Headers Versions/A/Modules Versions/A/PrivateHeaders Versions/A/_CodeSignature; do rm -rf "${L:?}/$part"; done
cp Lua/*.lua "$C/Resources/Lua/"; cp -R ../spoon/ArcherDictation.spoon "$C/Resources/Lua/program"
[ -z "$AS" ] || sed -i '' "s/^obj.version = .*/obj.version = \"$VERSION\"/" "$C/Resources/Lua/program/init.lua"
sed "s/VERSION/$VERSION/g" Info.plist > "$C/Info.plist"; printf 'APPL????' > "$C/PkgInfo"
cp ../licenses/* licenses/* "$C/Resources/Licences/"; cp ../LICENSE "$C/Resources/Licences/Archer Dictation.txt"

# 3. the speech engine, in a bundle of its own so macOS keeps its graphics code in a private cache
E="$C/Helpers/Transcriber.app"; B="$E/Contents/MacOS"
cat > "$E/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID.transcriber</string>
<key>CFBundleName</key><string>Transcriber</string>
<key>CFBundleExecutable</key><string>whisper-cli</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
if [ -n "$THEIRS" ]; then cp "$THEIRS"/* "$B/"; else
W="$(brew --prefix whisper-cpp)"; G="$(brew --prefix ggml)"; O="$(brew --prefix libomp)"
cp -L "$W/bin/whisper-cli" "$W/lib/libwhisper.1.dylib" "$G/lib/libggml.0.dylib" "$G/lib/libggml-base.0.dylib" "$O/lib/libomp.dylib" "$G"/libexec/*.so "$B/"
chmod u+w "$B"/*
for f in "$B"/*; do
  case "$f" in *.dylib) install_name_tool -id "@rpath/$(basename "$f")" "$f" 2>/dev/null;; esac
  otool -L "$f" | awk 'NR>1 {print $1}' | { grep -E '^(/opt/homebrew|@rpath)' || true; } | while read -r dep; do
    [ "$(basename "$dep")" = "$(basename "$f")" ] || install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$f" 2>/dev/null
  done
done
# It looks for its parts in Homebrew's folder before its own. On a Mac with Homebrew that finds copies signed by someone else,
# which macOS won't load into a signed app, and then it's slow or doesn't start. So point that at a folder that's always empty.
python3 -I - "$B" <<'PY'
import glob, re, sys
n = 0
for p in glob.glob(sys.argv[1] + "/*"):
    d = open(p, "rb").read()
    def away(m):
        global n; n += 1; new = b"/var/empty/archer-dictation"; assert len(m[0]) >= len(new); return new + b"-" * (len(m[0]) - len(new))
    e = re.sub(rb"/opt/homebrew/Cellar/ggml/[0-9._]+/libexec", away, d)
    if e != d: open(p, "wb").write(e)
if n == 0: sys.exit("The speech engine's own folder wasn't found in it. Has whisper.cpp changed?")
PY
fi
if otool -L "$B"/* "$C/MacOS/$NAME" "$C"/Helpers/{dictation-mic,speech-check} | grep -v ':$' | grep -q /opt/homebrew; then echo "Still linked to Homebrew"; exit 1; fi
find "$APP" -name ".DS_Store" -delete; xattr -cr "$APP"

# 4. signed from the inside out
RIGHTS=test.entitlements; ENGINE=(--entitlements test.entitlements)
if [ "$HOW" = ship ] || [ "$HOW" = signed ]; then sign() { HOME="$KH" codesign -f --timestamp --options runtime -s "$ME" "$@"; }; RIGHTS=app.entitlements; ENGINE=()
elif [ -f "$OWN/password" ]; then bash signing.sh own "$OWN"; ME="$(HOME="$OWN/home" security find-identity -p codesigning | awk '/"/ {print $2; exit}')"
  sign() { HOME="$OWN/home" codesign -f --timestamp=none --options runtime -s "$ME" "$@" 2>/dev/null; }
else sign() { codesign -f --options runtime -s - "$@" 2>/dev/null; }; fi      # by no one in particular: macOS forgets what it was allowed with every build
for f in "$B"/*.dylib "$B"/*.so; do sign "$f"; done
sign "${ENGINE[@]}" "$E"; sign "$C/Helpers/speech-check"; sign --entitlements $RIGHTS "$C/Helpers/dictation-mic"; sign "$L"; sign --entitlements $RIGHTS "$APP"
codesign --verify --deep --strict "$APP"
[ "$("$C/MacOS/$NAME" --check)" = "$VERSION" ] || { echo "NOT READY: it doesn't start"; exit 1; }
echo "Built $NAME $VERSION ($(du -sh "$APP" | cut -f1 | tr -d ' '))"

zip_it
if [ "$HOW" = ship ]; then send; fi
if [ "$HOW" = install ]; then AGAIN=; installed || mkdir -p "$(dirname "$TO")"
  rm -rf "${TO:?}.new"; ditto "$APP" "$TO.new"      # beside it first, so there's always one that's whole
  who() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p'; }
  if installed; then close
    # macOS keeps what you allowed for whoever signed the app. Signed by someone else, the old switches would look on and do nothing
    [ "$(who "$TO")" = "$(who "$APP")" ] || { AGAIN=1; forget; }
    mv "$TO" "$T/before.app"
  fi
  mv "$TO.new" "$TO"; open "$TO"; echo "Installed and opened: $TO"
  [ -z "$AGAIN" ] || echo "Its window now asks for the microphone and Accessibility again, because this one is signed by you. Only this once, not with every build."
fi
