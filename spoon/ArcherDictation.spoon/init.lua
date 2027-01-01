--- === ArcherDictation ===
---
--- Hold a key, talk, let go: your words are typed into whatever app you're in.
--- Speech is turned into text on this Mac by whisper.cpp. Nothing is uploaded.
---
---   Hold the talk key  -> talk while held, the text appears when you let go
---   Tap the talk key   -> hands-free: keep talking, tap again to finish
---   Esc                -> cancel
---   Talk key + a key   -> ignored, so shortcuts like fn+arrows still work
---
--- What's in each file:
---   init.lua    the talk key, the line of recordings waiting to be typed, the menu
---   mic.lua     runs the dictation-mic helper, which records
---   scribe.lua  turns a recording into text (split.lua cuts up the long ones)
---   paste.lua   types it where the cursor is
---   learn.lua   learns from words you fix afterwards (confirm.lua is its note)
---   hud.lua     the pill at the bottom of the screen
---   guide.lua   the note about what macOS still needs you to allow

local obj = {}
obj.__index = obj
obj.name = "ArcherDictation"
obj.version = "2.0.0"
obj.author = "Archer Works <https://www.archerworks.com.au>"
obj.homepage = "https://www.archerworks.com.au/marketplace/archer-dictation"
obj.license = "MIT"

-- It runs in an app of its own, or in Hammerspoon as it did up to 1.1
local OWN_APP = hs.appName ~= nil
local APP = hs.appName or "Hammerspoon"
local AGAIN = OWN_APP and "Download the app again from archerworks.com.au." or "Run the installer again."

local DIR = hs.spoons.scriptPath()
local function part(name) return dofile(DIR .. name .. ".lua") end
local mic, scribe, paste, learn = part("mic"), part("scribe"), part("paste"), part("learn")
local hud, icons, guide = part("hud"), part("icons"), part("guide")

local BEFORE     = 0.6   -- seconds kept from before the key went down, if the mic was ready
local AFTER      = 0.3   -- seconds the mic helper keeps after you let go
local TAP_MAX    = 0.35  -- let go quicker than this = hands-free
local SHORTCUT   = 1.0   -- another key this soon after the talk key = a shortcut like fn+arrow
local QUIET_DB   = -58   -- loudest moment quieter than this = nothing was said
local DEAD_DB    = -90   -- and quieter than this = the mic sent nothing at all
local ABOVE_ROOM = 6     -- talking is at least this much louder than the room, in dB
local LASTING    = 3     -- and lasts this many readings (0.2 s), which a click doesn't
local STRAY      = 1.5   -- typing this soon after a tap = you didn't mean the tap
local NOTHING    = 15    -- hands-free ends by itself: seconds with nothing said at all
local PAUSE      = 30    --                            seconds since you last said something
local LONGEST    = 600   -- no recording runs longer than this
local WARM_EVERY = 7200  -- keep the speech engine quick to start
local ESC, RETURN, ENTER = 53, 36, 76

local KEYS = {
  fn          = { code = 63, mask = "secondaryFn", label = "fn" },
  rightOption = { code = 61, mask = "deviceRightAlternate", label = "Right Option" },
}

-- Where the program files, model and your word lists live.
obj.base = os.getenv("HOME") .. "/Library/Application Support/Archer Dictation"
obj.programs = nil    -- the folder with the mic helper and the speech engine, if they aren't in there

local BASE, HISTORY, WORDS, SETTINGS, LOG
local function setPaths()
  BASE     = obj.base
  HISTORY  = BASE .. "/history.txt"
  WORDS    = BASE .. "/words.txt"
  SETTINGS = BASE .. "/settings.json"
  LOG      = BASE .. "/log.txt"
  local bin = obj.programs or BASE .. "/bin"
  mic.program    = bin .. "/dictation-mic"
  scribe.program = bin .. "/Transcriber.app/Contents/MacOS/whisper-cli"
  scribe.checker = bin .. "/speech-check"
  scribe.model   = BASE .. "/models/ggml-large-v3-turbo-q5_0.bin"
  scribe.scratch = BASE .. "/warm-up.wav"
  learn.setup({ file = BASE .. "/corrections.txt", lev = scribe.lev, letters = scribe.letters })
