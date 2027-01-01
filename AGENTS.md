# Read this before you change anything

Written for an AI coding tool, and just as useful to a person. Whoever asked you may not be a programmer: run the steps yourself, and say in
plain words what only they can do.

## What it is

A Mac app that types what you say into whatever app you're in. It has two layers:

- **The dictation program** is Lua, in `spoon/ArcherDictation.spoon`. It decides everything that happens when you dictate.
- **The app around it** is in `app/`. `Sources/hs_*.m` (Objective-C) gives the Lua program keys, clipboard, timers and drawing, and
  `Sources/*.swift` (SwiftUI) are the windows.

It began as a plug-in for Hammerspoon, so the program calls functions named `hs.…`. In the app those are our own, in `app/Lua/hs.lua`. Only what
you find in there exists, not the rest of Hammerspoon.

From key to text:

1. The talk key goes down (`init.lua`). `mic.lua` tells the helper `src/dictation-mic.swift` to record. That one holds the last second of
   sound in memory, so the first word is never cut off.
2. The key comes up. `scribe.lua` has whisper.cpp turn the recording into text. `split.lua` first cuts long ones at their pauses, and
   `src/speech-check.swift` checks that someone really spoke when there are only a few words.
3. `learn.lua` puts in the corrections it has learned, and `paste.lua` types the text with ⌘V and puts your clipboard back.
4. For a minute `learn.lua` watches that text box. If you fix a word, `confirm.lua` shows a note and the fix is remembered.

`hud.lua` is the pill at the bottom of the screen, `icons.lua` the menu bar icon, `guide.lua` the note about what macOS still has to allow.

## Try a change

You need a Mac with Apple silicon, macOS 15 or later and Apple's command line tools (`xcode-select --install`, free). The speech engine and the
speech model come from the app that's installed, so it has to be installed and set up first:
https://www.archerworks.com.au/marketplace/archer-dictation

| Run | What it does | When |
|---|---|---|
| `bash tests/all.sh` | Every test of the dictation program, on a pretend Mac. About a minute, a few on a small Mac | After every change in `spoon/` or `src/` |
| `bash app/tests/all.sh` | Builds the app and tests its windows, the first-time setup and real speech. About three minutes | After a change in `app/`, and before you call it done |
| `bash app/build.sh install` | Builds it, puts it in Applications in place of the one there, and opens it | To try it for real |
| `bash app/build.sh undo` | Takes it out again, so the original can go back in. Words, settings and speech model stay | To go back |

The tests type nothing, don't listen, and leave the installed app alone.

`install` replaces the app on this Mac, so say that before you run it. The first time it makes a signature of its own in `.signature`, and macOS
then asks for the microphone and Accessibility again. Only the person can allow those: tell them the app's window shows them where. Keep
`.signature` and it's only that once. Never share that folder. If you run commands in a sandbox, `install` and `undo` have to run outside it.

## Where to change what

| To change | Look at |
|---|---|
| The text before it's typed: spoken commands such as "new line", no full stop at the end, lower case | `deliver` in `init.lua`, right after the corrections. The space after each dictation is added there too |
| The language | `"-l", "en"` in `scribe.lua`, for example `"de"`, or `"auto"`. See below |
| The talk key | `KEYS` in `init.lua`. See below |
| How long a tap is, when hands-free ends by itself, the longest recording | The numbers at the top of `init.lua` |
| The pill: size, colours, words | `SCALE`, `ACCENT` and `LABEL` in `hud.lua`. The tests look for the words in `LABEL` |
| The menu | `menuItems` in `init.lua` |
| Which fixes it learns, and which it ignores | `judge` in `learn.lua` |
| Which mic it uses | `src/dictation-mic.swift`. It prefers the Mac's own, so wireless headphones aren't kept busy |
| The windows, their colours, the app's icon | `app/Sources/SetupView.swift`, `SettingsView.swift`, `Look.swift`, `app/icon.swift` |
| The speech model | Address, size and checksum in `app/Sources/SpeechModel.swift`, and `scribe.model` in `init.lua` |

**Another language.** The speech model knows about a hundred. But `S.clean` in `scribe.lua` throws away text without any a to z or digits, so
Russian or Chinese needs a change there. `SOUNDS` and `MADE_UP` beside it are English, and `learn.lua` uses the English word list of macOS to tell
names from everyday words.

**Another talk key**, for example Right Command:

1. `KEYS` in `init.lua`: `rightCommand = { code = 54, mask = "deviceRightCommand", label = "Right Command" }`, and `keyItem("rightCommand")` in
   `menuItems`.
