-- Tests of the app's own layer, one part at a time.
local HERE = debug.getinfo(1, "S").source:match("^@(.*/)")
local K = dofile(HERE .. "../kit.lua")
local test, mac, tmp = K.test, mac, mac.facts.scratch
local hs = dofile(mac.facts.lua .. "/hs.lua")
local function is(got, want, what) if got ~= want then return string.format("%s: %s, not %s", what, tostring(got), tostring(want)) end end
local function clear() collectgarbage(); collectgarbage() end

test("A timer goes off once, at the right time, even if nobody keeps it", function()
  local n, at, t0 = 0, nil, mac.time()
  hs.timer.doAfter(0.15, function() n, at = n + 1, mac.time() - t0 end); clear(); wait(0.5)
  return is(n, 1, "went off") or (math.abs(at - 0.15) > 0.05 and "after " .. at or nil)
end)
test("A repeating timer repeats, and stops when told", function()
  local n, t = 0, nil; t = hs.timer.new(0.03, function() n = n + 1 end); if t:running() then return "running already" end
  t:start(); if not t:running() then return "not running" end
  wait(0.32); t:stop(); local m = n; wait(0.1); return (m < 8 or m > 12) and "went off " .. m .. " times" or is(n, m, "after stopping") or (t:running() and "still running" or nil)
end)
test("A timer can stop and start itself", function()
  local n, t = 0, nil; t = hs.timer.new(0.02, function() n = n + 1; t:stop(); if n < 3 then t:start() end end):start(); wait(0.2); return is(n, 3, "went off")
end)
test("A fault stops a repeating timer, unless it's told to carry on", function()
  local a, b = 0, 0
  local t1, t2 = hs.timer.new(0.02, function() a = a + 1; error("expected fault") end):start(), hs.timer.new(0.02, function() b = b + 1; error("expected fault") end, true):start()
  wait(0.2); t2:stop(); return is(a, 1, "the first went off") or (b < 5 and "the second went off " .. b .. " times" or nil) or (t1:running() and "the first still runs" or nil)
end)
test("Two thousand timers at once leave nothing behind", function()
  local n = 0; for i = 1, 2000 do hs.timer.doAfter(i % 7 / 100, function() n = n + 1 end) end
  wait(0.4); clear(); return is(n, 2000, "went off")
end)

