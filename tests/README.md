# Tests

`bash all.sh` tests the dictation program (`../spoon`) in about a minute, without touching your apps, your mic or the
installed copy. It runs every scenario twice: the way Hammerspoon ran it, and the way the app does (`AS_APP=1`).

- `scenarios.lua`: things a person does, and what should happen. Run by `run.lua` on a pretend Mac (`sim.lua`)
  that copies the quirks of macOS and Hammerspoon behind the bugs in 1.0. Found a new bug? Add it here first.
  After each one it also checks that nothing still in use has been let go of (Lua throws away what nobody keeps).
- `random.lua`: random key presses while numbered words are spoken, checking every word is typed once and in
  order. "rough" also breaks the mic. To trace one session: `runlua random.lua <this folder> <scratch> 42 42`.
- `breaks.py`: undoes each fix in turn and checks a scenario notices. `noticed.json` only remembers which one to try first.
- `mic_test.py`: the mic helper, fed a counting signal, checked to the exact sample.
- `long_test.py`, `cut.lua`: long recordings are cut in the pauses, and no sound is lost or doubled. Spoken by the Mac's own
  voices and turned into text by the real speech engine, so it's skipped if the app isn't installed or hasn't been opened yet.
- `runlua.m`: a bare Lua, to run all this with.

**The app's own tests** are in `../app/tests`. `bash ../app/tests/all.sh` builds it and runs them all in about three minutes:

- `parts.sh`: the steps of the first-time window, the download, moving to Applications, taking over from version 1, and a picture of
  every window in `../build/tests/pictures`. Look at those after changing how something looks.
- `whole.sh`: the whole app, opened 11 times, with real speech but pretend keys and permissions.
- `speak.sh`: real speech through the app's own functions and the program, without the windows.

What none of them can show: the real permissions, real keys, and typing into other apps. Try that by hand after `build.sh install`.
