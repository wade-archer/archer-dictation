-- A pretend Mac for testing dictation without touching the real one.
--
-- It has a clock that only moves when told to, a talk key, a mic, a speech
-- engine, a clipboard and a text box. The real program files are loaded against
-- it, so a test can press keys at exact moments and see what lands in the box.
--
-- Behaviour copied from Hammerspoon 1.1.1, because these are what caused bugs:
--   * a second setInput() before the first is delivered throws the first away
--   * an error in a live-output callback stops all later output
--   * an error in a repeating timer stops the timer
--   * a canvas shown again while still fading out disappears when the fade ends
--   * key events that wait more than a second for a busy Hammerspoon are lost
--   * a timer, watcher, key tap, program or menu bar icon that nothing refers to any more is
--     thrown away the next time Lua clears up, and simply stops
--   * after a made-up key press like our ⌘V, checkKeyboardModifiers() reports that
--     event's modifiers, not what you're really holding down

local Sim = {}

local function split(s) local t = {}; for w in s:gmatch("%S+") do t[#t + 1] = w end; return t end
local function base(path) return path:match("[^/]+$") or path end

function Sim.new(o)
  o = o or {}
  local S = {
    now = 1000, busyUntil = 0, seq = 0, queue = {},
    home = o.home or os.tmpname() .. ".d",
    speech = {}, takes = {}, log = {}, alerts = {}, errors = {}, pasted = {},
    keys = {}, taps = {}, canvases = {}, secure = false,
    whisper = { delay = 0.9 }, mic = { open = 0.3 }, clicks = {},
    box = { text = "", role = "AXTextArea", readable = true, delay = 0.05 },
    clip = { items = { { ["public.utf8-plain-text"] = "MY CLIPBOARD" } }, count = 1 },
    programs = {}, missing = {}, killed = {}, epoch = 1766600000,
  }
  os.execute("mkdir -p '" .. S.home .. "'")

  ------------------------------------------------------------ clock and main thread

  -- kind "main" waits while Hammerspoon is busy; "world" doesn't (the user, other programs)
  function S.at(t, fn, kind)
    S.seq = S.seq + 1
    local ev = { t = math.max(t, S.now), n = S.seq, fn = fn, kind = kind or "main" }
    table.insert(S.queue, ev)
    return ev
  end
  function S.after(d, fn, kind) return S.at(S.now + d, fn, kind) end

  local function due(ev) return ev.kind == "main" and math.max(ev.t, S.busyUntil) or ev.t end

  function S.run(seconds)
    local stop = S.now + seconds
    while true do
      local best, bi
      for i, ev in ipairs(S.queue) do
        if not best or due(ev) < due(best) or (due(ev) == due(best) and ev.n < best.n) then best, bi = ev, i end
      end
      if not best or due(best) > stop then break end
      table.remove(S.queue, bi)
      S.steps = (S.steps or 0) + 1; if S.steps % 60 == 0 then S.clearUp() end
      if not best.dead then
        S.now = math.max(S.now, due(best))
        local ok, err = xpcall(best.fn, debug.traceback)
        if not ok then table.insert(S.errors, err) end
      end
    end
    S.now = stop
  end

  -- Things Hammerspoon hands out stop when nothing refers to them. S.dropped lists the ones that were in use.
  -- on() says whether it is, stop() stops it. Neither may refer to the thing itself, or it never goes.
  S.dropped, S.life = {}, 0                         -- life goes up when Hammerspoon opens again: the old things go, rightly
  local function kept(T, what, on, stop, meta)
    local life = S.life
    meta = meta or {}
    meta.__gc = function() if not S.over and S.life == life and on() then table.insert(S.dropped, what); stop() end end
    return setmetatable(T, meta)
  end
  function S.clearUp() collectgarbage(); collectgarbage() end

  function S.busy(seconds) S.busyUntil = math.max(S.busyUntil, S.now + seconds) end   -- Hammerspoon stops responding

  ------------------------------------------------------------ hs.timer

  local hs = {}
  S.hs = hs
  local function timer(interval, fn, again, carryOn)
    local on, ev, me = false, nil, setmetatable({}, { __mode = "v" })
    local function stop() on = false; if ev then ev.dead = true end end
    local function fire()
      if not on then return end
      if again then ev = S.after(interval, fire) else on = false end
      local ok, err = xpcall(fn, debug.traceback, me.T)
      if not ok then
        table.insert(S.errors, err)
        if again and not carryOn then stop() end
      end
    end
    local by = debug.getinfo(3, "Sl")                 -- the line that made it
    local T = kept({}, string.format("a timer of %s s from %s:%d", interval, by.short_src:match("[^/]*$"), by.currentline), function() return on end, stop)
    me.T = T
    function T:start() if not on then on = true; ev = S.after(interval, fire) end; return self end
    function T:stop() stop(); return self end
    function T:running() return on end
    return T
  end
  hs.timer = {
    secondsSinceEpoch = function() return S.epoch + S.now end,
    absoluteTime = function() return math.floor(S.now * 1e9) end,
    doAfter = function(t, fn) return timer(t, fn, false):start() end,
    doEvery = function(t, fn) return timer(t, fn, true):start() end,
    new = function(t, fn, carryOn) return (timer(t, fn, true, carryOn)) end,
  }

  ------------------------------------------------------------ hs.task

  S.tasks, S.started = {}, {}
  hs.task = { new = function(path, done, a, b)
    local live, args = nil, a
    if type(a) == "function" then live, args = a, b end
    local me = setmetatable({}, { __mode = "v" })
    local proc, running, input, stopped = nil, false, nil, false
    local function quit() if running and proc and proc.killed then proc.killed() end; stopped = true end
    local T = kept({}, path:match("[^/]*$"), function() return running end, function() quit(); running, done, live = false, nil, nil end)
    me.T = T
    local function exit(code, out, err)
      if stopped then return end
      stopped = true
      S.after(0.002, function() if running and done then running = false; done(code, out or "", err or "") end; running = false end)
    end
    local function emit(text)
      if stopped then return end
      S.after(0.001, function()
        if not live then return end
        local ok, res = xpcall(live, debug.traceback, me.T, text, "")
        if not ok then table.insert(S.errors, res); live = nil elseif res ~= true then live = nil end
      end)
    end
    function T:start()
      local make = S.programs[base(path)]
      if not make or S.missing[base(path)] then return false end
      running = true
      proc = make({ args = args or {}, path = path }, emit, exit)
      table.insert(S.tasks, quit)
      S.started[path:match("[^/]*$")] = (S.started[path:match("[^/]*$")] or 0) + 1
      return self
    end
    function T:setInput(data)
      if stopped then return self end
      local waiting = input ~= nil
      input = data                                 -- anything not delivered yet is thrown away
      if not waiting then
        S.after(0.0005, function() local d = input; input = nil; if proc and proc.input and not stopped then proc.input(d) end end)
      end
      return self
    end
    function T:terminate() if running then if proc and proc.killed then proc.killed() end; exit(15) end; return self end
    function T:interrupt() if running and proc and proc.interrupt then proc.interrupt() end; return self end
    function T:isRunning() return running and not stopped end
    function T:pid() return 1 end
    return T
  end }

  ------------------------------------------------------------ what the user says

  -- S.say(when, "some words", seconds): each word is spoken at its own moment
  function S.say(t, text, dur, db)
    local ws = split(text)
    for i, w in ipairs(ws) do
      table.insert(S.speech, { t = S.now + t + (i - 0.5) * dur / #ws, w = w, len = dur / #ws, db = db or -30 })
    end
  end
  function S.click(t, db) table.insert(S.clicks, { t = S.now + t, db = db or -32 }) end    -- a key or a knock: loud, but short
  function S.levelAt(t)
    for _, c in ipairs(S.clicks) do if t >= c.t and t - c.t < 0.064 then return c.db end end
    for _, s in ipairs(S.speech) do if math.abs(s.t - t) <= s.len / 2 + 0.05 then return s.db end end
    return (S.noise or -62) + math.sin(t * 7) * 1.7      -- a room is never perfectly steady
  end

  ------------------------------------------------------------ the mic helper

  -- the sound itself is only a note of which moment it is, every 1024 samples
  local STEP = 2048
  local function save(path, from, to)
    local n = #S.takes + 1
    S.takes[n] = { from = from, to = to }
    local size, t = math.max(32, math.floor((to - from) * 16000) * 2), {}
    for k = 0, (size - 1) // STEP do t[#t + 1] = string.format("%-32s", n .. ":" .. k) .. string.rep("\0", STEP - 32) end
    local f = io.open(path, "wb"); if f then f:write(string.rep("\0", 44), (table.concat(t):sub(1, size))); f:close() end
    return to - from
  end

  -- what's in a sound file: a list of { from, to } moments, and how long it is
  local function hear(path)
    local f = io.open(path, "rb"); if not f then return {}, 0 end
    local d = f:read("a"):sub(45); f:close()
    local parts = {}
    for at = 1, #d, STEP do
      local n, k = d:sub(at, at + 31):match("^(%d+):(%d+)")
      if n then
        local from = S.takes[tonumber(n)].from + k * STEP / 32000
        local last, to = parts[#parts], from + math.min(STEP, #d - at + 1) / 32000
        if last and math.abs(last.to - from) < 1e-6 then last.to = to else parts[#parts + 1] = { from = from, to = to, at = (at - 1) / 32000 } end
      end
    end
    return parts, #d / 32000
  end

  S.programs["dictation-mic"] = function(task, emit, exit)
    if task.args[1] == "--allowed" then S.after(0.04, function() exit(0, S.micState:find("^allowed") and "yes\n" or "no\n") end, "world"); return {} end
    local P, opened, take, lastEnd, buf, todo, gotNo = {}, nil, nil, -1e9, "", {}, 0
    local ondemand, memory, watchKey, keySeen = false, 1.0, nil, nil
    for i, a in ipairs(task.args) do
      if a == "--memory" then memory = tonumber(task.args[i + 1]) elseif a == "--ondemand" then ondemand = true
      elseif a == "--key" then watchKey = task.args[i + 1] == "61" and "alt" or "fn" end
    end
    local gone, frozen, watching = false, false, false
    function S.freezeMic() frozen = frozen or S.now end        -- this helper stops doing anything, for good
    local function watch()                          -- reads the key itself, not macOS's idea of it
      if gone or not watchKey then return end
      watching = true
      local down = S.keys[watchKey] == true
      if down ~= keySeen and not S.mic.hung and not frozen and not S.mic.noKeyCheck then keySeen = down; emit("key " .. (down and 1 or 0) .. "\n") end
      S.after(0.064, watch, "world")
    end
    local function levels(mine)
      if take == mine then
        if not S.mic.deaf and not frozen then emit(mine.id and string.format("L %d %.1f\n", mine.id, S.levelAt(S.now)) or string.format("L %.1f\n", S.levelAt(S.now))) end
        S.after(0.064, function() levels(mine) end, "world")
      end
    end
    local function close(keep, late)
      local x = take; take = nil
      if not x then if keep then emit("saved 0\n") end; return end
      lastEnd = S.now - (late or 0)
      if keep then
        local upTo = math.min(S.now, S.mic.deafAt or 1e9)
        local secs, peak = upTo - x.from, S.noise or -62
        if hs.fs.attributes(x.path) then save(x.path, x.from, upTo) end           -- not if it's been deleted meanwhile
        for _, list in ipairs({ S.speech, S.clicks }) do
          for _, w in ipairs(list) do if w.t >= x.from and w.t <= upTo then peak = math.max(peak, w.db) end end
        end
        emit(x.id and string.format("saved %d %.2f %.1f\n", x.id, secs, peak) or string.format("saved %.2f\n", secs))
      else os.remove(x.path) end
    end
    local function begin(id, back, path)
      if take then close(id ~= nil) end             -- 1.0 threw the unfinished one away
      local from = math.max(S.now - math.min(memory, back), opened)
      if id then from = math.max(from, lastEnd) end
      take = { id = id, path = path, from = from }
      local f = io.open(path, "w"); if f then f:write("open"); f:close() end
      if id then emit("started " .. id .. "\n") end
      levels(take)
    end
    local function stop(id)
      local mine = take
      if id and not (mine and mine.id == id) then return emit("saved " .. id .. " 0 -100\n") end
      S.after(0.3, function() if take == mine and not gone and not frozen then close(true) end end, "world")
    end
    local function command(line)
      local n, cmd, rest = line:match("^(%d+) (%S+)%s*(.*)$")
      if n then                                     -- 1.1: numbered, repeats are ignored
        n = tonumber(n)
        emit("got " .. n .. "\n")
        if n <= gotNo then return end
        gotNo = n
        if cmd == "start" then local id, back, path = rest:match("^(%d+) (%S+) (.+)$"); begin(tonumber(id), tonumber(back), path)
        elseif cmd == "stop" then stop(tonumber(rest))
        elseif cmd == "cancel" then
          local id, late = rest:match("^(%d+) (%S+)$")
          if take and take.id == tonumber(id) then close(false, tonumber(late)) end
        end
        return
      end
      cmd, rest = line:match("^(%S+)%s*(.*)$")
      if cmd == "start" then begin(nil, 0.6, rest) elseif cmd == "stop" then stop() elseif cmd == "cancel" then close(false) end
    end
    if S.mic.none and ondemand and not S.mic.ondemandWorks then S.after(0.05, function() exit(2) end, "world"); return P end
    local function openMic()
      if S.mic.hung or gone or frozen then return end
      opened = S.now
      emit("ready MacBook Pro Microphone\n")
      if not watching then watch() end
      for _, l in ipairs(todo) do command(l) end; todo = {}
    end
    local function look()                           -- no mic it may keep open: it waits for one
      if gone then return end
      if S.mic.none then S.after(1, look, "world") else S.after(S.mic.open, openMic, "world") end
    end
    if S.mic.none and not ondemand then S.after(0.05, function() emit("waiting\n"); watch(); look() end, "world")
    else S.after(S.mic.open, openMic, "world") end
    function P.input(d)
      if S.mic.hung or frozen then return end
      buf = buf .. d
      while true do
        local l, r = buf:match("^([^\n]*)\n(.*)$"); if not l then break end
        buf = r; if opened or l:find("ping") then command(l) else todo[#todo + 1] = l end
      end
    end
    function P.killed()
      gone = true
      if take and hs.fs.attributes(take.path) then save(take.path, take.from, frozen or S.now) end      -- what's on disk stays there
      take = nil
    end
    function S.micDies(code) gone = true; close(true); exit(code or 4) end          -- saves what it has, like the real one
    return P
  end

  ------------------------------------------------------------ the speech engine

  local function whisper(task, emit, exit)
    local a = {}; for i, v in ipairs(task.args) do if v:sub(1, 1) == "-" then a[v] = task.args[i + 1] or true end end
    local parts, length = hear(a["-f"])
    local take = parts[1]
    S.runs = (S.runs or 0) + 1
    if S.whisper.heard then S.whisper.heard(parts) end
    local W = S.whisper
    if W.fail and W.fail > 0 then W.fail = W.fail - 1; S.after(0.1, function() exit(1, "", "broken") end, "world"); return {} end
    if W.hang and W.hang > 0 then W.hang = W.hang - 1; return {} end
    local delay = W.delay; if W.stall then delay = W.stall; W.stall = nil end
    if not take and W.warmStall then delay = W.warmStall end
    -- It listens to 30 seconds at a time: words next to a join are lost, and it makes something
    -- up for a stretch with nobody talking in it.
    local out, spoke = {}, {}
    for _, p in ipairs(parts) do
      for _, s in ipairs(S.speech) do
        if s.t >= p.from and s.t <= p.to then
          local at = p.at + s.t - p.from
          local join = math.floor(at / 30 + 0.5) * 30
          spoke[at // 30] = true
          if join == 0 or join >= length or math.abs(at - join) > 1 then out[#out + 1] = s.w end
        end
      end
    end
    if #out > 0 then for i = 1, (length - 1) // 30 do if not spoke[i] then out[#out + 1] = "Thank you." end end end
    local text = table.concat(out, " ")
    if take and text == "" then text = type(W.silence) == "function" and W.silence(a["--prompt"]) or W.silence or "" end
    if W.says and take and #out > 0 then text = W.says(text, a["--prompt"]) end
    S.after(delay, function() exit(0, " " .. text .. "\n") end, "world")
    return {}
  end
  S.programs["whisper-cli"] = whisper
  S.programs["speech-check"] = function(task, emit, exit)
    local score = 0.12
    for _, p in ipairs((hear(task.args[1]))) do for _, s in ipairs(S.speech) do if s.t >= p.from and s.t <= p.to then score = 0.93 end end end
    S.after(0.15, function() exit(0, string.format("speech %.2f\n", score)) end, "world"); return {}
  end
  S.opened = {}
  S.programs["open"] = function(task, _, exit) table.insert(S.opened, table.concat(task.args, " ")); S.after(0.05, function() exit(0) end, "world"); return {} end
  S.fnUsage = "0"                                   -- Keyboard settings: "0" is Do Nothing, nil is never chosen
  S.globe = true                                    -- is there a globe on the fn key?
  S.programs["sh"] = function(task, _, exit)
    assert(task.args[2]:find("AppleFnUsageType"), "an unknown command")
    S.after(0.03, function() exit(0, S.fnUsage and S.fnUsage .. "\n" or S.globe and '+-o AppleDeviceManagementHIDEventService\n  {\n    "SupportsGlobeKey" = Yes\n  }\n' or "") end, "world")
    return {}
  end
  S.programs["ffmpeg"] = function(task, emit, exit)          -- only the old version used this
    local path, from = task.args[#task.args], nil
    S.after(0.8, function() from = S.now end, "world")
    return { interrupt = function() if from then save(path, from, S.now) end; exit(0) end }
  end

  ------------------------------------------------------------ keys

  local FN, ALT = 0x800000, 0x40
  local function event(e)
    local E = { props = e.props or {} }
    function E:getKeyCode() return e.code end
    function E:getFlags() return { fn = e.fn and true or nil, alt = e.alt and true or nil, cmd = e.cmd and true or nil } end
    function E:getCharacters() return e.chars or "" end
    function E:rawFlags() return (e.fn and FN or 0) + (e.alt and ALT or 0) end
    function E:timestamp() return e.stamp or 0 end
    function E:getProperty(p) return self.props[p] or 0 end
    function E:setProperty(p, v) self.props[p] = v; return self end
    function E:post() S.post(e.type, e, self.props); return self end
    return E
  end
  function S.post(type_, e, props)
    local sent = S.now
    S.believes = { fn = e.fn and true or nil, alt = e.alt and true or nil, cmd = e.cmd and true or nil }
    e.props = props or {}
    S.at(S.now, function()
      if S.now - sent > 1.0 then return end          -- macOS gave up waiting for Hammerspoon
      for _, tap in ipairs(S.taps) do
        if tap.on and tap.types[type_] and S.trusted then
          local ok, eaten = xpcall(tap.fn, debug.traceback, event({ code = e.code, chars = e.chars, fn = e.fn, alt = e.alt, cmd = e.cmd, props = e.props, stamp = e.stamp }))
          if not ok then table.insert(S.errors, eaten) elseif eaten then return end
        end
      end
      if S.onKey then S.onKey(type_, e) end
    end)
    if type_ == "keyDown" and e.code == 9 and e.cmd then S.after(S.box.delay, S.appPastes, "world") end
  end

  -- the talk key goes down or up now, on the keyboard itself
  function S.fn(down, lost)
    S.keys.fn = down or nil
    S.believes = { fn = S.keys.fn }
    if not lost then S.post("flagsChanged", { code = 63, fn = down, stamp = math.floor(S.now * 1e9) }) end
  end
  function S.press(t, lost) S.after(t, function() S.fn(true, lost) end, "world") end
  function S.release(t, lost) S.after(t, function() S.fn(false, lost) end, "world") end
  function S.hold(t, dur) S.press(t); S.release(t + dur) end
  function S.type(t, code, chars, cmd)                -- an ordinary key
    S.after(t, function()
      S.post("keyDown", { code = code, chars = chars, cmd = cmd, fn = S.keys.fn, stamp = math.floor(S.now * 1e9) })
      if code == 36 then S.after(0.01, function() if S.box.role == "AXTextArea" then table.insert(S.pasted, S.box.text); S.sent = S.box.text; S.box.text = "" end end, "world") end
    end, "world")
  end

  local types = { flagsChanged = "flagsChanged", keyDown = "keyDown", keyUp = "keyUp" }
  hs.eventtap = {
    new = function(list, fn)
      local tap = { on = false, fn = fn, types = {} }
      for _, t in ipairs(list) do tap.types[t] = true end
      local function stop() tap.on = false; for i, x in ipairs(S.taps) do if x == tap then table.remove(S.taps, i) break end end end
      local T = kept({}, "the key tap for " .. table.concat(list, " and "), function() return tap.on end, stop)
      function T:start() if not tap.on then tap.on = true; table.insert(S.taps, tap) end; return self end
      function T:stop() stop(); return self end
      function T:isEnabled() return tap.on end
      return T
    end,
    keyStroke = function(_, key) if key == "v" then S.post("keyDown", { code = 9, cmd = true }) end end,
    checkKeyboardModifiers = function() return S.believes or {} end,
    isSecureInputEnabled = function() return S.secure end,
    event = {
      types = types, properties = { eventSourceUserData = 42, keyboardEventAutorepeat = 8 },
      rawFlagMasks = { secondaryFn = FN, deviceRightAlternate = ALT },
      newKeyEvent = function(mods, key, down)
        key = type(key) == "number" and key or hs.keycodes.map[key]
        if not key or S.box.cantPress then error("Invalid key") end
        return event({ type = down and "keyDown" or "keyUp", code = key, cmd = mods[1] == "cmd", fn = false }) end,
    },
  }
  hs.keycodes = { map = { v = 9 } }

  ------------------------------------------------------------ clipboard and text box

  local PLAIN = "public.utf8-plain-text"
  local function copy(items) local t = {}; for i, x in ipairs(items) do t[i] = {}; for k, v in pairs(x) do t[i][k] = v end end; return t end
  local function put(items) S.clip.items = copy(items); S.clip.count = S.clip.count + 1; return true end
  S.put = put
  hs.pasteboard = {
    changeCount = function() return S.clip.count end,
    getContents = function() return S.clip.items[1] and S.clip.items[1][PLAIN] end,
    setContents = function(s) return put({ { [PLAIN] = s } }) end,
    clearContents = function() return put({}) end,
    readAllData = function() if S.clip.slow then S.busy(S.clip.slow) end; return copy({ S.clip.items[1] or {} })[1] end,
    writeAllData = function(d) return put({ d }) end,
    allContentTypes = function() local t = {}; for i, x in ipairs(S.clip.items) do t[i] = {}; for k in pairs(x) do table.insert(t[i], k) end end; return t end,
    readURL = function(_, all) local t = {}; for _, x in ipairs(S.clip.items) do if x["public.file-url"] then t[#t + 1] = { url = x["public.file-url"], __luaSkinType = "NSURL" } end end; if all then return t end; return t[1] end,
    writeObjects = function(list) local t = {}; for _, u in ipairs(list) do t[#t + 1] = { ["public.file-url"] = u.url } end; return put(t) end,
  }
  function S.appPastes()                              -- the app reacts to ⌘V, reading the clipboard then
    local text = S.clip.items[1] and S.clip.items[1][PLAIN]
    if text and S.box.role == "AXTextArea" then S.box.text = S.box.text .. text; table.insert(S.log, { S.now, text }) end
  end
  function S.edit(t, from, to) S.after(t, function()      -- you change a word in the box
    local a, b = S.box.text:find(from, 1, true); assert(a, "no \"" .. from .. "\" in \"" .. S.box.text .. "\"")
    S.box.text = S.box.text:sub(1, a - 1) .. to .. S.box.text:sub(b + 1) end, "world") end
  function S.userCopies(t, text) S.after(t, function() put({ { [PLAIN] = text } }) end, "world") end

  local element = {}
  function element:attributeValue(a)
    if a == "AXRole" then if S.box.broken then error("made-up macOS fault") end; return S.box.role end
    if a == "AXValue" then S.box.reads = (S.box.reads or 0) + 1 end
    if a == "AXSubrole" then return S.box.subrole end
    if a == "AXValue" and S.box.readable then return S.box.role == "AXTextArea" and S.box.text or "" end
  end
  function element:setTimeout() return self end
  function element:setAttributeValue() return self end
  function element:isAttributeSettable(a) return a == "AXValue" and S.box.canSet == true end
  -- box.vague: until then the app only says you're somewhere on the page, like Firefox when it has just opened
  local page = { setTimeout = function() end, isAttributeSettable = function() return false end,
    attributeValue = function(_, a) return a == "AXRole" and "AXWebArea" or a == "AXValue" and "" or nil end }
  -- box.asleep: like Chrome, the app doesn't say what's in its window until something asks what it is
  local whole = { setTimeout = function() end, setAttributeValue = function() end, attributeValue = function(_, a)
    if a == "AXRole" and S.box.asleep then S.after(0.3, function() S.box.asleep = nil end, "world") end end }
  hs.axuielement = {
    systemWideElement = function() return { attributeValue = function()
      if S.box.vague and S.now < S.box.vague then return page end
      return S.box.readable ~= nil and not S.box.asleep and element or nil end, setTimeout = function() end } end,
    applicationElement = function() return whole end,
  }
  local app = { pid = function() return 77 end, name = function() return "Test App" end, bundleID = function() return "test.app" end }
  hs.application = { frontmostApplication = function() return app end, get = function() return app end }

  ------------------------------------------------------------ windows

  hs.screen = { mainScreen = function() return { frame = function() return { x = 0, y = 0, w = 1600, h = 1000 } end } end }
  hs.styledtext = { defaultFonts = { system = { name = "F" }, boldSystem = { name = "B" } }, lineStyles = { single = 1 },
    new = function(s) return setmetatable({ s = s }, { __concat = function(a, b) return setmetatable({ s = a.s .. b.s }, getmetatable(a)) end }) end }
  hs.drawing = { getTextDrawingSize = function() return { w = 100, h = 16 } end }
  hs.canvas = { windowLevels = { overlay = 1 }, matrix = { scale = function(n) return n end }, new = function(frame)
    local C = { els = {}, vis = false, a = 1, fr = frame, fade = nil }
    local M = {}
    local function alphaNow() local f = C.fade; if not f then return C.a end
      if S.now >= f.t1 then return f.to end; return f.from + (f.to - f.from) * (S.now - f.t0) / (f.t1 - f.t0) end
    function M:show(t)
      if t and t > 0 then local want = alphaNow(); C.fade = { from = 0, to = want, t0 = S.now, t1 = S.now + t }; C.a = want end
      C.vis = true; return self
    end
    function M:hide(t)
      if not t or t == 0 then C.vis = false; return self end
      if C.hiding then return self end
      local was = alphaNow(); C.hiding = true
      C.fade = { from = was, to = 0, t0 = S.now, t1 = S.now + t }
      S.after(t, function() C.hiding = nil; C.vis = false; C.fade = nil; C.a = was end)
      return self
    end
    function M:delete() C.vis = false; C.gone = true; return self end
    function M:alpha(v) if v == nil then return alphaNow() end; C.fade = nil; C.a = v; return self end
    function M:isShowing() return C.vis end
    function M:frame(f) if f then C.fr = f; return self end; return C.fr end
    function M:appendElements(...) for _, e in ipairs({ ... }) do table.insert(C.els, e) end; return self end
    function M:imageFromCanvas() return { saveToFile = function() end } end
    function M:mouseCallback(fn) C.mouse = fn; return self end
    for _, n in ipairs({ "level", "behaviorAsLabels", "transformation", "clickActivating", "canvasMouseEvents", "bringToFront" }) do M[n] = function(self) return self end end
    C.alpha = alphaNow
    table.insert(S.canvases, C)
    return kept({}, "a window", function() return C.vis and not C.gone end, function() C.vis, C.gone = false, true end,
      { __index = function(_, k) if type(k) == "number" then return C.els[k] end; return M[k] end,
        __newindex = function(_, k, v) if type(k) == "number" then C.els[k] = v end end })
  end }
  -- the note about what macOS still needs (guide.lua), as one line of text
  function S.guide()
    for _, C in ipairs(S.canvases) do if C.vis and not C.gone and C.els[5] and C.els[5].text == "Open Settings" then return C.els[2].text .. " | " .. C.els[3].text, C end end
  end
  function S.guideClick() local _, C = S.guide(); C.mouse({}, "mouseUp", "_canvas_", 0, 0) end
  -- what the user can see of the pill: its label, or nil when there's nothing to see
  function S.pill()
    for _, C in ipairs(S.canvases) do
      if C.vis and not C.gone and C.alpha() > 0.25 and not (C.els[5] and C.els[5].text == "Open Settings") then
        for _, e in ipairs(C.els) do if e.type == "text" and type(e.text) == "string" then return e.text end end
      end
    end
  end
  function S.note()
    for _, C in ipairs(S.canvases) do if C.vis and not C.gone then
      local t = {}; for _, e in ipairs(C.els) do if e.type == "text" and type(e.text) == "table" then t[#t + 1] = e.text.s end end
      if #t > 0 then return table.concat(t, " | "), C end end end
  end

  S.menubar = { setIcon = function(_, i) S.icon = i end, setMenu = function(_, m) S.menu = m end, delete = function() S.menu = nil end, setTooltip = function() end }
  hs.menubar = { new = function() return kept({}, "the menu bar icon", function() return S.menu ~= nil end, function() S.menu = nil end, { __index = S.menubar }) end }
  hs.alert = { show = function(text) table.insert(S.alerts, text) end }
  hs.console = { getConsole = function() return "" end }

  ------------------------------------------------------------ odds and ends

  hs.fs = {
    attributes = function(path)
      local f = io.open(path, "r"); if not f then return nil end
      local size = f:seek("end"); f:close(); return { mode = "file", size = size }
    end,
    mkdir = function(p) return os.execute("mkdir -p '" .. p .. "'") end,
    dir = function(p)
      local list, h = {}, io.popen("ls -1 '" .. p .. "' 2>/dev/null"); for l in h:lines() do list[#list + 1] = l end; h:close()
      local i = 0; return function() i = i + 1; return list[i] end
    end,
  }
  S.json = {}
  hs.json = { read = function(p) return S.json[p] end, write = function(t, p) local c = {}; for k, v in pairs(t) do c[k] = v end; S.json[p] = c; local f = io.open(p, "w"); if f then f:write("{}"); f:close() end end }
  hs.caffeinate = { watcher = { systemDidWake = 1, new = function(fn)
    local on = false
    local T = kept({}, "the watcher for the Mac waking up", function() return on end, function() on = false end)
    function T:start() on = true; return self end
    function T:stop() on = false; return self end
    S.wake = function() if on then fn(1) end end
    return T
  end } }
  hs.execute = function(cmd) os.execute(cmd) end
  hs.reload = function() end
  hs.closePreferences = function() S.closedPreferences = true end
  -- macOS remembers what's allowed. Key watching only works if Accessibility was allowed when Hammerspoon opened.
  S.access, S.trusted, S.micState, S.asked, S.relaunches = true, true, "allowed", { access = 0, mic = 0 }, 0
  hs.accessibilityState = function(ask) if ask and not S.access then S.asked.access = S.asked.access + 1 end; return S.access end
  -- "allowed in settings" = allowed, but Hammerspoon hasn't heard about it
  hs.microphoneState = function(ask)
    if ask and S.micState == "undecided" then S.asked.mic = S.asked.mic + 1 end
    return S.micState == "allowed"
  end
  hs.relaunch = function()
    S.relaunches = S.relaunches + 1
    for _, ev in ipairs(S.queue) do if ev.kind == "main" then ev.dead = true end end
    for _, quit in ipairs(S.tasks) do quit() end
    S.life = S.life + 1
    S.taps, S.tasks, S.canvases, S.menu, S.wake = {}, {}, {}, nil, nil
    S.after(1.5, function() S.trusted = S.access; S.boot() end, "world")
  end
  hs.autoLaunch = function() end
  hs.urlevent = { openURL = function() end }
  hs.host = { idleTime = function() return 0 end, operatingSystemVersion = function() return { major = S.macOS or 26, minor = 0, patch = 0 } end }

  ------------------------------------------------------------ loading a program

  local env
  local function run(path)
    local f = assert(loadfile(path, "t", env))
    local was = S.dir; S.dir = path:match("^(.*/)"); local r = f(); S.dir = was; return r
  end
  env = setmetatable({ hs = hs, dofile = run, print = function(...) local t = {}; for _, v in ipairs({ ... }) do t[#t + 1] = tostring(v) end; table.insert(S.log, { S.now, "print: " .. table.concat(t, " ") }) end,
    os = setmetatable({ getenv = function(k) if k == "HOME" then return S.home end; return os.getenv(k) end, time = function() return math.floor(S.epoch + S.now) end,
      date = function(f, t) if f and not t and S.traceClock then return string.format("%8.2f  ", S.now - 1000) end; return os.date(f, t or math.floor(S.epoch + S.now)) end }, { __index = os }) }, { __index = _G })
  hs.spoons = { scriptPath = function() return S.dir end }
  local loaded = {}
  env.require = function(name) if not loaded[name] then loaded[name] = run(S.src .. "/" .. name .. ".lua") end; return loaded[name] end
  S.load = run

  function S.file(name, text)
    local p = S.home .. "/" .. name
    os.execute("mkdir -p '" .. p:match("^(.*)/") .. "'")
    local f = assert(io.open(p, "w")); f:write(text or ""); f:close(); return p
  end
  function S.read(name) local f = io.open(S.home .. "/" .. name, "r"); if not f then return "" end; local s = f:read("a"); f:close(); return s end
  function S.everything() local t = {}; for _, p in ipairs(S.pasted) do t[#t + 1] = p end; t[#t + 1] = S.box.text; return table.concat(t) end
  function S.done() S.over = true; os.execute("rm -rf '" .. S.home:gsub("'", "") .. "'") end
  return S
end

return Sim
