-- Turns a recording into text with whisper.cpp, on this Mac.

local S = {
  program = nil, model = nil,       -- paths
  checker = nil,                    -- path of speech-check, which says whether anyone spoke
  scratch = nil,                    -- path for the short silent file used by warm()
  lastRun = 0,
  note = function(...) end,         -- debug log
}

local split = dofile(hs.spoons.scriptPath() .. "split.lua")

local THREADS  = "4"
local LIMIT    = 30      -- seconds allowed on top of the length of the recording
local WARMING  = 180     -- seconds allowed for getting the engine ready, which can be slow the first time
local PATIENCE = 12      -- but a dictation only waits this long for that
local FEW      = 3       -- this many words or fewer might be made up, so check someone spoke
local SPEECH   = 0.3     -- real speech scores 0.5 to 1, clicks and noise under 0.25
local CHECK    = 10      -- seconds allowed for that check
local FAINT_DB = -40     -- quieter than normal talking

local now = hs.timer.secondsSinceEpoch

---------------------------------------------------------------- text helpers

local function letters(s) return (s:lower():gsub("[^%w]", "")) end
S.letters = letters

-- how many single-letter changes turn one word into another
function S.lev(s, t)
  local m, n = #s, #t
  if m == 0 then return n end
  if n == 0 then return m end
  local prev = {}
  for j = 0, n do prev[j] = j end
  for i = 1, m do
    local cur, si = { [0] = i }, s:sub(i, i)
    for j = 1, n do
      local cost = (si == t:sub(j, j)) and 0 or 1
      cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
    end
    prev = cur
  end
  return prev[n]
end

local function words(s)
  local t = {}
  for w in s:lower():gmatch("[%w']+") do table.insert(t, w) end
  return t
end

-- Whisper describes sounds in brackets: [BLANK_AUDIO], (music), (keyboard clicking)
local SOUNDS = { "music", "silence", "typing", "click", "keyboard", "sigh", "cough", "laugh", "breath", "sniff",
  "applause", "inaudible", "indistinct", "unintelligible", "beep", "buzz", "humming", "footsteps" }

local function isSound(bracketed)
  local s = bracketed:lower()
  if #words(s) > 3 then return false end
  for _, w in ipairs(SOUNDS) do if s:find(w, 1, true) then return true end end
  return false
end

