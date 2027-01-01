#!/bin/bash
# Two ways to sign the app without macOS asking for a password at every file. Both make a folder that build.sh signs with.
#   signing.sh own <folder>     a signature of your own, made on the spot. Other Macs don't trust it, but on yours macOS remembers what
#                               you allowed the app from one build to the next. "build.sh install" does this by itself
#   signing.sh open <folder>    to give the app to others: a temporary copy of your "Developer ID Application" key (that takes a paid Apple
#                               Developer membership), for SIGNING=<folder> build.sh signed. macOS asks for your password, once for each
#                               key you have
#   signing.sh close <folder>   deletes either of them. Always do that after "open"
# Why a copy: the key in the login keychain asks at every single use, 14 times per build, and "Always Allow" isn't kept (macOS 26.7). The
# copy is in a keychain of its own in that folder, and only codesign may use it. Your key and your list of keychains stay as they are.
set -e; case "$1" in own|open|close) ;; *) sed -n 2,9p "$0"; exit 1;; esac
mkdir -p "${2:?a folder}"; F="$(cd "$2" && pwd)"; H="$F/home"; K="$H/Library/Keychains/signing.keychain-db"; P="$F/key.p12"; DONE=
FROM="${FROM:-$HOME/Library/Keychains/login.keychain-db}"; NAME="Developer ID Application"; umask 077
clear_up() { rm -f "${P:?}" "${F:?}"/chain-* "${F:?}"/own-*; }
away() { clear_up; rm -f "${F:?}/password"; [ ! -f "$K" ] || HOME="$H" security delete-keychain "$K" 2>/dev/null || true; rm -rf "${H:?}"; }
say() { printf "$@" | security -i >/dev/null 2>&1 || true; }      # through its input, so the password never shows in the list of programs
ready() { security find-identity -p codesigning "$K" | grep -q "\"$NAME"; }
if [ "$1" = close ]; then away; rmdir "$F" 2>/dev/null || true; echo "It's gone."; exit 0; fi

if [ "$1" = own ] && [ -f "$F/password" ]; then      # made before: only unlock it
  export HOME="$H"; NAME="Archer Dictation, built here"; say 'unlock-keychain -p %s "%s"\n' "$(cat "$F/password")" "$K"; ready && exit 0
  echo "Your own signature doesn't work any more. Delete $F and try again"; exit 1
fi
away; mkdir -p "$H/Library/Keychains" "$H/Library/Preferences"; trap 'clear_up; [ -n "$DONE" ] || away' EXIT; PW="$(/usr/bin/openssl rand -hex 24)"
if [ "$1" = own ]; then NAME="Archer Dictation, built here"
  printf '[req]\ndistinguished_name=who\nx509_extensions=what\nprompt=no\n[who]\nCN=%s\n[what]\nbasicConstraints=critical,CA:true\nkeyUsage=critical,digitalSignature,keyCertSign\nextendedKeyUsage=critical,codeSigning\n' "$NAME" > "$F/own-request"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$F/own-request" -keyout "$F/own-key" -out "$F/own-certificate" 2>/dev/null
  PW="$PW" /usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$F/own-key" -in "$F/own-certificate" -out "$P" -passout env:PW
else
  [ "$(security find-identity "$FROM" | sed -n '/Matching/,/identities found/p' | grep -c "\"$NAME: ")" = 1 ] || { echo "Expected one $NAME certificate with its key in $(basename "$FROM"). Nothing was copied"; exit 1; }
  say 'export -k "%s" -t identities -f pkcs12 -P %s -o "%s"\n' "$FROM" "$PW" "$P"
  [ -s "$P" ] || { echo "macOS didn't hand over the key (Deny, or nobody answered)"; exit 1; }
  # the certificate once more by itself, with Apple's that vouch for it: of two with the same key, macOS only takes in the last one from that file
  for c in "$NAME: " "Developer ID Certification Authority"; do security find-certificate -a -c "$c" -p "$FROM"; done | awk -v f="$F/chain-" '/BEGIN/ {n++} {print > (f n ".pem")}'
fi
export HOME="$H"
say 'create-keychain -p %s "%s"\nunlock-keychain -p %s "%s"\nset-keychain-settings "%s"\nlist-keychains -d user -s "%s"\ndefault-keychain -d user -s "%s"\n' "$PW" "$K" "$PW" "$K" "$K" "$K" "$K"
say 'import "%s" -k "%s" -f pkcs12 -P %s -T /usr/bin/codesign\nset-key-partition-list -S apple-tool:,apple: -s -k %s "%s"\n' "$P" "$K" "$PW" "$PW" "$K"
for c in "$F"/chain-*.pem; do [ ! -f "$c" ] || { /usr/bin/openssl x509 -in "$c" -outform DER -out "$c.cer"; security add-certificates -k "$K" "$c.cer" 2>/dev/null || true; }; done
ready || { echo "macOS wouldn't take the signature"; exit 1; }
DONE=1; if [ "$1" = own ]; then printf %s "$PW" > "$F/password"; echo "Made a signature of your own, in $F"; else echo "Ready to sign. Afterwards: signing.sh close $F"; fi      # of the copied key, nobody knows the password