2. `rawFlagMasks` in `app/Lua/hs.lua`: `deviceRightCommand = n.rightCommandMask`.
3. `keyNumbers` at the end of `app/Sources/hs_input.m`: `@"rightCommandMask": @(NX_DEVICERCMDKEYMASK)`.
4. The list in `app/Sources/SettingsView.swift`, and `key` in `app/Sources/SetupView.swift`, which says its name.

It has to be a key that does nothing by itself, such as Command, Option or Control on one side. The tests only know how to press fn, so try this
one by hand.

**A new setting.** Its starting value goes in `settings` in `init.lua`, what changes with it in `choose`, and it's handed to the windows by
`obj.settings`. Then a switch in `menuItems` and in `SettingsView.swift`. Follow `history` through those two files, it's the simplest one.

**Something the program can't do yet**, such as playing a sound. Write the function in the `app/Sources/hs_*.m` it fits in and add it to the list at
the end of that file. Give it its name in `app/Lua/hs.lua`. Then make a pretend one in `tests/sim.lua`, or the tests can't run.

## What has to stay true

- **Nothing anyone says or types leaves the Mac.** The app promises that in its windows and on its website. If the person asks for something that
  does send text away, tell them so first, and change those sentences too.
- **Password boxes are never read** (`AXSecureTextField`).
- **What was said isn't kept**, except in the history if they've switched it on. It never goes into the log.
- **The clipboard comes back** the way it was.
- `words.txt`, `corrections.txt` and `history.txt` in `~/Library/Application Support/Archer Dictation` are the person's own. Don't open them
  without asking.

## Tests

`tests/scenarios.lua` reads like a list of things a person does. Add yours before you change the program, see it fail, then make it pass:

```lua
add("Tap for hands-free, tap again to finish", function(S)
  S.hold(0, 0.1); S.say(0.5, "hands free works fine", 4); S.run(3)   -- tap now, talk for 4 s half a second later, let 3 s pass
  S.hold(3, 0.1); S.run(8)                                           -- tap again in 3 s, let 8 s pass
  return wants(S, "hands free works fine")                           -- says what's wrong, or nothing if it's right
end)
```

What `S` can do is in `tests/sim.lua`. If you change on purpose how something works, change its scenario too. `tests/breaks.py` undoes every fix
once and checks that a scenario notices. If you've changed a line it undoes, it says so, and you update its entry. More in
[tests/README.md](tests/README.md).

## What has gone wrong before

- **The switch in System Settings is on, but nothing happens.** macOS ties what you've allowed to whoever signed the app. Signed by someone else,
  the old switch does nothing. `build.sh install` and `undo` clear it. By hand: `tccutil reset All au.com.archerworks.dictation`, then allow
  it again.
- **Two copies.** Both would answer the key. Don't open `build/app/Archer Dictation.app` yourself, use `install`.
- **The main thread.** Lua runs there, and so do the keys. Nothing may make it wait, so no `os.execute`, no `io.popen` and no long loops. Start
  programs with `hs.task`.
- **Timers that vanish.** Lua throws away what nothing refers to. Keep timers, key taps and tasks in a variable that lives on.
- **Whisper makes things up** when it's quiet: "Thank you.", or your own word list read back to you. That's what `speech-check`, `split.lua`,
  `MADE_UP` and `isHintEcho` are for.
- **fn opens emoji or Apple's own dictation.** That's a setting of macOS: Keyboard, "Press fn key to", Do Nothing. The app asks for it.
- **To see what it's doing**, put `"log": true` in `~/Library/Application Support/Archer Dictation/settings.json`, and quit the app and open it
  again. `log.txt` beside it has times and errors, never words.
- **A newer version from the website** takes the place of a changed one. Run `bash app/build.sh undo` before opening it, or the first thing in this
  list happens.

## Giving your version to others

The [licence](LICENSE) allows it, also for money. Its text has to stay with it, and the build puts it inside the app. Please give yours a name of
its own: replace `Archer Dictation` and `au.com.archerworks.dictation` everywhere in `app/`, `spoon/` and `tests/` (not in the licences), change
`app/icon.swift`, and then the "Made by" line in `SettingsView.swift`, `obj.homepage` in `init.lua` and the copyright line in `Info.plist`. With a
name and ID of its own it also lives beside the original without getting in its way, as long as only one of them is open.

Other Macs refuse an app that's only signed by you, until its owner allows it under Privacy & Security in System Settings. Without that it takes
a paid Apple Developer membership: `brew install whisper-cpp`, then `app/signing.sh` and `app/build.sh ship`. Both explain themselves at the top.
