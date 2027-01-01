-- Cuts a long recording into pieces at its pauses, and leaves the long silences out.
--
-- Whisper listens to 30 seconds at a time. Words went missing where one stretch met
-- the next, and in a long silence it made up a sentence, sometimes over and over. A
-- piece that fits in one stretch, with someone talking in it, has neither problem.
--
-- It goes by the loudness readings the mic helper sends while it records. Each reading
-- covers one step: 1024 samples, about a fifteenth of a second.

local P = { LONGEST = 28 }              -- seconds in one piece, at most

local STEP    = 2048                    -- bytes in a step (WINDOW in dictation-mic.swift, 2 bytes a sample)
local HEADER  = 44                      -- bytes before the sound starts in a WAV file
local RATE    = 32000 / STEP            -- steps in a second
local MOST    = math.floor(P.LONGEST * RATE)
local LEAST   = math.floor(8 * RATE)    -- a piece is at least this long, so there's a choice of pauses
local SILENCE = math.floor(2 * RATE)    -- quiet for longer than this is left out...
local EDGE    = math.floor(0.5 * RATE)  -- ...except this much at each end
local ABOVE   = 6                       -- this much louder than the room, in dB: something's happening
local FAINT   = -75                     -- quieter than any room: the mic itself went silent

-- the start of a WAV file with this many bytes of sound
function P.header(bytes)
  return string.pack("<c4I4c4c4I4I2I2I4I4I2I2c4I4", "RIFF", 36 + bytes, "WAVE", "fmt ", 16, 1, 1,
    16000, 32000, 2, 16, "data", bytes)
end

-- Evens the readings out, because a room is never perfectly steady, and finds the quiet ones.
-- The first moments have no reading (they're from before the key went down): never quiet.
local function listen(levels, steps)
  local before = math.max(0, steps - #levels)
  local even, room = {}, 0
  for i = 1, #levels do
    local sum, n = 0, 0
    for j = math.max(1, i - 2), math.min(#levels, i + 2) do sum, n = sum + math.max(levels[j], FAINT), n + 1 end
    even[before + i] = sum / n
    room = math.min(room, sum / n)
  end
  local quiet = {}
  for i = 1, steps do quiet[i] = even[i] ~= nil and even[i] < room + ABOVE end
  return even, quiet
end

-- the steps worth hearing: everything but the middle of a long silence
local function worthHearing(quiet, steps)
  local keep, i = {}, 1
  while i <= steps do
    local last = i
    while quiet[i] and quiet[last + 1] do last = last + 1 end
    local long = quiet[i] and last - i + 1 > SILENCE
    for k = i, last do
      local nearStart, nearEnd = k < i + EDGE and i > 1, k > last - EDGE and last < steps
      if not long or nearStart or nearEnd then keep[#keep + 1] = k end
    end
    i = last + 1
  end
  return keep
end

-- where to end the piece that begins at `from`: the middle of the longest pause, or
-- failing that the quietest moment
local function bestCut(keep, from, even, quiet)
  local first, last = from + LEAST, math.min(from + MOST - 1, #keep - LEAST // 2)
  local cut, longest, run = nil, 2, 0
  for i = first, last do
    run = quiet[keep[i]] and run + 1 or 0
    if run > longest then longest, cut = run, i - run // 2 end
  end
  if cut then return cut end
  local lowest = math.huge
  for i = (first + last) // 2, last do
    local db = even[keep[i]] or 0
    if db <= lowest then lowest, cut = db, i end
  end
  return cut
end

-- Returns the pieces to listen to, in order. Each is a list of { from, to } steps.
function P.plan(levels, steps)
  local even, quiet = listen(levels, steps)
  local keep = worthHearing(quiet, steps)
  local pieces, from = {}, 1
  while from <= #keep do
    local to = #keep - from + 1 > MOST and bestCut(keep, from, even, quiet) or #keep
    local piece = { peak = -100, steps = to - from + 1 }
    for i = from, to do
      local k, range = keep[i], piece[#piece]
      if range and range.to == k - 1 then range.to = k else piece[#piece + 1] = { from = k, to = k } end
      piece.peak = math.max(piece.peak, levels[k - (steps - #levels)] or -100)
    end
    pieces[#pieces + 1] = piece
    from = to + 1
  end
  return pieces
end

-- The pieces of a recording, ready for P.save, or nil if it's short enough to do in one go.
function P.pieces(rec)
  if not rec.levels or #rec.levels == 0 or (rec.seconds or 0) <= P.LONGEST then return nil end
  local size = (hs.fs.attributes(rec.path) or {}).size or 0
  return P.plan(rec.levels, math.max(#rec.levels, (size - HEADER) // STEP))
end

-- Writes one piece of the recording `source` as a file of its own. True if it worked.
function P.save(source, piece, target)
  local f = io.open(source, "rb")
  if not f then return false end
  local sound = {}
  for _, range in ipairs(piece) do
    f:seek("set", HEADER + (range.from - 1) * STEP)
    sound[#sound + 1] = f:read((range.to - range.from + 1) * STEP) or ""
  end
  f:close()
  sound = table.concat(sound)
  local out = io.open(target, "wb")
  if not out then return false end
  local ok = out:write(P.header(#sound), sound)
  return out:close() == true and ok ~= nil and #sound > 0
end

return P
