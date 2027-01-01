-- Runs the dictation-mic helper, which does the actual recording.
--
-- Usually one helper stays open. If there isn't one, it has no mic it may keep open
-- (the lid is shut, or there are only headphones), or it stops answering, a fresh one
-- is opened just for that recording.
--
-- Every command has a number and is sent again until the helper says it got it.
-- Hammerspoon throws a command away if another follows before it was delivered,
-- so a quick press used to lose its "start" and record nothing.

local M = {
  program = nil,                    -- path of the helper
  memory = 1,                       -- seconds of sound the open helper remembers
  keyCode = 63,                     -- the talk key, which the helper also watches
  onOpen = function(_) end,         -- (id) recording has begun
  onReopening = function(_) end,    -- (id) the helper wasn't answering, opening another
  onLevel = function(_, _) end,     -- (id, dB)
  onSaved = function(_, _, _) end,  -- (id, seconds, loudest moment in dB)
  onKey = function(_) end,          -- (down) what the talk key itself is doing
  onLost = function(_, _) end,      -- (id, why)
  note = function(...) end,         -- debug log
}

local START_WAIT, OPEN_WAIT, SAVE_WAIT = 1.5, 5, 3   -- seconds to wait for an answer
local RETRY = { 0.3, 1, 2, 5, 10 }                   -- before opening the helper again
local STUCK = 2                                      -- not even a "got it" for this long
local SILENT = 3                                     -- checks in a row (a second apart) with no sound level

local ready                 -- the helper that stays open
local keep = false          -- should there be one?
local fails, retry = 0, nil
local jobs = {}             -- recording id -> { helper, timer, open, stopping }

local now = hs.timer.secondsSinceEpoch
local open

local function wait(id, seconds, fn)
  local job = jobs[id]
  if job.timer then job.timer:stop() end
  job.timer = seconds and hs.timer.doAfter(seconds, fn) or nil
end

local function dismiss(h)
  h.dismissed = true
  h.task:terminate()
end

local function openSoon(seconds)
  if retry then retry:stop() end
  retry = keep and hs.timer.doAfter(seconds, open) or nil
end

local function replaceReady(seconds)
  local h = ready
  ready = nil
  if h then dismiss(h) end
  openSoon(seconds)
end

-- this recording is finished with; close its helper unless it stays open
local function release(id)
  local job = jobs[id]
  if not job then return nil end
  if job.timer then job.timer:stop() end
  jobs[id] = nil
  if job.helper ~= ready then
    if not job.helper.gone then dismiss(job.helper) end
  elseif ready.retire and not next(jobs) then
    replaceReady(0.3)
  end
  return job
end

local function lose(id, why)
  local job = release(id)
  if not job then return end
  M.note("mic: lost recording", id, why)
  if job.helper == ready then replaceReady(0.3) end
  M.onLost(id, why)
end

---------------------------------------------------------------- talking to a helper

local function send(h, command)
  h.sent = h.sent + 1
  table.insert(h.waiting, { n = h.sent, at = now(), text = h.sent .. " " .. command .. "\n" })
  local all = {}
  for _, c in ipairs(h.waiting) do table.insert(all, c.text) end
  h.task:setInput(table.concat(all))
end

local function stuck(h)
  if not (h.open or h.idle) then return now() - h.born > 10 end
  return h.waiting[1] ~= nil and now() - h.waiting[1].at > STUCK
end

local function heard(h, line)
  if h.dismissed then return end
  local cmd, rest = line:match("^(%S+)%s*(.*)$")
  if not cmd then return end
  local id, value, extra = rest:match("^(%d+)%s*(%S*)%s*(%S*)$")
  id = tonumber(id)
  h.lines = h.lines + 1
  if cmd == "got" then
    while h.waiting[1] and h.waiting[1].n <= id do table.remove(h.waiting, 1) end
  elseif cmd == "L" then
    if jobs[id] then M.onLevel(id, tonumber(value) or -100) end
  elseif cmd == "waiting" then
    h.idle = true
    M.note("mic: none to keep open, waiting for one")
  elseif cmd == "ready" then
    h.open, h.idle, h.name = true, false, rest
    M.note("mic: open,", h == ready and "staying open" or "for one recording")
  elseif cmd == "started" then
    if jobs[id] and not jobs[id].stopping then wait(id, nil); jobs[id].open = true; M.onOpen(id) end
  elseif cmd == "saved" then
    if release(id) then M.onSaved(id, tonumber(value) or 0, tonumber(extra) or 0) end
  elseif cmd == "key" then
    M.onKey(id == 1)
  elseif cmd == "error" then
    M.note("mic:", rest)
    print("ArcherDictation mic: " .. rest)
  end
