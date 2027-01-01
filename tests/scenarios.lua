-- What should happen, written as things a person does. Each one gets a fresh
-- pretend Mac (sim.lua) with dictation already running, and returns what went
-- wrong, or nothing if it went right.

local L = {}
local function add(name, fn, settings, before) table.insert(L, { name = name, run = fn, settings = settings, before = before }) end
local AS_APP = os.getenv("AS_APP") ~= nil          -- Archer Dictation.app runs the same program, with windows of its own
local function inApp(...) if AS_APP then add(...) end end
local function inHammerspoon(...) if not AS_APP then add(...) end end

local function wants(S, text)
  local got = S.everything():gsub("%s+", " "):gsub("%s+$", "")
  if got ~= text then return string.format("typed \"%s\" instead of \"%s\"", got, text) end
end
local function pillIs(S, want, when)
  local got = S.pill()
  if got ~= want then return string.format("%s the pill shows %s, not %s", when, tostring(got), tostring(want)) end
end
local function clip(S) return S.clip.items[1] and S.clip.items[1]["public.utf8-plain-text"] end
local RECORDING = { Listening = true, ["Hands-free"] = true, ["Tap to finish"] = true }

---------------------------------------------------------------- the basics

add("Hold, talk, let go", function(S)
  S.hold(0, 3); S.say(0.3, "open the project", 2.4)
  S.run(1.5); local p = pillIs(S, "Listening", "while talking"); S.run(6)
  return p or wants(S, "open the project") or pillIs(S, nil, "afterwards")
end)

add("Talking just before the key goes down isn't cut off", function(S)
  S.run(1); S.hold(0.4, 2); S.say(0, "right now please", 2); S.run(6)
  return wants(S, "right now please")
end)

add("Tap for hands-free, tap again to finish", function(S)
  S.hold(0, 0.1); S.say(0.5, "hands free works fine", 4); S.run(3)
  local p = not RECORDING[S.pill() or ""] and "the pill isn't showing" or nil
  S.hold(3, 0.1); S.run(8)
  return p or wants(S, "hands free works fine")
end)

add("Esc cancels", function(S)
  S.press(0); S.say(0.2, "never mind this", 2); S.type(2.5, 53); S.release(3); S.run(6)
  return wants(S, "") or pillIs(S, nil, "afterwards")
end)

add("fn with an arrow key does nothing", function(S)
  S.press(0); S.type(0.15, 123); S.release(0.4); S.run(4)
  return wants(S, "") or pillIs(S, nil, "afterwards")
end)

---------------------------------------------------------------- pressing at awkward moments

add("Pressing again while the last one is still transcribing", function(S)
  S.hold(0, 2); S.say(0.2, "first bit", 1.6)
  S.hold(2.6, 3); S.say(2.8, "second bit", 2.4)
  S.run(4); local p = pillIs(S, "Listening", "during the second one"); S.run(8)
  return p or wants(S, "first bit second bit")
end)

add("Pressing again straight after letting go", function(S)
  S.hold(0, 2); S.say(0.2, "first bit", 1.6)
  S.hold(2.1, 2); S.say(2.3, "second bit", 1.6); S.run(10)
  return wants(S, "first bit second bit")
end)

add("Pressing while the Done pill is fading out", function(S)
  S.hold(0, 2); S.say(0.2, "first bit", 1.6)
  local landed; local function look() if S.box.text ~= "" then landed = S.now else S.after(0.01, look, "world") end end
  S.after(2, look, "world"); S.run(3.5)
  S.hold(landed + 0.65 - S.now < 0 and 0 or landed + 0.65 - S.now, 3); S.say(0.4, "second bit", 2); S.run(1.6)
  local p = pillIs(S, "Listening", "during the second one"); S.run(8)
  return p or wants(S, "first bit second bit")
end)

add("Five quick ones in a row", function(S)
  local all = {}
  for i = 1, 5 do S.hold((i - 1) * 1.5, 1.2); S.say((i - 1) * 1.5 + 0.1, "number " .. i, 1.0); all[i] = "number " .. i end
  S.run(20)
  return wants(S, table.concat(all, " "))
end)

add("An accidental tap, then holding to talk", function(S)
  S.hold(0, 0.1); S.hold(2, 3); S.say(2.3, "this is important", 2.4); S.run(10)
  return wants(S, "this is important") or pillIs(S, nil, "afterwards")
end)

add("An accidental tap and nothing said", function(S)
  S.hold(0, 0.1); S.run(30)
  return pillIs(S, nil, "30 seconds later") or wants(S, "")
end)

add("Double tap to finish, then a new one straight away", function(S)
  S.hold(0, 0.1); S.say(0.4, "first bit", 2)
  S.hold(3, 0.08); S.hold(3.2, 0.08)
  S.run(5.2); S.hold(0, 4); S.say(0.2, "second bit", 3.4); S.run(12)
  local t = S.everything()
  if not t:find("first bit") then return "lost the first one" end
  if not t:find("second bit") then return "lost the second one" end
end)

add("Pressing a key by mistake well into a dictation", function(S)
  S.press(0); S.say(0.2, "keep all of this", 4); S.type(3, 0); S.release(4.4); S.run(8)
  return wants(S, "keep all of this")
end)

add("Cancelling, then starting again at once", function(S)
  S.press(0); S.say(0.2, "wrong", 0.8); S.type(1.2, 53); S.release(1.3)
  S.hold(1.5, 2); S.say(2.0, "right one", 1.2); S.run(8)
  return wants(S, "right one")
end)

---------------------------------------------------------------- Hammerspoon or macOS misbehaving

add("macOS loses the key coming up", function(S)
  S.press(0); S.say(0.3, "still works", 1.6); S.release(2.2, true); S.run(4)
  local p = RECORDING[S.pill() or ""] and "the pill is stuck on after letting go" or nil; S.run(4)
  return p or wants(S, "still works")
end)

add("Hammerspoon is busy for a moment as you press", function(S)
  S.after(-0.0, function() S.busy(0.85) end, "world"); S.hold(0.05, 0.75); S.say(0.1, "yes please", 0.6); S.run(8)
  return wants(S, "yes please")
end)

add("macOS loses the key going down while Hammerspoon is stuck", function(S)
  S.run(3); S.after(0, function() S.busy(2.2) end, "world"); S.press(0.5); S.say(2.6, "caught up", 1.6); S.release(4.6); S.run(10)
  return wants(S, "caught up")
end)