test("A program runs, and says how it ended", function()
  local r; hs.task.new("/bin/sh", function(...) r = { ... } end, { "-c", "echo out; echo err >&2; exit 3" }):start(); clear()
  if not waitFor(function() return r end) then return "never ended" end
  return is(r[1], 3, "code") or is(r[2], "out\n", "out") or is(r[3], "err\n", "err")
end)
test("Two megabytes come out whole and in order, in pieces or in one", function()
  local want, all, pieces, r = 300000, {}, 0, nil
  hs.task.new("/usr/bin/seq", function(...) r = { ... } end, function(_, out) all[#all + 1] = out; pieces = pieces + 1; if r then all.late = true end return true end, { tostring(want) }):start()
  if not waitFor(function() return r end, 20) then return "never ended" end
  local text = table.concat(all); local n, wrong = 0, nil; for l in text:gmatch("[^\n]+") do n = n + 1; if l ~= tostring(n) then wrong = wrong or l end end
  local whole; hs.task.new("/usr/bin/seq", function(_, out) whole = out end, { tostring(want) }):start(); waitFor(function() return whole end, 20)
  return is(n, want, "lines") or (wrong and "out of order at " .. wrong) or (all.late and "some came after the end") or (whole ~= text and "in one go it's different" or nil)
end)
test("Everything sent to a program arrives, in order", function()
  local got, r = {}, nil
  local t = hs.task.new("/bin/cat", function() r = true end, function(_, out) got[#got + 1] = out return true end, {}); t:start()
  local want = {}; for i = 1, 500 do local l = i .. " start " .. i .. "\n"; want[i] = l; t:setInput(l) end
  waitFor(function() return #table.concat(got) >= #table.concat(want) end); t:terminate(); waitFor(function() return r end)
  return table.concat(got) ~= table.concat(want) and "got " .. #table.concat(got) .. " bytes of " .. #table.concat(want) or (not r and "never ended" or nil)
end)
test("Stopping a program ends it, and sending to it afterwards does no harm", function()
  local r; local t = hs.task.new("/bin/sleep", function(code) r = code end, { "60" }); t:start(); wait(0.1); t:terminate()
  if not waitFor(function() return r end, 3) then return "never ended" end
  t:setInput("still there?\n"); t:terminate(); wait(0.1)
end)
test("A program that isn't there says so straight away", function() local called; return is(hs.task.new("/nowhere/at/all", function() called = true end, {}):start(), false, "start") or (called and "and called back" or nil) end)
test("A program that leaves something running behind it still counts as ended", function()
  local r, t0 = nil, mac.time(); hs.task.new("/bin/sh", function(c, out) r = { c, out } end, { "-c", "echo hello; sleep 4 & exit 0" }):start()
  if not waitFor(function() return r end, 3) then return "waited for it" end; return is(r[1], 0, "code") or is(r[2], "hello\n", "out") or (mac.time() - t0 > 2 and "took too long" or nil)
end)
test("A fault while listening to a program doesn't stop the listening", function()
  local n, r = 0, nil; hs.task.new("/bin/sh", function() r = true end, function(_, out) n = n + 1; error("expected fault") end, { "-c", "for i in 1 2 3 4; do echo $i; sleep 0.05; done" }):start()
  waitFor(function() return r end); return n < 3 and "only heard " .. n or nil
end)

test("Settings are written and read back the same", function()
  local p = tmp .. "/settings.json"; local ok = hs.json.write({ keepReady = true, history = false, key = "fn", openedAgain = 1767175200, half = 0.5, name = "Zoë “x” \\ /" }, p, true, true)
  local t = hs.json.read(p); if not (ok and t) then return "couldn't" end
  return is(t.keepReady, true, "keepReady") or is(t.history, false, "history") or is(t.key, "fn", "key") or is(t.openedAgain, 1767175200, "number") or is(math.type(t.openedAgain), "integer", "kind") or is(t.half, 0.5, "half") or is(t.name, "Zoë “x” \\ /", "name")
end)
test("Settings that are missing or spoilt read as nothing", function()
  local f = io.open(tmp .. "/bad.json", "w"); f:write('{"keepReady": tr'); f:close(); return is(hs.json.read(tmp .. "/bad.json"), nil, "spoilt") or is(hs.json.read(tmp .. "/none.json"), nil, "missing")
end)
test("Looking at files and folders", function()
  os.execute("mkdir -p '" .. tmp .. "/a folder/sub' && printf 12345 > '" .. tmp .. "/a folder/é.wav'"); local seen = {}; for n in hs.fs.dir(tmp .. "/a folder") do seen[#seen + 1] = n end; table.sort(seen)
  for n in hs.fs.dir("/nowhere") do return "found " .. n end
  local a = hs.fs.attributes(tmp .. "/a folder/é.wav"); return is(#seen, 2, "names") or is(a and a.size, 5, "size") or is(hs.fs.attributes("/nowhere"), nil, "missing")
end)

test("The clipboard: text goes on and comes off", function()
  local c = hs.pasteboard.changeCount(); hs.pasteboard.setContents("Zoë’s ☕️ 日本"); return is(hs.pasteboard.getContents(), "Zoë’s ☕️ 日本", "text") or (hs.pasteboard.changeCount() == c and "the count didn't change" or nil)
end)
test("Borrowing the clipboard and giving it back, with every form it had", function()
  mac.writeClip({ ["public.utf8-plain-text"] = "plain", ["public.html"] = "<b>rich</b>", ["com.example.raw"] = "\0\1\255" })
  local kept = hs.pasteboard.readAllData(); if not next(kept) then return "kept nothing" end
  hs.pasteboard.writeAllData({ ["public.utf8-plain-text"] = "mine ", ["org.nspasteboard.TransientType"] = "" })
  local types = table.concat(hs.pasteboard.allContentTypes()[1], " "); local mine = hs.pasteboard.getContents(); hs.pasteboard.writeAllData(kept)
  local back = table.concat(hs.pasteboard.allContentTypes()[1], " ")
  return is(mine, "mine ", "ours") or (not types:find("TransientType") and "not marked" or nil) or is(hs.pasteboard.getContents(), "plain", "text") or (not (back:find("public.html") and back:find("com.example.raw")) and "came back with only " .. back or nil)
end)
test("An empty clipboard is kept as empty", function() hs.pasteboard.clearContents(); return next(hs.pasteboard.readAllData()) and "something was kept" or is(hs.pasteboard.getContents(), nil, "text") end)

test("Making our own ⌘V: the right key, marked as ours", function()
  local e, p = hs.eventtap.event, hs.eventtap.event.properties; local v = hs.keycodes.map["v"]; if not v then return "can't find V" end
  local k = e.newKeyEvent({ "cmd" }, v, true):setProperty(p.eventSourceUserData, 0x4157); local f = k:getFlags()
  local up = e.newKeyEvent({}, v, false)
  return is(k:getKeyCode(), v, "key") or is(f.cmd, true, "⌘") or is(f.alt, nil, "⌥") or is(k:getProperty(p.eventSourceUserData), 0x4157, "mark") or is(k:getProperty(p.keyboardEventAutorepeat), 0, "repeat") or is(k:getCharacters(true), "v", "letter")
    or is(up:getFlags().cmd, nil, "⌘ afterwards") or is(up:rawFlags() & e.rawFlagMasks.secondaryFn, 0, "fn")
end)
test("There's a V, an A and no ☕️ on this keyboard", function() local m = hs.keycodes.map; return (not m.a or m.a == m.v) and "A is " .. tostring(m.a) or is(m["☕️"], nil, "☕️") end)

test("Text is measured, and wraps when it's too wide", function()
  local s = hs.drawing.getTextDrawingSize("Tap to finish", { font = "system", size = 13 }); local b = hs.drawing.getTextDrawingSize("Tap to finish", { font = "bold system", size = 13 })
  local w, h = mac.textSize(("word "):rep(60), "system", 14, 300)
  return (s.w < 60 or s.w > 100 or s.h < 12 or s.h > 20) and "it's " .. s.w .. " × " .. s.h or (b.w <= s.w and "bold isn't wider") or ((w > 300 or h < 60) and "wrapped to " .. w .. " × " .. h or nil)
end)
test("The screen it draws on", function() local f = hs.screen.mainScreen():frame(); return (f.w < 600 or f.h < 400 or f.y < 0) and string.format("%s %s %s %s", f.x, f.y, f.w, f.h) or nil end)
test("Shapes can be added, read and changed", function()
  local c = hs.canvas.new({ x = 0, y = 0, w = 50, h = 50 }); c[1] = { type = "text", text = "one" }; c:appendElements({ type = "circle", id = "x" }, { { type = "rectangle" }, { type = "segments" } })
  c[1].text = "two"; c[2].radius = 4; local ok = pcall(function() c[9] = { type = "circle" } end)
  return is(c[1].text, "two", "text") or is(c[2].radius, 4, "radius") or is(c[2].id, "x", "id") or is(c[4].type, "segments", "last") or is(c[5], nil, "past the end") or (ok and "it lets you leave gaps" or nil)
end)
test("Pictures are drawn and saved", function()
  local c = hs.canvas.new({ x = 0, y = 0, w = 40, h = 20 }); c[1] = { type = "rectangle", action = "fill", frame = { x = 0, y = 0, w = 40, h = 20 }, fillColor = { red = 1, green = 0, blue = 0 } }
  local p = tmp .. "/red.png"; if not c:imageFromCanvas():saveToFile(p) then return "couldn't save" end
  local r; hs.task.new("/usr/bin/sips", function(_, o) r = o end, { "-g", "pixelWidth", "-g", "pixelHeight", p }):start(); waitFor(function() return r end); return (not r:find("pixelWidth: 80") or not r:find("pixelHeight: 40")) and r or nil
end)
test("macOS says which version it is", function() local v = hs.host.operatingSystemVersion(); return (v.major < 15) and "says " .. v.major or nil end)
test("Hundreds of notes on screen leave no windows behind", function()
  for i = 1, 300 do local c = hs.canvas.new({ x = 0, y = 0, w = 60, h = 30 }); c[1] = { type = "text", text = tostring(i) }; c:mouseCallback(function() end); c:show(); c:delete(i % 2 == 0 and 0.01 or nil) end
  wait(0.3); clear(); wait(0.1); clear()
end)

K.go(mac.timer, function() mac.quit() end)
return { bad = function() return K.bad end }