function S.clean(text)
  text = text:gsub("%[[^%]]*%]", " ")
  if not text:gsub("%([^%)]*%)", ""):find("%w") then return "" end    -- only brackets, or a lone "."
  text = text:gsub("%([^%)]*%)", function(b) if isSound(b) then return " " end end)
  return (text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Whisper learned from video subtitles and makes these up from faint noise.
local MADE_UP = { ["thank you"] = true, ["thank you very much"] = true, ["you"] = true, ["bye"] = true,
  ["thanks for watching"] = true, ["thank you for watching"] = true }

local function madeUp(text) return MADE_UP[table.concat(words(text), " ")] == true end

-- Given near-silence, Whisper often just repeats its hint list. True when the
-- text is nothing but hint words, in the same order.
local function isHintEcho(text, hints)
  local tw, hw = words(text), words(hints)
  if #tw == 0 or #tw > #hw then return false end
  for start = 1, #hw - #tw + 1 do
    local same = true
    for i = 1, #tw do
      if hw[start + i - 1] ~= tw[i] then same = false; break end
    end
    if same then return true end
  end
  return false
end

local function similar(a, b)
  a, b = letters(a), letters(b)
  if a == "" or b == "" then return false end
  return S.lev(a, b) / math.max(#a, #b) <= 0.6
end

---------------------------------------------------------------- running it

-- done(text), or done(nil) if it failed or took too long
local function listen(rec, hints, again, done)
  local args = { "-m", S.model, "-f", rec.path, "-l", "en", "-nt", "-np", "-t", THREADS }
  if hints ~= "" then table.insert(args, "--prompt"); table.insert(args, hints) end
  if again then table.insert(args, "-nf") end          -- no second guesses, so it can't go round in circles
  local over, timer, began = false, nil, now()
  local function finish(text, why)
    if over then return end
    over = true
    if timer then timer:stop() end
    S.lastRun = now()
    S.note(string.format("engine: %.2f s%s", now() - began, why and (", " .. why) or ""))
    done(text)
  end
  local task = hs.task.new(S.program, function(code, out, err)
    if code == 0 then return finish(S.clean(out or "")) end
    if not over then print("ArcherDictation: the speech engine failed: " .. tostring(err):sub(-400)) end
    finish(nil, "failed, code " .. tostring(code))
  end, args)
  if not task or not task:start() then return finish(nil, "couldn't start") end
  timer = hs.timer.doAfter(rec.limit or LIMIT + (rec.seconds or 0), function()
    task:terminate()
    finish(nil, "took too long")
  end)
  rec.task, rec.timer = task, timer
end

-- Whisper will make something of anything: given only a key click it says "Thank you."
-- or repeats your word list. So when it heard very little, ask macOS if anyone spoke.
local function spoken(rec, text, done)
  local over, timer = false, nil
  local function finish(yes, why)
    if over then return end
    over = true
    if timer then timer:stop() end
    S.note("speech check:", why)
    done(yes)
  end
  local function unsure() finish(not (madeUp(text) and rec.peak < FAINT_DB), "couldn't tell") end
  local task = hs.task.new(S.checker, function(code, out)
    local score = code == 0 and tonumber((out or ""):match("speech ([%d.]+)"))
    if score then finish(score >= SPEECH, score) else unsure() end
  end, { rec.path })
  if not task or not task:start() then return unsure() end
  timer = hs.timer.doAfter(CHECK, function() task:terminate(); unsure() end)
  rec.task, rec.timer = task, timer
end

-- one recording that fits in one go. done(text): "" = nothing was said, nil = it couldn't be done
local function short(rec, hints, done)
  listen(rec, hints, false, function(text)
    if not text then
      return listen(rec, "", true, function(second)      -- once more, plainly
        done(second and madeUp(second) and "" or second)
      end)
    end
    local echo = isHintEcho(text, hints)
    local doubtful = echo or madeUp(text) or #words(text) <= FEW or rec.peak < FAINT_DB
    if text == "" or not doubtful then return done(text) end
    spoken(rec, text, function(yes)
      if not yes then return done("") end
      if not echo then return done(text) end
      -- Only your own word list came back. Listen again without it: if it sounds
      -- the same you really said it, otherwise trust the second hearing.
      listen(rec, "", true, function(second)
        if not second or second == "" or madeUp(second) then return done("") end
        done(similar(text, second) and text or second)
      end)
    end)
  end)
end

-- a long one: piece by piece, each written to a file of its own while it's needed
local function long(rec, pieces, hints, done)
  local texts = {}
  local function nextPiece(i)
    local piece = pieces[i]
    if not piece then return done(table.concat(texts, " ")) end
    local path = rec.path:gsub("%.wav$", "") .. "-" .. i .. ".wav"
    if not split.save(rec.path, piece, path) then os.remove(path); return done(nil) end
    short({ path = path, seconds = piece.steps * 0.064, peak = piece.peak }, hints, function(text)
      os.remove(path)
      if not text then return done(nil) end
      if text ~= "" then texts[#texts + 1] = text end
      nextPiece(i + 1)
    end)
  end
  S.note(string.format("engine: %.0f s in %d pieces", rec.seconds, #pieces))
  nextPiece(1)
end

-- If the engine is being made ready, wait for that: it's nearly there, and it's faster than
-- doing both at once. But not for long, in case it's stuck.
local warming, after = false, nil
local function whenReady(go)
  if not warming then return go() end
  local timer
  after = function() after = nil; timer:stop(); go() end
  timer = hs.timer.doAfter(PATIENCE, function() if after then after() end end)
end

-- rec: path, seconds, peak (loudest moment, dB), levels (every loudness reading).
-- hints: words to listen out for. done(text): "" = nothing was said, nil = it couldn't be done
function S.transcribe(rec, hints, done)
  whenReady(function()
    local pieces = split.pieces(rec)
    if pieces then long(rec, pieces, hints, done) else short(rec, hints, done) end
  end)
end

-- Run once on silence, so the first real dictation doesn't wait. macOS prepares
-- the engine's graphics code the first time, which takes about 10 seconds.
function S.warm()
  if warming then return end
  local f = io.open(S.scratch, "wb")
  if not f then return end
  f:write(split.header(16000), string.rep("\0", 16000))              -- half a second
  f:close()
  warming = true
  listen({ path = S.scratch, limit = WARMING }, "", true, function()
    warming = false
    os.remove(S.scratch)
    if after then after() end
  end)
end

return S