end

local WORDS_HEADER = "# Names and terms you say a lot, one per line. Dictation listens out for them.\n"
  .. "# Changes apply to your next dictation. For example (remove the #):\n"
  .. "# Gold Coast\n"

local settings = { keepReady = true, history = false, key = "fn", log = false }

local key = { down = false, at = 0 }  -- the talk key: is it down, and since when
local live            -- the recording being made now, if any
local line = {}       -- finished recordings waiting to be typed, oldest first
local working         -- the one being turned into text
local failed          -- one that couldn't be, kept so you can try again
local last            -- the last thing you dictated (in memory only)
local lastId, lastEnd = 0, 0
local typed = 0       -- how many dictations have been typed since it started
local menu, menuIcons, iconNow
local missing         -- what macOS hasn't allowed yet: "accessibility" or "microphone"
local micOK = false   -- the helper may use the mic, even if this app hasn't heard about it
local fnTaken = false -- does macOS do something of its own with fn, such as opening the emoji picker?

local function now() return hs.timer.absoluteTime() / 1e9 end
local function exists(path) return hs.fs.attributes(path) ~= nil end

---------------------------------------------------------------- small helpers

-- off unless "log" is on in settings.json; never contains what you said
local function note(...)
  if not settings.log then return end
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  local f = io.open(LOG, "a")
  if not f then return end
  f:write(os.date("%Y-%m-%d %H:%M:%S  ") .. table.concat(t, " ") .. "\n")
  local size = f:seek("end")
  f:close()
  if size > 500000 then os.rename(LOG, LOG .. ".old") end
end
mic.note, scribe.note, learn.note, paste.note = note, note, note, note

local function tell(message)
  note("told you:", message)
  hs.alert.show("Dictation: " .. message, 3.5)
end

local function loadSettings()
  local ok, saved = pcall(function() return exists(SETTINGS) and hs.json.read(SETTINGS) end)
  if ok and type(saved) == "table" then for k, v in pairs(saved) do settings[k] = v end end
  if not KEYS[settings.key] then settings.key = "fn" end
  mic.keyCode = KEYS[settings.key].code
end

local function saveSettings() hs.json.write(settings, SETTINGS, true, true) end

local function open(...)
  obj._open = hs.task.new("/usr/bin/open", nil, { ... })
  obj._open:start()
end

local function openText(path, header)
  if not exists(path) then
    local f = io.open(path, "w")
    if f then f:write(header or ""); f:close() end
  end
  open("-e", path)
end

-- The one place that decides what the pill and the menu bar icon show. How they
-- look must never get in the way of recording, so faults here are only noted.
local function refresh()
  local show, icon
  if live then
    show = not live.open and "starting" or live.handsfree and "handsfree" or "listening"
    icon = "recording"
  elseif line[1] then
    show, icon = "transcribing", "transcribing"
  end
  local ok, err = pcall(function()
    hud.set(show)
    icon = icon or "idle"
    if menu and icon ~= iconNow then
      menu:setIcon(menuIcons[icon].image, menuIcons[icon].template)
      iconNow = icon
    end
  end)
  if not ok then note("ERROR in how it looks:", err) end
end

local function flash(what) pcall(hud.flash, what) end

---------------------------------------------------------------- what only you can do

-- macOS 27 has a new name for this one, and a different page that's still called Accessibility
local ACCESS = hs.host.operatingSystemVersion().major >= 27 and "Device Control and Data Access" or "Accessibility"

