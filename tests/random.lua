-- Random testing: presses keys at arbitrary moments while numbered words are spoken
-- non-stop, then checks that every word said while recording was typed, once, in order.
--   lua random.lua <folder of this file> <scratch folder> <first seed> <last seed> [rough]
-- "rough" also breaks the mic, where some words can't be saved, so it only checks that
-- nothing is typed twice or out of order and that it always recovers.
local T, SCRATCH, FROM, TO, ROUGH = arg[1], arg[2], tonumber(arg[3]), tonumber(arg[4]), arg[5] == "rough"
arg = { T, SCRATCH, nil, "library" }
dofile(T .. "/run.lua")

local function session(seed)
  math.randomseed(seed)
  local function r(a, b) return a + (b - a) * math.random() end
  local function chance(p) return math.random() < p end
  local S = Mac("random" .. seed .. (ROUGH and "r" or ""), { keepReady = not chance(0.15) or not ROUGH })
  S.traceClock = FROM == TO
  S.box.delay = chance(0.3) and r(0.3, 1.2) or 0.05
  S.box.readable = not chance(0.2)
  S.whisper.delay = r(0.4, 2.5)

  -- decide what the person does, and work out what should come of it
  local t0, t, events = S.now, 1.0, {}
  local function ev(at, kind, extra) events[#events + 1] = { at = at, kind = kind, extra = extra, n = #events } end
  for _ = 1, math.random(4, 12) do
    local tap = chance(0.35)
    local dur = tap and r(0.05, 0.22) or r(0.5, 5)
    local lostDown, lostUp = not tap and dur > 0.9 and chance(0.12), not tap and dur > 0.9 and chance(0.12)
    ev(t, "down", lostDown); ev(t + dur, "up", lostUp)
    if not tap and not lostDown and chance(0.12) then ev(t + r(0.05, dur - 0.05), chance(0.5) and "esc" or "arrow") end
    if lostDown or lostUp then t = t + 0.5 end        -- it needs a moment to notice
    t = t + dur + (chance(0.4) and r(0.06, 0.5) or r(0.5, 4))
    if chance(0.1) then ev(t - 0.03, "esc") end
    if chance(0.15) then S.after(t + r(0, 2), function() S.busy(r(0.1, 0.8)) end, "world") end
    if chance(0.06) then S.after(t + r(0, 2), function() S.whisper.stall = r(5, 14) end, "world") end
    if chance(0.05) then S.after(t + r(0, 2), function() S.whisper.fail = 1 end, "world") end
    if ROUGH and chance(0.15) then S.after(t + r(0, 2), function() S.freezeMic() end, "world") end
    if ROUGH and chance(0.1) then S.after(t + r(0, 2), function() if S.micDies then pcall(S.micDies, 4) end end, "world") end
    if ROUGH and chance(0.05) then S.after(t + r(0, 2), function() S.wake() end, "world") end
  end
  local finish = t + 1
  table.sort(events, function(a, b) if a.at == b.at then return a.n < b.n end; return a.at < b.at end)

  local windows, dropped, mode, start, pressAt, other = {}, {}, nil, nil, nil, nil
  for _, e in ipairs(events) do
    if e.kind == "down" then
      pressAt, other = e.at, false
      if not mode then mode, start = "hold", e.at end
      S.press(e.at, e.extra)
    elseif e.kind == "up" then
      S.release(e.at, e.extra)
      if mode and pressAt and not other then
        if mode == "hold" and e.at - pressAt < 0.35 then mode = "handsfree"
        else windows[#windows + 1] = { start, e.at }; mode = nil end
      end
      pressAt = nil
    elseif e.kind == "esc" then
      S.type(e.at, 53)
      if mode then dropped[#dropped + 1] = { start, e.at }; mode = nil; other = true end
    elseif e.kind == "arrow" then
      S.type(e.at, 123)
      if pressAt and e.at - pressAt < 1 then
        other = true
        if mode == "hold" then dropped[#dropped + 1] = { start, e.at }; mode = nil end
      end
    end
  end
  if mode then windows[#windows + 1] = { start, finish } end

  local said, n = {}, math.floor(finish / 0.3)
  for i = 1, n do said[i] = { at = i * 0.3 }; S.say(i * 0.3 - 0.15, tostring(i), 0.3) end

  -- while it's recording, the pill must say so
  local blank, blankFor = nil, 0
  local function watch()
    local st = S.spoon._test.state()
    if st.live and not S.pill() then
      blankFor = blankFor + 0.05
      if blankFor > 0.25 then blank = blank or string.format("no pill at %.2f s while recording", S.now - t0) end
    else blankFor = 0 end
    if S.now < t0 + finish + 60 then S.after(0.05, watch, "world") end
  end
  S.after(0.05, watch, "world")

  S.run(finish + 120)
  local problems = { blank }
  local function bad(...) problems[#problems + 1] = string.format(...) end

  local typed, prev = {}, 0
  for w in S.everything():gmatch("%S+") do
    local k = tonumber(w)
    if not k then bad("typed \"%s\"", w) else
      -- right after a mic failure, two helpers can both hear the word on the boundary
      if k < prev or (k == prev and not ROUGH) then bad("word %d typed after %d", k, prev) end
      typed[k] = true; prev = k
    end
  end
  if not ROUGH then
    for _, w in ipairs(windows) do
      for i = 1, n do if said[i].at > w[1] + 0.02 and said[i].at < w[2] - 0.02 and not typed[i] then
        bad("word %d, said at %.2f s, is missing (recording from %.2f to %.2f)", i, said[i].at, w[1], w[2]); break
      end end
    end
    -- nothing typed that was said well away from any recording
    for i in pairs(typed) do
      local ok = false
      for _, w in ipairs(windows) do if said[i].at > w[1] - 1.05 and said[i].at < w[2] + 1.3 then ok = true end end
      if not ok then bad("word %d, said at %.2f s, was typed but you weren't recording", i, said[i].at) end
    end
  end
  local st = S.spoon._test.state()
  if st.live then bad("still recording at the end") end
  if st.line[1] then bad("%d still waiting at the end", #st.line) end
  if S.pill() then bad("the pill still shows %s at the end", S.pill()) end
  if S.clip.items[1]["public.utf8-plain-text"] ~= "MY CLIPBOARD" then bad("the clipboard holds %s", tostring(S.clip.items[1]["public.utf8-plain-text"])) end
  for name in S.hs.fs.dir(S.base) do if name:find("%.wav$") then bad("%s left behind", name) end end
  if #S.errors > 0 then bad("fault: %s", S.errors[1]) end
  S.clearUp(); if #S.dropped > 0 then bad("let go of something still in use: %s", table.concat(S.dropped, ", ")) end
  local e = S.logText():match("ERROR[^\n]*\n[^\n]*"); if e then bad("fault: %s", e) end
  S.box.text, S.pasted, S.whisper.stall, S.whisper.fail = "", {}, nil, nil       -- and it must still work afterwards
  S.hold(0, 2); S.say(0.2, "afterwards", 1.6); S.run(15)
  if not S.everything():find("afterwards") then bad("doesn't work any more afterwards") end

  if #problems > 0 then
    local t = {}; for _, e in ipairs(events) do t[#t + 1] = string.format("%.2f %s%s", e.at, e.kind, e.extra and "(lost)" or "") end
    print(string.format("seed %d: %s\n    %s", seed, problems[1], table.concat(t, ", ")))
    if FROM == TO then print(S.logText()); for _, p in ipairs(problems) do print("  * " .. p) end end
  end
  local words = 0; for _ in pairs(typed) do words = words + 1 end
  S.spoon:stop(); S.done()
  return #problems == 0, words, #events
end

local good, words, keys = 0, 0, 0
for seed = FROM, TO do local ok, w, k = session(seed); if ok then good = good + 1 end; words = words + w; keys = keys + k end
print(string.format("%d of %d sessions right (%d key events, %d words typed)", good, TO - FROM + 1, keys, words))