add("The speech engine takes 13 seconds and you keep going", function(S)
  S.whisper.stall = 13; S.hold(0, 2); S.say(0.2, "first bit", 1.6)
  S.hold(4, 3); S.say(4.2, "second bit", 2.4); S.run(6)
  local p = pillIs(S, "Listening", "during the second one"); S.run(3.5)
  p = p or pillIs(S, "Transcribing", "just after letting go"); S.run(2); p = p or pillIs(S, "Still working", "9 seconds in"); S.run(14.5)
  return p or wants(S, "first bit second bit") or pillIs(S, nil, "afterwards")
end)

add("The speech engine freezes", function(S)
  S.whisper.hang = 1; S.hold(0, 2); S.say(0.2, "not lost", 1.6); S.run(60)
  return wants(S, "not lost") or pillIs(S, nil, "a minute later")
end)

add("The speech engine fails once", function(S)
  S.whisper.fail = 1; S.hold(0, 2); S.say(0.2, "not lost", 1.6); S.run(10)
  return wants(S, "not lost")
end)

add("The speech engine is missing, then comes back", function(S)
  S.missing["whisper-cli"] = true; S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.run(10)
  local p = pillIs(S, nil, "afterwards") or (#S.alerts < 1 and "didn't say what was wrong" or nil)
  S.missing["whisper-cli"] = nil; S.hold(0, 2); S.say(0.2, "second bit", 1.6); S.run(10)
  return p or (not S.everything():find("second bit") and "never worked again" or nil)
end)

add("One unexpected error, then carrying on", function(S)
  local real, tripped = S.hs.alert.show, false
  local menu = S.menubar; local set = menu.setIcon
  local n = 0; menu.setIcon = function(...) n = n + 1; if n == 2 then tripped = true; error("made-up fault") end; return set(...) end
  S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.run(12); menu.setIcon = set
  S.hold(0, 2); S.say(0.2, "second bit", 1.6); S.run(10)
  S.hs.alert.show = real
  return (not tripped and "the test didn't cause a fault") or (not S.everything():find("second bit") and "never worked again") or pillIs(S, nil, "afterwards")
end)

add("An unexpected error as it starts on your words", function(S)
  local real, broke = S.hs.task.new, false
  S.hs.task.new = function(path, ...)
    if path:find("whisper", 1, true) and not broke then broke = true; error("made-up fault") end
    return real(path, ...)
  end
  S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.run(6)
  local p = pillIs(S, nil, "afterwards") or (#S.alerts < 1 and "didn't say something went wrong" or nil)
  S.hold(0, 2); S.say(0.2, "second bit", 1.6); S.run(6)
  p = p or wants(S, "second bit")
  for _, item in ipairs(S.menu()) do if (item.title or ""):find("Try Again") then item.fn() end end; S.run(6)
  return p or wants(S, "second bit first bit")
end)

add("The speech engine is made ready before you need it", function(S)
  local before = S.runs or 0; S.run(6)
  if before + (S.runs or 0) < 1 then return "not after starting" end
  local n = S.runs; S.wake(); S.run(10)
  return S.runs <= n and "not after the Mac woke up" or nil
end)

add("The mic helper freezes", function(S)
  S.mic.hung = true; S.after(1, function() S.mic.hung = false end, "world")
  S.hold(0, 4); S.say(2.6, "caught the rest", 1.2); S.run(10); S.mic.hung = false
  S.hold(3, 2); S.say(3.2, "works again", 1.6); S.run(12)
  return not S.everything():find("works again") and "never worked again" or pillIs(S, nil, "afterwards")
end)

add("The mic drops out part-way", function(S)
  S.press(0); S.say(0.2, "keep what you heard", 2); S.after(3, function() S.micDies(4) end, "world"); S.release(4.5); S.run(8)
  local p = wants(S, "keep what you heard") or (#S.alerts < 1 and "didn't say the mic dropped out" or nil)
  S.hold(3, 2); S.say(3.2, "works again", 1.6); S.run(10)
  return p or (not S.everything():find("works again") and "never worked again" or nil)
end)

add("Pressing right after the Mac wakes up", function(S)
  S.run(1); S.wake(); S.run(0.4); S.hold(0, 3); S.say(1.4, "good morning", 1.2); S.run(10)
  return wants(S, "good morning")
end)

---------------------------------------------------------------- your clipboard, and where the words go

add("Talking straight after the Mac wakes up, while the mic takes 3 seconds to open", function(S)
  local before = S.started["dictation-mic"]; S.mic.open = 3; S.wake()
  S.hold(0.5, 8); S.say(4, "still here", 2); S.run(3); local p = pillIs(S, "Starting mic", "while it's opening"); S.run(17)
  return p or wants(S, "still here") or S.started["dictation-mic"] ~= before + 1 and "it gave up on a mic that was still opening" or nil
end)

add("The Mac wakes up twice in a moment", function(S)
  S.wake(); S.run(1); S.wake(); S.clearUp(); S.run(10)
  if S.dropped[1] then return "let go of something still in use: " .. S.dropped[1] end
  S.hold(0, 2); S.say(0.2, "good morning", 1.6); S.run(8); return wants(S, "good morning")
end)

add("The clipboard is put back", function(S)
  S.hold(0, 2); S.say(0.2, "hello there", 1.6); S.run(10)
  return wants(S, "hello there") or (clip(S) ~= "MY CLIPBOARD" and "the clipboard holds " .. tostring(clip(S)) or nil)
end)

add("The clipboard is put back after several quick ones", function(S)
  for i = 0, 3 do S.hold(i * 1.4, 1.1); S.say(i * 1.4 + 0.1, "bit " .. i, 0.9) end; S.run(20)
  return clip(S) ~= "MY CLIPBOARD" and "the clipboard holds " .. tostring(clip(S)) or nil
end)

add("Three copied files are still three files", function(S)
  S.put({ { ["public.file-url"] = "file:///a" }, { ["public.file-url"] = "file:///b" }, { ["public.file-url"] = "file:///c" } })
  S.hold(0, 2); S.say(0.2, "hello there", 1.6); S.run(10)
  return wants(S, "hello there") or (#S.clip.items ~= 3 and "only " .. #S.clip.items .. " left" or nil)
end)

add("Something you copy right after dictating isn't overwritten", function(S)
  S.hold(0, 2); S.say(0.2, "hello there", 1.6)
  local function look() if S.box.text ~= "" then S.userCopies(0.05, "NEW COPY") else S.after(0.01, look, "world") end end
  S.after(2, look, "world"); S.run(10)
  return clip(S) ~= "NEW COPY" and "the clipboard holds " .. tostring(clip(S)) or nil
end)

add("A slow app still gets your words, not the old clipboard", function(S)
  S.box.delay = 1.1; S.hold(0, 2); S.say(0.2, "hello there", 1.6); S.run(12)
  return wants(S, "hello there") or (clip(S) ~= "MY CLIPBOARD" and "the clipboard holds " .. tostring(clip(S)) or nil)
end)

add("No text box selected: your words are kept", function(S)
  S.box.role = "AXGroup"; S.hold(0, 2); S.say(0.2, "do not lose this", 1.6); S.run(10)
  return (not (clip(S) or ""):find("do not lose this") and "the words are gone") or (#S.alerts < 1 and "didn't say so" or nil)
end)

add("A browser that only says what's on its page once it's asked", function(S)
  S.box.asleep = true; S.hold(0, 2); S.say(0.2, "the very first one", 1.6); S.run(8)
  return not S.logText():find("landed: true", 1, true) and "it couldn't read the box" or wants(S, "the very first one")
end)

add("A browser that's slow to work out which box you're in", function(S)
  S.box.vague = S.now + 4; S.hold(0, 2); S.say(0.2, "typed all the same", 1.6); S.run(10)
  if #S.alerts > 0 then return "it said: " .. S.alerts[1] end
  return not S.logText():find("landed: true", 1, true) and "it never saw the text arrive" or wants(S, "typed all the same")
end)

add("Firefox, just opened, can't say which box you're in", function(S)
  S.box.vague = 1e9; S.hold(0, 2); S.say(0.2, "typed all the same", 1.6); S.run(10)
  if not (S.alerts[1] or ""):find("if that didn't appear", 1, true) then return "it said: " .. (S.alerts[1] or "nothing") end
  return S.clip.items[1]["public.utf8-plain-text"] ~= "typed all the same " and "it isn't on the clipboard" or wants(S, "typed all the same")
end)

add("A page with nothing to type in, in a browser you've typed in before", function(S)
  S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.run(8); S.box.vague = 1e9; S.hold(0, 2); S.say(0.2, "second bit", 1.6); S.run(8)
  return not (S.alerts[1] or ""):find("nowhere to type", 1, true) and "it said: " .. (S.alerts[1] or "nothing") or nil
end)

add("You click in a box just after dictating into nothing", function(S)
  S.box.role = "AXGroup"; S.hold(0, 2); S.say(0.2, "do not lose this", 1.6)
  S.after(3.6, function() S.box.role, S.box.text = "AXTextArea", "something else" end, "world"); S.run(10)
  return #S.alerts == 0 and "it didn't say it had nowhere to type" or S.clip.items[1]["public.utf8-plain-text"]:find("do not lose this") == nil and "the words are gone" or nil
end)

add("An old web editor, where the whole page is the box", function(S)
  S.box.role, S.box.canSet = "AXWebArea", true; S.hold(0, 2); S.say(0.2, "typed on the page", 1.6); S.run(10)
  if #S.alerts > 0 then return "it said: " .. S.alerts[1] end
  return S.clip.items[1]["public.utf8-plain-text"] ~= "MY CLIPBOARD" and "your clipboard wasn't given back" or nil
end)

add("The Mac wakes up after you've dictated", function(S)
  S.hold(0, 2); S.say(0.2, "before the sleep", 1.6); S.run(10)
  S.clearUp(); local began = S.started["dictation-mic"]; S.wake(); S.run(3)
  if S.started["dictation-mic"] == began then return "the mic wasn't opened again" end
  S.hold(0, 2); S.say(0.2, "after the sleep", 1.6); S.run(10)
  return wants(S, "before the sleep after the sleep")
end)

add("Pressing Return straight after the words land", function(S)
  S.hold(0, 2); S.say(0.2, "send it", 1.6)
  local function look() if S.box.text ~= "" then S.type(0.1, 36) else S.after(0.01, look, "world") end end
  S.after(2, look, "world"); S.run(10)
  return wants(S, "send it") or (#S.alerts > 0 and "complained: " .. S.alerts[1] or nil) or (clip(S) ~= "MY CLIPBOARD" and "the clipboard holds " .. tostring(clip(S)) or nil)
end)

---------------------------------------------------------------- what gets typed

add("Silence types nothing", function(S)
  S.hold(0, 2); S.run(8)
  return wants(S, "") or pillIs(S, nil, "afterwards")
end)

add("Faint noise that comes out as \"Thank you.\" types nothing", function(S)
  S.noise = -44; S.whisper.silence = "Thank you."; S.hold(0, 2); S.run(8)
  return wants(S, "")
end)

add("Faint noise that comes out as a dot types nothing", function(S)
  S.noise = -44; S.whisper.silence = "."; S.hold(0, 2); S.run(8)
  return wants(S, "")
end)

add("Faint noise that comes out as your word list types nothing", function(S)
  S.noise = -44; S.whisper.silence = function(prompt) return prompt and prompt:match("([^%.,]+)%.?%s*$") or "" end
  S.hold(0, 2); S.run(8)
  return wants(S, "")
end)

add("A key click that comes out as \"Thank you.\" types nothing", function(S)
  S.whisper.silence = "Thank you."; S.hold(0, 1.2); S.click(0.01, -29); S.click(1.2, -31); S.run(6)
  return wants(S, "") or pillIs(S, nil, "afterwards")
end)

add("Really saying \"Thank you.\" types it", function(S)
  S.hold(0, 1.2); S.say(0.2, "Thank you.", 0.8, -37); S.run(6)
  return wants(S, "Thank you.")
end)

add("Short dictations still work without the speech check", function(S)
  S.missing["speech-check"] = true; S.hold(0, 1.2); S.say(0.2, "Next one", 0.8); S.run(6)
  return wants(S, "Next one")
end)

add("Real speech that first comes out as your word list is kept", function(S)
  S.whisper.says = function(text, prompt) if prompt then return prompt:match("([^%.,]+)%.?%s*$") end; return text end
  S.hold(0, 2); S.say(0.2, "find the receipts", 1.6); S.run(8)
  return wants(S, "find the receipts")
end)

add("Words in brackets are kept", function(S)
  S.whisper.says = function() return "[BLANK_AUDIO] Send the invoice (the second one) today. (keyboard clicking)" end
  S.hold(0, 2); S.say(0.2, "x", 1.6); S.run(8)
  return wants(S, "Send the invoice (the second one) today.")
end)

---------------------------------------------------------------- new in 1.1

local function menuItem(S, title)
  for _, item in ipairs(S.menu()) do if item.title:find(title, 1, true) then return item end end
end

add("The mic helper freezes for good before you press", function(S)
  S.freezeMic(); S.run(25)
  S.hold(0, 2); S.say(0.2, "no trouble at all", 1.6); S.run(8)
  return wants(S, "no trouble at all") or pillIs(S, nil, "afterwards")
end)

add("The mic helper freezes just as you press", function(S)
  S.freezeMic(); S.hold(0, 6); S.say(3, "most of it", 2.6); S.run(2.5)
  local p = pillIs(S, "Listening", "once a new one has opened"); S.run(12)
  return p or wants(S, "most of it") or pillIs(S, nil, "afterwards")
end)

add("Two quick ones while the mic helper is being replaced", function(S)
  S.freezeMic(); S.hold(0, 6); S.say(3, "one two three four five six seven eight", 3)
  S.hold(6.1, 2); S.say(6.4, "nine ten", 1.2); S.run(16)
  return wants(S, "one two three four five six seven eight nine ten")
end)

add("The mic helper freezes while you talk", function(S)
  S.press(0); S.say(0.2, "still in the file", 2); S.after(2.5, S.freezeMic, "world"); S.release(3); S.run(12)
  return wants(S, "still in the file") or (#S.alerts < 1 and "didn't say the mic dropped out" or nil) or pillIs(S, nil, "afterwards")
end)

add("The mic helper freezes part-way and you keep talking", function(S)
  S.press(0); S.say(0.2, "this much", 1.5); S.after(2, S.freezeMic, "world"); S.say(3, "not this", 5); S.release(9); S.run(8)
  local p = (#S.alerts < 1 and "didn't say so while you were still talking" or nil) or wants(S, "this much") or pillIs(S, nil, "once it knows")
  S.run(3); S.hold(0, 2); S.say(0.2, "works again", 1.6); S.run(6)
  return p or wants(S, "this much works again")
end)

add("The mic helper freezes part-way and macOS loses the key coming up", function(S)
  S.press(0); S.say(0.2, "this much", 1.5); S.after(2, S.freezeMic, "world"); S.release(2.5, true); S.run(12)
  local p = wants(S, "this much") or pillIs(S, nil, "afterwards")
  S.hold(0, 2); S.say(0.2, "works again", 1.6); S.run(6)
  return p or wants(S, "this much works again")
end)

add("Hammerspoon being held up isn't taken for a frozen mic", function(S)
  S.press(0); S.say(0.2, "one two three four five six", 9); S.after(2, function() S.busy(5) end, "world"); S.release(9.5); S.run(8)
  if #S.alerts > 0 then return "said the mic dropped out" end
  S.run(8); return wants(S, "one two three four five six")
end)

add("Cancelling and starting again while Hammerspoon is stuck", function(S)
  S.press(0); S.say(0.2, "wrong", 0.7); S.after(1.1, function() S.busy(0.9) end, "world"); S.type(1.2, 53); S.release(1.3)
  S.press(1.4); S.say(1.5, "right away", 1); S.release(3); S.run(8)
  return wants(S, "right away")
end)

add("macOS delivers the press half a second late", function(S)
  local pressed = math.floor(S.now * 1e9)
  S.press(0, true); S.after(0.5, function() S.post("flagsChanged", { code = 63, fn = true, stamp = pressed }) end, "world")
  S.say(0.2, "all in one piece", 2); S.release(2.4); S.run(8)
  return wants(S, "all in one piece") or (#S.takes > 1 and "it was split in two" or nil)
end)

add("macOS loses the whole press", function(S)
  S.press(0, true); S.say(0.6, "heard anyway", 1.4); S.release(2.4, true); S.run(8)
  return wants(S, "heard anyway") or pillIs(S, nil, "afterwards")
end)

add("macOS loses the key coming up just as a new mic helper opens", function(S)
  S.hold(0, 1.5); S.say(0.2, "first bit", 1.2); S.run(5); S.mic.open = 1.2; S.wake()
  S.press(0.2); S.say(0.4, "x", 0.2); S.release(1.4, true); S.run(8)
  return pillIs(S, nil, "afterwards")
end)

add("The key check never works on this keyboard", function(S)
  S.mic.noKeyCheck = true; S.hold(0, 3); S.say(0.2, "first bit", 1.6); S.hold(5, 0.1); S.say(5.3, "second bit", 2); S.hold(8, 0.1); S.run(14)
  return wants(S, "first bit second bit") or pillIs(S, nil, "afterwards")
end)

add("fn with an arrow key during hands-free doesn't end it", function(S)
  S.hold(0, 0.1); S.say(0.5, "part one", 1); S.press(2); S.type(2.1, 123); S.release(2.3); S.say(3, "part two", 1); S.run(4.5)
  local p = not RECORDING[S.pill() or ""] and "it ended" or nil
  S.hold(0, 0.1); S.run(6)
  return p or wants(S, "part one part two")
end)

add("Esc cancels hands-free", function(S)
  S.hold(0, 0.1); S.say(0.5, "scrap this", 1); S.type(2, 53); S.run(6)
  return wants(S, "") or pillIs(S, nil, "afterwards")
end)

add("Typing on during hands-free changes nothing", function(S)
  S.hold(0, 0.1); S.say(0.5, "part one", 1); for i = 0, 5 do S.type(1 + i * 0.3, 2) end; S.say(3, "part two", 1); S.hold(5, 0.1); S.run(10)
  return wants(S, "part one part two")
end)

add("Hands-free ends by itself after a long pause, and types what you said", function(S)
  S.hold(0, 0.1); S.say(0.5, "walked away", 2); S.run(29)
  local p = not RECORDING[S.pill() or ""] and "it ended too soon" or nil; S.run(12)
  return p or wants(S, "walked away") or pillIs(S, nil, "40 seconds later")
end)

add("An accidental tap in a noisy room still ends by itself", function(S)
  S.noise = -45; S.hold(0, 0.1); S.run(25)
  return pillIs(S, nil, "25 seconds later") or wants(S, "")
end)

add("An accidental tap while you use the mouse and keyboard ends by itself", function(S)
  S.whisper.silence = "Thank you."; S.hold(0, 0.1); for i = 1, 60 do S.click(2 + i * 0.31, -33) end; S.run(27)
  return pillIs(S, nil, "27 seconds later") or wants(S, "")
end)

add("Catching the talk key while typing doesn't start anything", function(S)
  S.type(0, 2, "d"); S.hold(0.1, 0.08); for i = 1, 8 do S.type(0.2 + i * 0.15, 2, "d") end; S.run(3)
  return pillIs(S, nil, "3 seconds later") or wants(S, "")
end)

add("A shortcut or Return straight after a tap doesn't end hands-free", function(S)
  S.hold(0, 0.1); S.type(0.6, 48, "\t", true); S.type(1.1, 36, "\r"); S.say(2, "still listening", 1.5); S.hold(4, 0.1); S.run(8)
  return wants(S, "still listening")
end)

add("Quiet talking in a noisy room isn't mistaken for silence", function(S)
  S.noise = -45; S.hold(0, 0.1); for i = 0, 19 do S.say(1 + i * 2, "w" .. i, 1, -36) end; S.run(41)
  local p = not RECORDING[S.pill() or ""] and "it ended while you were talking" or nil; S.hold(0.5, 0.1); S.run(8)
  return p or (not S.everything():find("w0 .*w19") and "typed " .. S.everything() or nil)
end)

add("A long hold isn't cut off by a pause", function(S)
  S.hold(0, 60); S.say(0.5, "before", 1); S.say(57, "after", 1); S.run(66)
  return wants(S, "before after")
end)

add("Mic only opens when you press: everything still works", function(S)
  S.hold(0, 3); S.say(1, "first bit", 1.6); S.run(0.2); local p = pillIs(S, "Starting mic", "at first"); S.run(0.6)
  p = p or pillIs(S, "Listening", "once it's open")
  S.hold(4, 0.1); S.say(5, "second bit", 1); S.hold(7, 0.1); S.run(14)
  return p or wants(S, "first bit second bit") or pillIs(S, nil, "afterwards")
end, { keepReady = false })

add("Right Option as the talk key", function(S)
  local function alt(t, down) S.after(t, function() S.keys.alt = down or nil; S.post("flagsChanged", { code = 61, alt = down, stamp = math.floor(S.now * 1e9) }) end, "world") end
  S.hold(0, 1); alt(2, true); S.say(2.2, "other key", 1.4); alt(4, false); S.run(9)
  return wants(S, "other key")
end, { key = "rightOption" })

add("A recording that failed can be tried again from the menu", function(S)
  S.whisper.fail = 2; S.hold(0, 2); S.say(0.2, "second time lucky", 1.6); S.run(8)
  local item = menuItem(S, "Try Again")
  if not item then return "nothing in the menu" end
  item.fn(); S.run(4)
  return wants(S, "second time lucky") or (menuItem(S, "Try Again") and "still offers to try again" or nil)
end)

add("The last dictation can be copied from the menu", function(S)
  S.hold(0, 2); S.say(0.2, "copy me", 1.6); S.run(8); menuItem(S, "Copy last").fn()
  return clip(S) ~= "copy me" and "the clipboard holds " .. tostring(clip(S)) or nil
end)

add("An unexpected error while pasting", function(S)
  S.box.broken = true; S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.run(8); S.box.broken = nil
  S.hold(0, 2); S.say(0.2, "second bit", 1.6); S.run(8)
  return wants(S, "first bit second bit")
end)

add("A password box is never read", function(S)
  S.box.subrole = "AXSecureTextField"; S.box.reads = 0; S.hold(0, 2); S.say(0.2, "hello", 1.6); S.run(8); S.type(0, 36); S.run(3)
  return S.box.reads > 0 and "it was read " .. S.box.reads .. " times" or nil
end)

add("An app that won't say what's in its box", function(S)
  S.box.readable = false; S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.hold(2.5, 2); S.say(2.7, "second bit", 1.6); S.run(12)
  return wants(S, "first bit second bit") or (clip(S) ~= "MY CLIPBOARD" and "the clipboard holds " .. tostring(clip(S)) or nil)
end)

add("What you say never reaches the log or the console", function(S)
  S.hold(0, 2); S.say(0.2, "confidential", 1.6); S.run(8)
  if S.logText():lower():find("confidential") then return "it's in the log" end
  for _, l in ipairs(S.log) do if l[2]:find("print:") and l[2]:find("confidential") then return "it's in the console" end end
  return (S.logText() == "") and "the log is empty" or nil
end)

add("Recordings are deleted once they've been typed", function(S)
  S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.press(4); S.type(5.5, 53); S.release(6); S.run(12)
  for name in S.hs.fs.dir(S.base) do if name:find("%.wav$") then return name .. " is still there" end end
end)

---------------------------------------------------------------- new in 1.1.1: the first time you open it

local function opened(S, page) for _, o in ipairs(S.opened) do if o:find(page, 1, true) then return true end end end
local function newMac(S) S.access, S.micState = false, "undecided" end

add("A new Mac: it asks for Accessibility, then the mic, and then works", function(S)
  if S.asked.access ~= 1 then return "asked for Accessibility " .. S.asked.access .. " times" end
  if S.asked.mic > 0 then return "asked for the mic at the same time" end
  if not (S.note() or S.guide() or ""):find("Accessibility") then return "nothing on screen says what to do" end
  if not S.closedPreferences then return "Hammerspoon's own window is left in the way" end
  if AS_APP and not (S.guide() or ""):find("Switch on Archer Dictation", 1, true) then return "the note says to switch on something else" end
  S.run(20); S.access = true; S.run(6)
  if S.relaunches ~= 1 then return "opened again " .. S.relaunches .. " times" end
  if S.asked.mic ~= 1 then return "asked for the mic " .. S.asked.mic .. " times" end
  S.run(5); S.micState = "allowed"; S.run(4)
  if not (S.alerts[#S.alerts] or ""):find("ready") then return "never said it was ready" end
  S.hold(0, 2); S.say(0.2, "my first dictation", 1.6); S.run(8)
  return wants(S, "my first dictation") or (S.guide() and "the note is still up" or nil)
end, nil, newMac)

add("Hammerspoon was already allowed, but not the mic", function(S)
  if S.asked.mic ~= 1 then return "asked for the mic " .. S.asked.mic .. " times" end
  S.micState = "allowed"; S.run(4); S.hold(0, 2); S.say(0.2, "hello there", 1.6); S.run(8)
  return wants(S, "hello there") or (S.relaunches > 0 and "opened again for nothing" or nil)
end, nil, function(S) S.micState = "undecided" end)

add("The mic was refused: pressing the key says so, and it works once it's allowed", function(S)
  S.run(200); if S.guide() then return "the note never goes away" end
  S.hold(0, 1); S.run(3)
  if not (S.guide() or ""):find("microphone") then return "pressing the key says nothing" end
  S.guideClick(); S.run(1); if not opened(S, "Privacy_Microphone") then return "clicking the note doesn't open the setting" end
  S.micState = "allowed"; S.run(3); S.hold(0, 2); S.say(0.2, "there we go", 1.6); S.run(8)
  return wants(S, "there we go")
end, nil, function(S) S.micState = "refused" end)

add("The mic is switched on in System Settings, and Hammerspoon hasn't heard", function(S)
  S.run(5); S.micState = "allowed in settings"; S.run(4)
  if S.guide() then return "the note is still up" end
  if menuItem(S, "Allow the microphone") then return "the menu still asks for it" end
  S.hold(0, 2); S.say(0, "all by itself", 1.7); S.run(8)
  return wants(S, "all by itself")
end, nil, function(S) S.micState = "refused" end)

add("Accessibility coming and going can't send it round in circles", function(S)
  for _ = 1, 6 do S.access = true; S.run(1.2); S.access = false; S.run(6); end
  return S.relaunches > 1 and "opened again " .. S.relaunches .. " times" or nil
end, nil, newMac)

add("Opening the menu just as the mic is allowed doesn't stop it getting ready", function(S)
  S.run(2.5); S.micState = "allowed"; S.menu(); S.run(4)
  if S.guide() then return "the note is still up" end
  S.hold(0, 2); S.say(0, "from the start", 1.7); S.run(8)
  return wants(S, "from the start")
end, nil, function(S) S.micState = "undecided" end)

add("A note nobody acts on goes away, and stops checking", function(S)
  S.run(200); if S.guide() then return "it's still up" end
  local n = S.started["sh"] or 0; S.run(60)
  return (S.started["sh"] or 0) > n and "it still checks the fn setting" or nil
end, nil, function(S) S.fnUsage = "2" end)

add("macOS 27 has another name for Accessibility: the note and the menu use it", function(S)
  if not (S.note() or S.guide() or ""):find("Device Control and Data Access", 1, true) then return "the note says something else" end
  return not menuItem(S, "Allow Device Control and Data Access") and "the menu says something else" or nil
end, nil, function(S) newMac(S); S.macOS = 27 end)

add("The menu opens the setting that's still needed", function(S)
  local item = menuItem(S, "Allow Accessibility"); if not item or item.disabled then return "nothing to click" end
  item.fn(); S.run(1); return not opened(S, "Privacy_Accessibility") and "it opened " .. table.concat(S.opened, ", ") or nil
end, nil, newMac)

inHammerspoon("fn still opens the emoji picker: it says so once, and the note goes when it's fixed", function(S)
  if not (S.guide() or ""):find("Do Nothing") then return "didn't say so" end
  if not opened(S, "Keyboard") then return "didn't open Keyboard settings" end
  if not menuItem(S, "Set fn to Do Nothing") then return "it isn't in the menu" end
  S.hold(0, 2); S.say(0.2, "works anyway", 1.6); S.run(8); local p = wants(S, "works anyway")
  S.fnUsage = "0"; S.run(5); if S.guide() then return "the note is still up" end
  S.menu(); S.run(1); if menuItem(S, "Set fn to Do Nothing") then return "it's still in the menu" end
  S.fnUsage = nil; S.hs.relaunch(); S.run(6)
  return p or (S.guide() and "said it twice" or nil)
end, nil, function(S) S.fnUsage = nil end)

add("A keyboard without the globe, never set: nothing is said about fn", function(S)
  return (S.guide() or menuItem(S, "Set fn to Do Nothing") or opened(S, "Keyboard")) and "it was" or nil
end, nil, function(S) S.fnUsage, S.globe = nil, false end)

add("With Right Option as the talk key, nothing is said about fn", function(S)
  return (S.guide() or menuItem(S, "Set fn to Do Nothing")) and "it was" or nil
end, { key = "rightOption" }, function(S) S.fnUsage = "2" end)

add("Restart dictation from the menu", function(S)
  menuItem(S, "Restart dictation").fn(); S.run(5); S.hold(0, 2); S.say(0.2, "back again", 1.6); S.run(8)
  return S.relaunches ~= 1 and "Hammerspoon wasn't opened again" or wants(S, "back again")
end)

---------------------------------------------------------------- new in 1.1.1: long dictations

local function numbered(from, to) local t = {}; for i = from, to do t[#t + 1] = "w" .. i end; return table.concat(t, " ") end

add("Talking for two minutes loses nothing", function(S)
  local at = 0.3
  for i = 0, 23 do S.say(at, numbered(i * 12 + 1, i * 12 + 12), 4.4); at = at + 5 end        -- a pause after every sentence
  S.hold(0, at + 0.2); S.run(at + 40)
  return wants(S, numbered(1, 288)) or pillIs(S, nil, "afterwards")
end)

add("Talking for 50 seconds without drawing breath loses nothing", function(S)
  S.hold(0, 50); S.say(0.3, numbered(1, 150), 49.4); S.run(65)
  return wants(S, numbered(1, 150))
end)

add("A long recording is cut at the pauses, not in the middle of a sentence", function(S)
  local at = 0.3
  for i = 0, 7 do S.say(at, "Start" .. i .. " b c d e f g h End" .. i, 6); at = at + 6.6 end
  local wrong; S.whisper.says = function(text) if not text:find("^Start") or not text:find("End%d$") then wrong = text end; return text end
  S.hold(0, at + 0.2); S.run(at + 20)
  return wrong and "it was given \"" .. wrong .. "\"" or wants(S, (("Start0 b c d e f g h End0 "):rep(8):gsub("%d", (function() local n = -1; return function() n = n + 1; return tostring(n // 2) end end)()):gsub(" $", "")))
end)

add("A long recording is cut inside the longest pauses, to the tenth of a second", function(S)
  local at, ends, base, wrong = 0.3, {}, S.now, nil
  for _ = 0, 7 do                                   -- two halves with a breath between them, then a pause
    S.say(at, "Start b c d", 3); S.say(at + 3.35, "e f g End", 3)
    at = at + 6.35; ends[#ends + 1] = at; at = at + 0.5
  end
  local pieces = {}
  S.whisper.heard = function(parts) if parts[1] then pieces[#pieces + 1] = { parts[1].from - base, parts[#parts].to - base } end end
  S.hold(0, at + 0.2); S.run(at + 20)
  if #pieces < 2 then return "it wasn't cut" end
  for i, p in ipairs(pieces) do
    for _, t in ipairs({ i > 1 and p[1], i < #pieces and p[2] }) do
      local inside = not t
      for _, e in ipairs(ends) do inside = inside or t > e + 0.08 and t < e + 0.42 end
      if not inside then wrong = string.format("piece %d was cut at %.2f s", i, t) end
    end
  end
  return wrong
end)

add("A long recording is cut where you stopped for longest", function(S)
  local base, second = S.now, nil
  S.say(0.3, "one two three four five six", 12); S.say(13.5, "Now the next part", 6)      -- a second's thought, then only breaths
  for i = 0, 2 do S.say(20 + i * 6.5, "and on it goes", 6) end
  S.whisper.heard = function(parts) second = second or parts[1] and parts[1].from - base > 5 and parts[1].from - base end
  S.hold(0, 40); S.run(60)
  return not (second and second > 12.3 and second < 13.5) and "the second piece began at " .. tostring(second) or nil
end)

add("Long silences in a long recording are left out, and quick to get through", function(S)
  S.hold(0, 0.1); S.say(0.5, "part one", 1); S.say(22, "part two", 1); S.say(45, "part three", 1); S.hold(70, 0.1)
  local runs = S.runs; S.run(85)
  return wants(S, "part one part two part three") or (S.runs - runs > 1 and "it took " .. S.runs - runs .. " goes" or nil)
end)

add("Quiet talking in a long recording isn't taken for silence", function(S)
  S.noise = -62; S.hold(0, 0.1); S.say(0.5, "loud start", 2); for i = 0, 9 do S.say(5 + i * 5, "soft" .. i, 4, -50) end; S.say(56, "loud end", 2); S.hold(60, 0.1); S.run(75)
  for i = 0, 9 do if not S.everything():find("soft" .. i) then return "lost soft" .. i .. ": " .. S.everything() end end
end)

add("A soft voice in a quiet room is typed", function(S)
  S.noise = -66; S.hold(0, 3); S.say(0.3, "speaking under my breath", 2.4, -53); S.run(8)
  return wants(S, "speaking under my breath")
end)

add("Faint noise that comes out as \"Thank you for watching.\" types nothing", function(S)
  S.noise = -44; S.whisper.silence = "Thank you for watching."; S.hold(0, 2); S.run(8)
  return wants(S, "")
end)

add("Faint noise that comes out as a sentence nobody said types nothing", function(S)
  S.noise = -46; S.whisper.silence = "I'm going to go to the next one."; S.hold(0, 2); S.run(8)
  return wants(S, "")
end)

add("A long recording leaves no files behind", function(S)
  S.hold(0, 45); S.say(0.3, numbered(1, 90), 44); S.run(60)
  for name in S.hs.fs.dir(S.base) do if name:find("%.wav$") then return name .. " is still there" end end
end)

add("A long recording that can't be done is kept whole, and can be tried again", function(S)
  S.hold(0, 45); S.say(0.3, numbered(1, 90), 44); S.whisper.fail = 2; S.run(60)
  local item = menuItem(S, "Try Again"); if not item then return "nothing in the menu" end
  item.fn(); S.run(10); return wants(S, numbered(1, 90))
end)

---------------------------------------------------------------- new in 1.1.1: other faults

add("Dictating while the engine is stuck getting ready", function(S)
  S.whisper.warmStall = 400; S.wake(); S.run(4); S.hold(0, 2); S.say(0.2, "not waiting for that", 1.6); S.run(18)
  return wants(S, "not waiting for that")
end)

add("Getting the engine ready can take a minute without being cut short", function(S)
  S.whisper.warmStall = 60; S.wake(); S.run(75)
  return S.logText():find("took too long") and "it was stopped part-way" or nil
end)

add("A keyboard without a V, such as Greek", function(S)
  S.hs.keycodes.map.v = nil; S.hold(0, 2); S.say(0.2, "still typed", 1.6); S.run(8)
  return wants(S, "still typed")
end)

add("An unexpected error pressing paste keeps your words, and doesn't block the next ones", function(S)
  S.box.cantPress = true; S.hold(0, 2); S.say(0.2, "first bit", 1.6); S.run(8); S.box.cantPress = nil
  local p = not (clip(S) or ""):find("first bit") and "the words are gone" or (#S.alerts < 1 and "didn't say so" or nil)
  S.hold(0, 2); S.say(0.2, "second bit", 1.6); S.run(8)
  return p or wants(S, "second bit")
end)

add("The mic sends nothing at all: it says so", function(S)
  S.noise = -140; S.hold(0, 2); S.run(6)
  return not (S.alerts[1] or ""):find("muted") and "it only said No speech" or wants(S, "")
end)

add("The lid is shut, then opened", function(S)
  S.run(600); local lines = select(2, S.logText():gsub("\n", ""))
  if lines > 20 then return "wrote " .. lines .. " lines to the log in ten minutes" end
  S.mic.none = false; S.run(3); S.hold(0, 2); S.say(0, "straight away", 1.8); S.run(8)
  return wants(S, "straight away") or (#S.takes > 0 and S.takes[1].to - S.takes[1].from < 2.5 and "the start wasn't kept" or nil)
end, nil, function(S) S.mic.none = true end)

add("The lid is shut and you use headphones", function(S)
  S.hold(0, 4); S.say(1.5, "through the headset", 2); S.press(6, true); S.say(7.5, "second one", 1); S.release(9, true); S.run(16)
  return wants(S, "through the headset second one") or pillIs(S, nil, "afterwards")
end, nil, function(S) S.mic.none, S.mic.ondemandWorks = true, true end)

add("There's no microphone at all", function(S)
  S.hold(0, 2); S.run(6)
  return not (S.alerts[#S.alerts] or ""):find("no microphone") and "didn't say so" or pillIs(S, nil, "afterwards")
end, nil, function(S) S.mic.none = true end)

add("Your words are marked so clipboard history apps leave them out", function(S)
  local seen; local write = S.hs.pasteboard.writeAllData
  S.hs.pasteboard.writeAllData = function(d) if (d["public.utf8-plain-text"] or ""):find("hello") then seen = d["org.nspasteboard.TransientType"] end; return write(d) end
  S.hold(0, 2); S.say(0.2, "hello there", 1.6); S.run(8)
  return not seen and "they aren't" or wants(S, "hello there")
end)

---------------------------------------------------------------- learning from your fixes

local FILE = "Library/Application Support/Archer Dictation/corrections.txt"

add("Fixing a name is learned, and used next time", function(S)
  S.hold(0, 2); S.say(0.2, "thank you kaitlin", 1.6); S.edit(5, "kaitlin", "Caitlin"); S.run(9)
  local p = not (S.note() or ""):find("Caitlin") and "no note came up" or nil; S.run(8)
  S.hold(0, 2); S.say(0.2, "ask kaitlin", 1.6); S.run(8)
  return p or (not S.box.text:find("ask Caitlin") and "typed " .. S.box.text or nil)
end)

add("A fix is still learned if you start dictating again straight after", function(S)
  S.hold(0, 2); S.say(0.2, "thank you kaitlin", 1.6); S.edit(4, "kaitlin", "Caitlin"); S.hold(4.6, 2); S.say(4.8, "next bit", 1.6); S.run(18)
  return not S.read(FILE):find("Caitlin") and "not learned" or nil
end)

add("Crossing a fix out stops it being learned", function(S)
  S.hold(0, 2); S.say(0.2, "thank you kaitlin", 1.6); S.edit(5, "kaitlin", "Caitlin"); S.run(9)
  local text, C = S.note(); if not text then return "no note came up" end
  for i, e in ipairs(C.els) do if e.trackMouseDown or e.trackMouseUp then C.mouse({}, "mouseDown", e.id or i, 0, 0); C.mouse({}, "mouseUp", e.id or i, 0, 0); break end end
  S.run(10)
  return S.read(FILE):find("Caitlin") and "learned anyway" or nil
end)

add("Changing a number or a day isn't learned", function(S)
  S.hold(0, 3); S.say(0.2, "lap 14 on Sunday", 2.4); S.edit(6, "14", "15"); S.edit(6.5, "Sunday", "Saturday"); S.run(20)
  return S.read(FILE) ~= "" and "learned: " .. S.read(FILE):match("[^\n]*\n?$") or nil
end)

add("Changing your mind about a word isn't learned", function(S)
  S.hold(0, 2); S.say(0.2, "they were standing there", 1.6); S.edit(5, "standing", "sitting"); S.run(18)
  return S.read(FILE):find("sitting") and "learned it" or nil
end)

---------------------------------------------------------------- in the app: what its windows ask for

local function clear(S) S.pasted, S.box.text = {}, "" end

inApp("The app's menu opens its own windows, and can quit", function(S)
  for title, page in pairs({ ["My words"] = "words", ["Corrections"] = "corrections", ["Settings"] = "general" }) do
    local item = menuItem(S, title); if not item then return "no " .. title end
    item.fn(); S.run(1); if S.page ~= page then return title .. " opened " .. tostring(S.page) end
  end
  if menuItem(S, "Edit ") then return "it still offers to edit the files" end
  menuItem(S, "Quit Archer Dictation").fn(); S.run(1); return S.quits ~= 1 and "didn't quit" or nil
end)

inApp("In the app nothing is said about fn, but it's in the menu", function(S)
  if S.guide() or opened(S, "Keyboard") then return "it was" end
  local item = menuItem(S, "Set fn to Do Nothing"); if not item then return "it isn't in the menu" end
  item.fn(); S.run(1); if not opened(S, "Keyboard") then return "it doesn't open the setting" end
  S.fnUsage = "0"; S.run(5); S.menu(); S.run(1); return menuItem(S, "Set fn to Do Nothing") and "it's still in the menu" or nil
end, nil, function(S) S.fnUsage = nil end)

inApp("Words from the settings window are listened for from the next dictation on", function(S)
  if S.spoon.words() ~= "Archer Works\nByron Bay\nFinal Cut Pro\n" then return "it shows " .. S.spoon.words() end
  local heard; S.whisper.says = function(text, prompt) heard = prompt or ""; return text end
  if not S.spoon.setWords("Quillon\nBlue Mountains") then return "it wasn't saved" end
  if S.spoon.words() ~= "Quillon\nBlue Mountains\n" then return "it came back as " .. S.spoon.words() end
  S.hold(0, 2); S.say(0.2, "hello there", 1.6); S.run(8)
  if not (heard:find("Quillon", 1, true) and heard:find("Blue Mountains", 1, true)) or heard:find("Byron", 1, true) then return "it listened for " .. heard end
  if heard:find("one per line", 1, true) then return "it listened for the explanation too" end
  S.spoon.setWords(""); return S.spoon.words() ~= "" and "emptying it left " .. S.spoon.words() or wants(S, "hello there")
end)

inApp("Corrections from the settings window are used, listed and forgotten", function(S)
  if not S.spoon.teach("  quillan ", "Quillon") or S.spoon.teach("same", "same") or S.spoon.teach("", "x") or S.spoon.teach("x", " ") then return "it takes the wrong things" end
  if not S.spoon.teach("archer words", "Archer Works") then return "two words weren't taken" end
  local list = S.spoon.corrections(); if #list ~= 2 or list[1].wrong ~= "quillan" or list[1].right ~= "Quillon" then return "the list has " .. #list end
  S.hold(0, 2); S.say(0.2, "archer words is great", 1.6); S.run(8); local p = wants(S, "Archer Works is great"); if p then return p end
  S.spoon.teach("archer words", "Archer Work"); if #S.spoon.corrections() ~= 2 then return "changing one adds another" end
  if not S.spoon.forget("Archer Words") or #S.spoon.corrections() ~= 1 then return "it wasn't forgotten" end
  clear(S); S.hold(0, 2); S.say(0.2, "archer words again", 1.6); S.run(8); return wants(S, "archer words again")
end)

inApp("Settings changed in the window work straight away, and are kept", function(S)
  S.spoon.set("key", "rightOption"); S.hold(0, 1.5); S.say(0.2, "the old key", 1.2); S.run(5); if S.everything() ~= "" then return "the old key still works" end
  S.spoon.set("key", "fn"); S.hold(0, 1.5); S.say(0.2, "and back", 1.2); S.run(6); local p = wants(S, "and back"); if p then return p end
  S.spoon.set("history", true); clear(S); S.hold(0, 1.5); S.say(0.2, "write it down", 1.2); S.run(6)
  if not S.read("Library/Application Support/Archer Dictation/history.txt"):find("write it down", 1, true) then return "no history" end
  S.spoon.set("keepReady", false); S.run(3); if S.spoon.status().mic ~= "" then return "the mic is still open" end
  local now = S.spoon.settings(); if now.keepReady ~= false or now.history ~= true or now.key ~= "fn" then return "the window would show something else" end
  local kept = S.json[S.base .. "/settings.json"]; return not (kept.keepReady == false and kept.history == true and kept.key == "fn") and "it isn't saved" or nil
end)

add("Changing the talk key in the middle of a dictation loses nothing", function(S)
  S.press(0); S.say(0.2, "still talking", 0.8); S.run(1.5); S.spoon.set("key", "rightOption"); S.run(1); S.release(0); S.run(8)
  local p = wants(S, "still talking"); if p then return p end
  if S.spoon.status().busy or S.pill() then return "it's stuck" end
  clear(S); S.spoon.set("key", "fn"); S.press(0); S.release(0.1); S.say(0.4, "hands free now", 1.2); S.run(2); S.spoon.set("key", "rightOption"); S.run(8)
  return wants(S, "hands free now") or (S.spoon.status().busy and "it's stuck, hands-free" or nil)
end)

inApp("What the setup window waits for: the engine, and your first words", function(S)
  local was = S.spoon.status(); if not (was.running and was.missing == "" and was.engineReady and was.typed == 0 and not was.busy and was.mic ~= "") then return "it isn't ready" end
  S.hold(0, 2); S.say(0.2, "look at me go", 1.6); S.run(1); if not S.spoon.status().busy then return "not busy while you talk" end
  S.run(8); local now = S.spoon.status(); return (now.typed ~= 1 or now.busy) and "it counted " .. now.typed or wants(S, "look at me go")
end)

return L