end

local function ended(h, code)
  h.gone = true
  if h.dismissed then return end
  M.note("mic: helper ended, code", code)
  local mine = {}
  for id, job in pairs(jobs) do if job.helper == h then table.insert(mine, id) end end
  if h == ready then
    ready = nil
    if now() - h.born > 30 then fails = 0 end
    fails = fails + 1
    openSoon(RETRY[math.min(fails, #RETRY)])
  end
  for _, id in ipairs(mine) do lose(id, code == 2 and "none" or "dropped") end
end

local function run(...)
  local args = { "--key", tostring(M.keyCode), ... }
  local h = { sent = 0, waiting = {}, open = false, born = now(), lines = 0 }
  local buf = ""
  local function read(out)
    buf = buf .. (out or "")
    while true do                      -- output arrives in arbitrary pieces
      local line, rest = buf:match("^([^\n]*)\n(.*)$")
      if not line then break end
      buf = rest
      -- an error here must not escape: Hammerspoon would stop listening to the helper for good
      local ok, err = xpcall(heard, debug.traceback, h, line)
      if not ok then M.note("ERROR", err); print("ArcherDictation: " .. err) end
    end
    return true
  end
  h.task = hs.task.new(M.program, function(code, out) read(out); ended(h, code) end,
    function(_, out) return read(out) end, args)
  if not h.task or not h.task:start() then return nil end
  return h
end

open = function()
  retry = nil
  if keep and not ready then ready = run("--memory", tostring(M.memory)) end
end

---------------------------------------------------------------- for the rest of the program

-- back = how many seconds ago the recording should begin
function M.start(id, path, back, afresh)
  if ready and not afresh and stuck(ready) then replaceReady(1) end
  local h = not afresh and ready and not ready.idle and ready or run("--ondemand")
  if not h then return M.onLost(id, "missing") end
  jobs[id] = { helper = h }
  send(h, string.format("start %d %.2f %s", id, back, path))
  -- one that's still opening, just after the Mac wakes up, gets as long as a new one would
  wait(id, h == ready and h.open and START_WAIT or OPEN_WAIT, function()
    if h ~= ready then return lose(id, "slow") end
    M.note("mic: helper isn't answering, opening another")
    jobs[id] = nil
    replaceReady(1)
    M.onReopening(id)
    M.start(id, path, 0, true)
  end)
end

function M.stop(id)
  local job = jobs[id]
  if not job then return end
  job.stopping = true
  send(job.helper, "stop " .. id)
  wait(id, job.helper.open and SAVE_WAIT or OPEN_WAIT, function() lose(id, "slow") end)
end

-- late = seconds since you really cancelled, so what you say next isn't thrown away too
function M.cancel(id, late)
  local job = jobs[id]
  if job and job.helper == ready then send(ready, string.format("cancel %d %.2f", id, late or 0)) end
  release(id)
end

function M.keepReady(on)
  keep = on
  if on then
    if not ready then openSoon(0) end
  elseif ready then
    if next(jobs) then ready.retire = true else replaceReady(0) end
  end
end

-- a mic can go quiet after sleep: swap in a fresh one as soon as it's free
function M.refresh()
  if not ready then return openSoon(0.3) end
  if next(jobs) then ready.retire = true else replaceReady(0.3) end
end

-- Call every second. A helper that stops sending sound levels part-way has frozen, so
-- say so now rather than let you keep talking. It counts checks, not seconds, because
-- after Hammerspoon itself was held up the levels are only waiting to be read.
function M.watch()
  for id, job in pairs(jobs) do
    if job.open and not job.stopping then
      if job.helper.lines ~= job.seen then job.seen, job.silent = job.helper.lines, 0 else job.silent = job.silent + 1 end
      if job.silent >= SILENT then return lose(id, "dropped") end
    end
  end
end

-- call now and then: replaces a helper that has stopped answering before you need it
function M.check()
  if not ready or next(jobs) then return end
  if stuck(ready) then
    M.note("mic: helper stopped answering, opening another")
    replaceReady(0)
  elseif ready.open or ready.idle then
    send(ready, "ping")
  end
end

-- done(yes): may it use the mic? Hammerspoon itself doesn't hear about it until it's opened again
-- if you switch the mic on in System Settings. A new helper knows at once.
function M.allowed(done)
  M._check = hs.task.new(M.program, function(_, out) done((out or ""):match("^yes") ~= nil) end, { "--allowed" })
  M._check:start()
end

function M.isOpen() return ready ~= nil and ready.open end
function M.name() return ready and ready.name end

return M
