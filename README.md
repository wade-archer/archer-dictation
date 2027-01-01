# Archer Dictation

Talk instead of type, in any app on your Mac. Hold **fn**, say it, let go, and your words are typed where the cursor is.
Tap **fn** for hands-free, and tap it again to finish. **Esc** cancels.

Your Mac does the listening itself. There's no account and no subscription, nothing you say is sent anywhere, and once it's set up it works
without internet. Fix a word it got wrong, and it learns that word for next time.

![The pill you see while you talk, the window that sets it up, and its settings](docs/archer-dictation.png)

## Use it

Download it from [archerworks.com.au](https://www.archerworks.com.au/marketplace/archer-dictation). It's free, and checked by Apple.
You need a Mac with Apple silicon (M1 or later) and macOS 15 or later.

## Change it, with your AI

You don't have to be a programmer. First install the app from the link above and set it up, because your own version uses its speech
engine and speech model. Then open your AI coding tool on your Mac (Claude Code, Codex, Cursor or another that can run commands) and tell it:

> Get the code from https://github.com/wade-archer/archer-dictation and read AGENTS.md first. I want this to be different: …
> Make the change, test it, and install it on this Mac.

The first time, macOS asks you to allow the microphone and Accessibility once more, because this version is signed by you and not by us.
After that it remembers.

Or do it by hand:

```bash
xcode-select --install       # once: Apple's free command line tools
git clone https://github.com/wade-archer/archer-dictation
cd archer-dictation
bash tests/all.sh            # does it still do what it should? About a minute
bash app/build.sh install    # builds it, puts it in Applications and opens it
```

To go back to ours, or to take a newer one, first run `bash app/build.sh undo` and then open the one you downloaded. Your words and settings
stay.

[AGENTS.md](AGENTS.md) explains how it's put together and where to change what.

## Licence

[MIT](LICENSE). Use it, change it, pass it on or sell what you make of it, as long as the licence text stays with it. It comes as it is,
without any guarantee. If you give your version to others, please give it a name and an icon of its own, so nobody takes it for ours.

It stands on the work of others: [whisper.cpp and ggml](https://github.com/ggml-org/whisper.cpp) (MIT) turn speech into text with OpenAI's
[Whisper](https://github.com/openai/whisper) model (MIT). Lua and its bridge to the Mac come from
[Hammerspoon](https://github.com/Hammerspoon/hammerspoon) (MIT), and LLVM's OpenMP (Apache 2.0) is in there too. Their licences are in
[licenses](licenses) and [app/licenses](app/licenses), and inside the app.
