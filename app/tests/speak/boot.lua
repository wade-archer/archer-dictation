-- The whole program on the app's own layer: real timers, windows, helper programs and speech engine. Only the
-- keyboard, the text box and the microphone are pretend, so nothing of yours is read or typed into.
-- It takes as long as the talking does, so it's in parts that run side by side: part=basics, long or learning.
local HERE = debug.getinfo(1, "S").source:match("^@(.*/)")
local K = dofile(HERE .. "../kit.lua")
local mac, tmp, PART = mac, mac.facts.scratch, mac.facts.part
local function test(part, name, fn) if part == "all" or part == PART then K.test(name, fn) end end
local BASE, PLAY = mac.facts.base, os.getenv("PLAY")

local P = dofile(HERE .. "../pretend.lua"); local box, taps = P.box, P.taps

hs = dofile(mac.facts.lua .. "/hs.lua")
local D = dofile(mac.facts.program .. "/init.lua")
D.base, D.programs = BASE, mac.facts.programs
local T = D._test
local function read(p) local f = io.open(p); local s = f and f:read("a") or ""; if f then f:close() end return s end
local function plain(s) return (s:lower():gsub("[^%w%s]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
local function sound(name, text) local w, done = tmp .. "/" .. name .. ".wav", nil
  hs.task.new("/bin/sh", function(c) done = c end, { "-c", 'say -v "$3" -o "$1.aiff" "$2" && afconvert -f WAVE -d LEI16@16000 -c 1 "$1.aiff" "$1"', "sh", w, text, "Karen" }):start(); waitFor(function() return done end, 30)
  return w, (hs.fs.attributes(w).size - 44) / 32000 end
local function talk(w, seconds, how)                           -- hold the key, say it, let go
  T.pressed(T.now()); if how == "tap" then wait(0.1); T.released(T.now()) end
  wait(0.3); os.execute("cp '" .. w .. "' '" .. PLAY .. ".tmp' && mv '" .. PLAY .. ".tmp' '" .. PLAY .. "'"); wait(seconds + 0.4)
  if how == "tap" then T.pressed(T.now()); wait(0.1) end
  T.released(T.now())
end
local function typed(want, most) local before = T.now(); if not waitFor(function() return plain(box.text):find(plain(want), 1, true) end, most or 12) then return "typed \"" .. box.text .. "\"" end; print(string.format("        typed %.1f s after letting go", T.now() - before)) end

test("all", "It starts, says it's ready, and keeps the mic open", function()
  D:start(); if not waitFor(function() return D.status().mic ~= "" end, 5) then return "the mic never opened" end
  if not (taps[1].on and taps[2].on) then return "it isn't listening for the keys" end
  return D.status().missing ~= "" and "missing " .. D.status().missing or nil
end)
test("all", "The engine gets ready", function() local t = T.now(); if not waitFor(function() return D.status().engineReady end, 90) then return "it never did" end print(string.format("        after %.1f s", T.now() - t)) end)
test("basics", "Hold, talk, let go", function()
  mac.setClip("MY CLIPBOARD"); local w, s = sound("one", "Please open the project and check the third shot."); talk(w, s)
  local p = typed("please open the project and check the third shot"); wait(1.8); return p or (mac.getClip() ~= "MY CLIPBOARD" and "the clipboard holds " .. tostring(mac.getClip()) or nil)
end)
test("basics", "Tap for hands-free", function() box.text = ""; local w, s = sound("two", "This is the hands free way of doing it."); talk(w, s, "tap"); return typed("this is the handsfree way of doing it") end)
test("basics", "Two in a row, the second while the first is still being typed", function()
  box.text = ""; local a, s = sound("three", "Here is the first part."); local b, r = sound("four", "And here is the second part."); talk(a, s); wait(0.35); talk(b, r)
  return typed("here is the first part and here is the second part", 15)
end)
test("long", "Forty seconds without letting go loses nothing", function()
  box.text = ""; local words, t = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" }, {}
  for i = 1, 11 do t[i] = "Sentence " .. ({ "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven" })[i] .. " says we are filming again on " .. words[(i - 1) % 7 + 1] .. ".[[slnc 600]]" end
  local w, s = sound("long", table.concat(t, " ")); print(string.format("        %.0f s of talking", s)); talk(w, s); waitFor(function() return box.text ~= "" end, 60); local n = select(2, box.text:gsub("filming again", "")); return (n ~= 11 or s < 35) and n .. " of 11 sentences: " .. box.text or nil
end)
test("basics", "Saying nothing types nothing", function() box.text = ""; T.pressed(T.now()); wait(1.5); T.released(T.now()); wait(3); return box.text ~= "" and "typed " .. box.text or nil end)
test("learning", "Fixing a name is learned, and used the next time", function()
  box.text = ""; local w, s = sound("five", "Send it to Zivolt tomorrow."); talk(w, s); if not waitFor(function() return box.text ~= "" end) then return "nothing typed" end
  local heard = box.text:match("[Ss]end it to (%S+)"); if not heard then return "heard " .. box.text end
  wait(1.5); local fixed = heard:find("i") and heard:gsub("i", "y", 1) or heard:gsub("y", "i", 1); box.text = box.text:gsub(heard:gsub("%p", "%%%0"), fixed); waitFor(function() return T.learn.confirm.isOpen() end, 8); if not T.learn.confirm.isOpen() then return "no note came up for " .. heard end
  wait(0.3); T.learn.confirm.snapshot(tmp .. "/note.png"); if not waitFor(function() return #D.corrections() > 0 end, 9) then return "not learned" end
  box.text = ""; talk(w, s); return typed("send it to " .. fixed .. " tomorrow")
end)
test("learning", "The words and corrections the settings window shows", function()
  if not D.setWords("Byron Bay\nSiobhan") or D.words() ~= "Byron Bay\nSiobhan\n" then return "words: " .. D.words() end
  if read(BASE .. "/words.txt"):sub(1, 1) ~= "#" then return "the explanation has gone from the file" end
  local n = #D.corrections(); if not D.teach(" final  cat pro ", "Final Cut Pro") or #D.corrections() ~= n + 1 then return "teaching it didn't work" end
  if D.teach("", "x") or D.teach("same", "same") or D.teach("a => b", "c") then return "it took nonsense" end
  local last = D.corrections()[n + 1]; if last.wrong ~= "final cat pro" or last.right ~= "Final Cut Pro" then return "learned " .. last.wrong .. " as " .. last.right end
  if not D.forget("FINAL CAT PRO") or #D.corrections() ~= n then return "forgetting it didn't work" end
  return read(BASE .. "/corrections.txt"):sub(1, 1) ~= "#" and "the explanation has gone" or nil
end)
test("learning", "Settings changed in the window are kept", function()
  D.set("key", "rightOption"); D.set("history", true); D.set("keepReady", false); local j = hs.json.read(BASE .. "/settings.json"); wait(1)
  local p = (j.key ~= "rightOption" or j.history ~= true or j.keepReady ~= false) and "not saved" or (D.status().mic ~= "" and "the mic is still open" or nil)
  D.set("key", "fn"); D.set("history", false); D.set("keepReady", true); return p or (not waitFor(function() return D.status().mic ~= "" end, 5) and "the mic never came back" or nil)
end)
test("learning", "How it all looks", function()
  local C = { "starting", "listening", "handsfree", "transcribing" }
  for _, s in ipairs(C) do T.hud.set(s); for _ = 1, 25 do T.hud.level(-22); wait(0.02) end; T.hud.snapshot(tmp .. "/pill-" .. s .. ".png") end
  T.hud.set(nil); T.hud.flash("done"); wait(0.3); T.hud.snapshot(tmp .. "/pill-done.png"); T.askFor("microphone"); wait(0.1); T.guide.snapshot(tmp .. "/guide.png"); T.guide.hide()
  hs.alert.show("Dictation: there's nowhere to type that, so it's been copied. Press ⌘V to paste it.", 1); hs.alert._last():imageFromCanvas():saveToFile(tmp .. "/alert.png")
end)
test("all", "Nothing is left behind, and it stops", function()
  wait(1); for n in hs.fs.dir(BASE) do if n:find("%.wav$") then return n .. " is still there" end end
  D:stop(); wait(0.5); return (taps[1].on or taps[2].on) and "it still listens for keys" or (D.status().mic ~= "" and "the mic is still open" or nil)
end)

K.go(mac.timer, function() mac.quit() end)
return { bad = function() return K.bad end }