local SETTINGS_FOR = {
  accessibility = { "Dictation needs " .. ACCESS,
    "Switch on " .. APP .. ", so dictation can see the talk key and type for you.",
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" },
  microphone = { "Dictation needs the microphone",
    "Allow " .. APP .. " to use it. If macOS isn't asking, switch it on in Settings.",
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone" },
  fn = { "The fn key may do something else too",
    "In Keyboard settings, set “Press fn key to” or “Press 🌐 key to” to Do Nothing.",
    "x-apple.systempreferences:com.apple.Keyboard-Settings.extension" },
}
local asking          -- the one the note is about

local function micAllowed(ask) return micOK or hs.microphoneState(ask) end

local function openSettings(what) open(SETTINGS_FOR[what][3]) end

local function askFor(what)
  local s = SETTINGS_FOR[what]
  asking = what
  guide.show(s[1], s[2], function() openSettings(what) end)
end

local function stopAsking() asking = nil; guide.hide() end

-- What does macOS do when fn is pressed? 0 is nothing. If you've never chosen, it depends on
-- the keyboard: one with a globe on that key opens something, an older one does nothing.
local FN_CHECK = "/usr/bin/defaults read com.apple.HIToolbox AppleFnUsageType 2>/dev/null"
  .. " || /usr/sbin/ioreg -r -d1 -w0 -k SupportsGlobeKey"

local function checkFn(done)
  obj._fnCheck = hs.task.new("/bin/sh", function(_, out)
    local chosen, globe = out:match("^%s*(%d+)"), out:find('"SupportsGlobeKey" = Yes', 1, true)
    fnTaken = settings.key == "fn" and (chosen or globe and "globe" or "0") ~= "0"
    if done then done() end
  end, { "-c", FN_CHECK })
  obj._fnCheck:start()
end

---------------------------------------------------------------- recordings

local workNext

local function find(id)
  if live and live.id == id then return live end
  for _, rec in ipairs(line) do if rec.id == id then return rec end end
end

-- finished with this one; on to the next
local function settle(rec, what)
  for i, r in ipairs(line) do if r == rec then table.remove(line, i) break end end
  if working == rec then working = nil end
  if rec ~= failed then os.remove(rec.path) end
  refresh()
  if what then flash(what) end
  workNext()
end

-- it couldn't be turned into text: keep the recording so nothing you said is lost
local function giveUp(rec)
  if failed and failed ~= rec then os.remove(failed.path) end
  failed = rec
  settle(rec)
  if exists(scribe.program) and exists(scribe.model) then
    tell("couldn't turn that into text. Your recording is kept: choose Try Again in the menu.")
  else
    tell("part of the program is missing. " .. AGAIN)
  end
end

-- Something unexpected broke. Let go of everything, so the next press starts clean.
local function recover()
  local rec = live or line[#line]
  if live then pcall(mic.cancel, live.id) end
  live, line, working = nil, {}, nil
  if rec and rec.saved and exists(rec.path) then failed = rec end
  refresh()
  tell("something went wrong. Please try that again.")
end

-- everything macOS calls goes through this
local function safely(what, fn)
  return function(...)
    local ok, result = xpcall(fn, debug.traceback, ...)
    if ok then return result end
    note("ERROR in", what .. ":", result)
    print("ArcherDictation: " .. tostring(result))
    recover()
    return false
  end
end

local function begin(at)
  if not micAllowed(true) then missing = "microphone"; return askFor(missing) end
  lastId = lastId + 1
  live = { id = lastId, path = BASE .. "/recording-" .. lastId .. ".wav", at = at, peak = -100, room = 0, loud = 0, levels = {},
           heard = now(), open = mic.isOpen(), quick = mic.isOpen() }
  refresh()
  local late = math.max(0, now() - at)
  note(string.format("%d: start, key heard %.0f ms late", lastId, late * 1000))
  -- reach back to just before the key went down, but not into the last recording
  mic.start(lastId, live.path, late + math.max(0, math.min(BEFORE, at - lastEnd)))
  obj._ask = hs.timer.doAfter(0.05, paste.ask)       -- so a browser can say which box you're in by the time there's text
end

local function finish(at)
  local rec = live
  live = nil
  rec.released, rec.since = now(), now()
  lastEnd = (at or now()) + AFTER
  table.insert(line, rec)
  refresh()
  mic.stop(rec.id)
end

local function cancel(at)
  local rec = live
  live = nil
  note(rec.id .. ": cancelled")
  lastEnd = at
  refresh()
  mic.cancel(rec.id, now() - at)
  os.remove(rec.path)
end

-- the recording is on disk and ready to be turned into text
local function saved(rec, seconds, peak, short)
  if rec == live then live = nil; table.insert(line, rec) end
  rec.saved, rec.seconds, rec.peak, rec.since = true, seconds, math.max(rec.peak, peak), now()
  note(string.format("%d: %.1f s, loudest %.0f dB", rec.id, seconds, rec.peak))
  if short then
    tell("the mic dropped out, so some words may be missing.")
    mic.refresh()
  end
  refresh()
  workNext()
end

-- The mic never got to finish the file. The sound is in it, only its length is
-- missing, so fill that in. Returns how many seconds there are.
local function repair(path)
  local f = io.open(path, "r+b")
  if not f then return 0 end
  local bytes = f:seek("end") - 44
  if bytes > 0 then
    f:seek("set", 4); f:write(string.pack("<I4", 36 + bytes))
    f:seek("set", 40); f:write(string.pack("<I4", bytes))
  end
  f:close()
  return math.max(0, bytes) / 32000
end

local LOST = {
  missing = "the mic helper is missing. " .. AGAIN,
  none    = "no microphone found.",
  dropped = "the mic dropped out. Please say that again.",
  slow    = "the mic didn't answer. Please say that again.",
}

mic.onOpen = safely("mic open", function(id)
  local rec = find(id)
  if rec then rec.levels = {} end
  if rec and rec == live then live.open = true; refresh() end
end)
mic.onReopening = safely("mic reopening", function(id)
  if live and live.id == id then live.open, live.quick = false, false; refresh() end
end)
mic.onLevel = safely("mic level", function(id, db)
  local rec = find(id)
  if rec then table.insert(rec.levels, db) end           -- they carry on for a moment after you let go
  if not rec or rec ~= live then return end
  live.peak = math.max(live.peak, db)
  if db > -75 then live.room = math.min(live.room, db) end      -- the quietest moment so far
  live.loud = db > math.max(QUIET_DB, live.room + ABOVE_ROOM) and live.loud + 1 or 0
  if live.loud >= LASTING then live.heard, live.spoke = now(), true end
  pcall(hud.level, db)
end)
mic.onSaved = safely("mic saved", function(id, seconds, peak)
  local rec = find(id)
  if not rec then return end
  if seconds == 0 then return mic.onLost(id, "slow") end
  local wanted = (rec.released or now()) - rec.at
  saved(rec, seconds, peak, rec == live or (rec.quick and wanted - seconds > 2))
end)
mic.onLost = safely("mic lost", function(id, why)
  local rec = find(id)
  if not rec then return end
  local seconds = repair(rec.path)
  if seconds > 0.3 then return saved(rec, seconds, 0, true) end
  if rec == live then live = nil end
  settle(rec)
  tell(LOST[why])
end)

---------------------------------------------------------------- turning them into text

-- your words plus learned corrections, handed to Whisper as a hint
local function hints()
  local list = {}
  local f = io.open(WORDS, "r")
  if f then
    for l in f:lines() do
      l = l:gsub("^%s+", ""):gsub("%s+$", "")
      if l ~= "" and l:sub(1, 1) ~= "#" then table.insert(list, l) end
    end
    f:close()
  end
  local own = #list > 0 and (table.concat(list, ", ") .. ".") or ""
  return (own .. learn.vocab()):gsub("^%s+", "")
end

local function addToHistory(text)
  local f = io.open(HISTORY, "a")
  if f then f:write(os.date("%Y-%m-%d %H:%M:%S  ") .. text .. "\n"); f:close() end
end

local function deliver(rec, text)
  local ok, fixed = pcall(learn.apply, text)
  if ok then text = fixed else note("ERROR in corrections:", fixed) end
  last, typed = text, typed + 1
  if rec == failed then failed = nil end
  local id, wait = rec.id, now() - (rec.released or now())
  local sent, err = pcall(paste.paste, text .. " ", function(landed, box)
    note(string.format("%d: typed %.1f s after you let go,", id, wait), "landed:", landed, box and box.app, box and box.role)
    if landed == false then
      tell(box and box.unsure and "if that didn't appear, press ⌘V to paste it. It's been copied."
        or "there's nowhere to type that, so it's been copied. Press ⌘V to paste it.")
    end
  end)
  if not sent then
    note("ERROR in pasting:", err)
    hs.pasteboard.setContents(text)
    tell("couldn't type that, so it's been copied. Press ⌘V to paste it.")
  end
  if settings.history then addToHistory(text) end
  settle(rec, "done")
end

-- one at a time, in the order you said them
workNext = function()
  local rec = line[1]
  if working or not rec or not rec.saved then return end
  if rec.peak < QUIET_DB then
    if rec.peak < DEAD_DB and rec.seconds > 1 then tell("no sound is coming from the mic. Is it muted?") end
    return settle(rec, "miss")
  end
  if not (exists(scribe.program) and exists(scribe.model)) then return giveUp(rec) end
  working, rec.since = rec, now()
  scribe.transcribe(rec, hints(), safely("text", function(text)
    if working ~= rec then return end                -- given up on already
    if not text then return giveUp(rec) end
    if text == "" then
      if rec == failed then failed = nil end
      return settle(rec, "miss")
    end
    deliver(rec, text)
  end))
end

local function tryAgain()
  if not failed or find(failed.id) then return end
  failed.since, failed.released = now(), nil
  table.insert(line, failed)
  refresh()
  workNext()
end

---------------------------------------------------------------- the talk key

local function pressed(at)
  if key.down and math.abs(at - key.at) < 0.5 then return end    -- the same press, heard twice
  key.down, key.at, key.other = true, at, false
  if live and live.handsfree then return end   -- finishes when you let go, so holding to talk works too
  if live then finish() end                    -- the last time you let go was never heard
  begin(at)
end

local function released(at)
  if not key.down then return end
  key.down = false
  if not live or key.other then return end
  if not live.handsfree and at - key.at < TAP_MAX then
    live.handsfree = true
    live.heard = now()
    refresh()
  else
    finish(at)
  end
end

-- macOS sometimes loses a key press on its way here, which used to leave the pill
-- stuck on, or do nothing at all. So the mic helper watches the key itself too. If
-- the two still disagree after a moment, the key itself is right. (Unless it has
-- never been seen going down: that means it can't be read on this keyboard.)
local actual, works, disagree = nil, false, nil
mic.onKey = safely("key check", function(down)
  actual, works = down, works or down
  if disagree then disagree:stop(); disagree = nil end
  if down == key.down or not works then return end
  local at = now()
  disagree = hs.timer.doAfter(0.25, safely("key check", function()
    disagree = nil
    if actual ~= down or key.down == down then return end
    note("macOS lost the talk key going", down and "down" or "up")
    if down then pressed(at) else released(at) end
  end))
end)

-- when a key was really pressed: it may have waited a while to be heard
local function timeOf(e)
  local age = (hs.timer.absoluteTime() - e:timestamp()) / 1e9
  return now() - ((age > 0 and age < 5) and age or 0)
end

local talkKeyChanged = safely("talk key", function(e)
  local k = KEYS[settings.key]
  if e:getKeyCode() ~= k.code then return false end
  local down = e:rawFlags() & hs.eventtap.event.rawFlagMasks[k.mask] ~= 0
  if down then pressed(timeOf(e)) else released(timeOf(e)) end
  return false
end)

-- an ordinary character, not a shortcut or an arrow
local function isTyping(e)
  local f = e:getFlags()
  return not (f.cmd or f.ctrl or f.alt or f.fn) and (e:getCharacters(true) or ""):find("^[%w%p ]$") ~= nil
end

local otherKeyPressed = safely("other key", function(e)
  local props = hs.eventtap.event.properties
  if e:getProperty(props.eventSourceUserData) == paste.MARK then return false end   -- our own ⌘V
  if e:getProperty(props.keyboardEventAutorepeat) ~= 0 then return false end
  local code = e:getKeyCode()
  if code == RETURN or code == ENTER then learn.returnPressed(); paste.returnPressed() end
  if not live then return false end
  local at = timeOf(e)
  if code == ESC then cancel(at); return true end
  if key.down and at - key.at < SHORTCUT then
    key.other = true
    if not live.handsfree then cancel(at) end
  elseif live.handsfree and at - live.at < STRAY and isTyping(e) then
    cancel(at)                   -- you caught the talk key while typing
  end
  return false
end)

---------------------------------------------------------------- keeping it healthy

local function warm()
  if not live and not line[1] and exists(scribe.program) and exists(scribe.model) then scribe.warm() end
end

local function warmIn(seconds)
  if obj._warm then obj._warm:stop() end
  obj._warm = hs.timer.doAfter(seconds, warm)
end

local ready
local beats = 0
local beat = safely("check-up", function()
  local t = now()
  if live and not key.down then
    local quiet = t - live.heard
    if live.handsfree and quiet > (live.spoke and PAUSE or NOTHING) then
      note(live.id .. ": hands-free ended by itself")
      finish()
    end
  end
  if live and t - live.at > LONGEST then finish() end
  mic.watch()
  local first = line[1]
  if first and t - first.since > 90 + 2 * (first.seconds or 0) then giveUp(first) end
  refresh()
  beats = beats + 1
  if missing == "microphone" then
    if micAllowed() then ready()
    elseif beats % 2 == 0 then mic.allowed(safely("mic check", function(yes) micOK = yes end)) end
  end
  if asking == "fn" and guide.showing() and beats % 2 == 0 then
    checkFn(function() if asking == "fn" and not fnTaken then stopAsking() end end)
  end
  if beats % 10 == 0 then
    for _, tap in ipairs({ obj._keyTap, obj._otherTap }) do if not tap:isEnabled() then tap:start() end end
    mic.check()
    if hs.timer.secondsSinceEpoch() - scribe.lastRun > WARM_EVERY then warm() end
  end
end)

---------------------------------------------------------------- settings

-- the same whether you do it in the menu or in the app's window
local choose = {
  key = function(id)
    if not KEYS[id] then return end
    if live then finish() end                -- letting go of the old key wouldn't be noticed any more
    settings.key = id
    key, works = { down = false, at = 0 }, false
    mic.keyCode = KEYS[id].code
    mic.refresh()
    checkFn()
    if asking == "fn" then stopAsking() end
  end,
  keepReady = function(yes)
    settings.keepReady = yes
    mic.keepReady(yes)
  end,
  history = function(yes) settings.history = yes end,
}

local function set(what, value)
  choose[what](value)
  saveSettings()
end

---------------------------------------------------------------- menu

local function micStatus()
  if mic.isOpen() then return "Mic: " .. (mic.name() or "built-in") .. ", ready" end
  return "Mic: opens when you press the key"
end

local function menuItems()
  local function keyItem(id)
    return { title = KEYS[id].label, checked = settings.key == id, fn = function() set("key", id) end }
  end
  checkFn()                                  -- for the next time you open it
  local needs = not hs.accessibilityState() and "accessibility" or not micAllowed() and "microphone"
  local items = {
    { title = "Hold " .. KEYS[settings.key].label .. " to talk, tap for hands-free", disabled = true },
    needs and { title = "Allow " .. (needs == "microphone" and "the microphone…" or ACCESS .. "…"),
        fn = function() openSettings(needs) end }
      or { title = micStatus(), disabled = true },
    { title = "-" },
    { title = "Copy last dictation", disabled = last == nil, fn = function() hs.pasteboard.setContents(last) end },
    { title = "-" },
    { title = "Talk key", menu = { keyItem("fn"), keyItem("rightOption") } },
    { title = "Keep the mic ready", checked = settings.keepReady,
      tooltip = "Catches your first word, but the orange mic dot stays on.", fn = function() set("keepReady", not settings.keepReady) end },
    { title = "Keep a history of dictations", checked = settings.history, fn = function() set("history", not settings.history) end },
    { title = "-" },
  }
  local function add(...) for _, item in ipairs({ ... }) do table.insert(items, item) end end
  if OWN_APP then
    add({ title = "My words…", fn = function() hs.openSettings("words") end },
      { title = "Corrections…", fn = function() hs.openSettings("corrections") end },
      { title = "Settings…", fn = function() hs.openSettings("general") end })
  else
    add({ title = "Edit my words…", fn = function() openText(WORDS, WORDS_HEADER) end },
      { title = "Edit learned corrections…", fn = function() openText(learn.file, learn.HEADER) end })
  end
  add({ title = "Open history…", disabled = not exists(HISTORY), fn = function() openText(HISTORY) end },
    { title = "-" },
    { title = "Restart dictation", fn = function() hs.relaunch() end },
    { title = "Help", fn = function() hs.urlevent.openURL(obj.homepage) end },
    { title = "Archer Dictation " .. obj.version, disabled = true })
  if OWN_APP then add({ title = "-" }, { title = "Quit " .. APP, fn = function() hs.quit() end }) end
  if fnTaken then
    table.insert(items, 3, { title = "Set fn to Do Nothing in Keyboard settings…", fn = function() openSettings("fn") end })
  end
  if failed then
    table.insert(items, 5, { title = "Try Again with the recording that failed", fn = safely("try again", tryAgain) })
  end
  return items
end

---------------------------------------------------------------- start and stop

-- everything's allowed
ready = function()
  missing = nil
  stopAsking()
  mic.keepReady(settings.keepReady)
  warmIn(2)
  hs.alert.show("Dictation is ready. Hold " .. KEYS[settings.key].label .. " to talk.", 3)
  note("started", obj.version)
  checkFn(function()
    if OWN_APP or not fnTaken or settings.toldFn then return end      -- the app asks while you set it up
    settings.toldFn = true                   -- once is enough. After that it's in the menu.
    saveSettings()
    askFor("fn")
    openSettings("fn")
  end)
end

-- Accessibility is allowed, so the keys can be watched
local function listen()
  local types = hs.eventtap.event.types
  obj._keyTap = hs.eventtap.new({ types.flagsChanged }, talkKeyChanged):start()
  obj._otherTap = hs.eventtap.new({ types.keyDown }, otherKeyPressed):start()
  obj._wake = hs.caffeinate.watcher.new(function(what)
    if what ~= hs.caffeinate.watcher.systemDidWake then return end
    mic.refresh()                            -- a mic can go quiet after sleep
    warmIn(3)
  end):start()
  obj._beat = hs.timer.new(1, beat, true):start()
  if micAllowed(true) then return ready() end              -- macOS asks you, the first time
  missing = "microphone"
  askFor(missing)
end

-- It has to be opened again before it can see keys, if Accessibility wasn't allowed when it
-- opened. Never twice in ten minutes, so it can't go round in circles.
local function openAgain()
  if os.time() - (settings.openedAgain or 0) < 600 then return false end
  settings.openedAgain = os.time()
  saveSettings()
  note("Accessibility allowed: opening " .. APP .. " again")
  hs.relaunch()
  return true
end

function obj:start()
  if self._running then return self end
  self._running = true
  setPaths()
  loadSettings()
  learn.busy = function() return live ~= nil end
  paste.onBefore, paste.onLanded = learn.before, learn.landed
  for name in hs.fs.dir(BASE) do             -- left behind if the Mac was switched off mid-dictation
    if name:match("^recording.*%.wav$") then os.remove(BASE .. "/" .. name) end
  end
  if not settings.setUp then
    hs.autoLaunch(true)                      -- only the first time, so turning it off sticks
    settings.setUp = true
    saveSettings()
  end
  menuIcons = icons.build()
  menu, iconNow = hs.menubar.new(), nil
  menu:setMenu(menuItems)
  self._menu = menu
  refresh()

  -- One thing at a time: Accessibility, then the microphone, then the fn key.
  if hs.accessibilityState(true) then listen() return self end
  missing = "accessibility"
  askFor(missing)
  self._closing = hs.timer.doAfter(0.5, hs.closePreferences)     -- Hammerspoon opens them itself, in the way
  self._permissions = hs.timer.doEvery(1, safely("permissions", function()
    if not hs.accessibilityState() then return end
    self._permissions:stop()
    self._permissions = nil
    missing = nil
    stopAsking()
    if not openAgain() then listen() end
  end))
  return self
end

function obj:stop()
  if not self._running then return self end
  self._running = false
  if live then cancel(now()) end
  for _, k in ipairs({ "_permissions", "_closing", "_keyTap", "_otherTap", "_wake", "_beat", "_warm" }) do
    if self[k] then self[k]:stop(); self[k] = nil end
  end
  mic.keepReady(false)
  learn.stop()
  stopAsking()
  if menu then menu:delete(); menu, self._menu = nil, nil end
  return self
end

---------------------------------------------------------------- for the app's windows

function obj.status()
  return { version = obj.version, running = obj._running == true, missing = missing or "", typed = typed, busy = live ~= nil or line[1] ~= nil,
    mic = mic.isOpen() and (mic.name() or "") or "", engineReady = scribe.lastRun > 0 }
end

function obj.settings() return { key = settings.key, keepReady = settings.keepReady, history = settings.history } end
obj.set = set

-- your word list, without the lines that explain it
function obj.words()
  local f = io.open(WORDS, "r")
  local text = f and f:read("a") or ""
  if f then f:close() end
  if text:sub(1, #WORDS_HEADER) == WORDS_HEADER then text = text:sub(#WORDS_HEADER + 1) end
  return text
end

function obj.setWords(text)
  local f = io.open(WORDS .. ".new", "w")
  if not f then return false end
  local ok = f:write(WORDS_HEADER, text, (text == "" or text:sub(-1) == "\n") and "" or "\n")
  return f:close() and ok and os.rename(WORDS .. ".new", WORDS) or false
end

obj.corrections, obj.teach, obj.forget = learn.list, learn.teach, learn.forget
function obj.openHistory() openText(HISTORY) end

-- for tests
obj._test = {
  mic = mic, scribe = scribe, paste = paste, learn = learn, hud = hud, guide = guide, settings = settings, askFor = askFor,
  menuItems = menuItems, pressed = pressed, released = released, repair = repair, now = now,
  setup = function() setPaths(); loadSettings() end,
  give = function(path, seconds, peak)          -- as if this had just been recorded
    lastId = lastId + 1
    local rec = { id = lastId, path = path, at = now(), released = now(), peak = peak, room = 0, levels = {} }
    table.insert(line, rec)
    saved(rec, seconds, peak, false)
  end,
  state = function() return { live = live, line = line, working = working, failed = failed, last = last, key = key } end,
}

return obj
