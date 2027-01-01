#!/bin/bash
# Builds the app and runs all of its own tests, one after the other. About three minutes. Nothing shows on your screen, and the app you have
# installed isn't touched: the windows are drawn off-screen, and the keys, the permissions and the mic are pretend ones.
cd "$(dirname "$0")"; ok=0
for step in ../build.sh parts.sh whole.sh speak.sh; do echo "=== $step"; bash $step || { ok=1; echo "($step went wrong)"; [ $step != ../build.sh ] || break; }; done
echo; [ $ok = 0 ] && echo "The app's tests are all good." || echo "Something is wrong: see above."; exit $ok
