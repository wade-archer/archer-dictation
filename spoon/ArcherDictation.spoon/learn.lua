-- Learns from your corrections.
--
-- After a dictation is pasted, that text box is watched until a minute after
-- your last dictation into it. If you fix a word you dictated (e.g. "Jon" ->
-- "John"), even in an earlier chunk, the fix is added to corrections.txt. Every
-- later dictation gets that fix, and the right word is handed to Whisper as a hint.
--
-- Everything stays on this Mac. Only the correction pairs are saved, never the
-- text of what you wrote. Password fields are never read.

local L = {
  busy = function() return false end,   -- are you talking right now?
  note = function(...) end,             -- debug log
}
local confirm = dofile(hs.spoons.scriptPath() .. "confirm.lua")

local FILE, lev, letters      -- set by L.setup
local WATCH_SECS   = 60
local POLL         = 0.75
local SETTLE_POLLS = 4        -- about 3 seconds without typing counts as "done editing"
local MAX_WORDS    = 400
local WORD_LIST    = "/usr/share/dict/words"

local now = hs.timer.secondsSinceEpoch

---------------------------------------------------------------- corrections file

local function load()
  local list = {}
  local f = io.open(FILE, "r")
  if not f then return list end
  for line in f:lines() do
    if not line:match("^%s*#") then
      local wrong, arrow, right = line:match("^%s*(.-)%s*([=~])>%s*(.-)%s*$")
      if wrong and wrong ~= "" and right ~= "" then
        local lw, lr = wrong:lower(), right:lower()
        -- a later line wins; a later reverse fix (B => A) cancels A => B
        for i = #list, 1, -1 do
          local c = list[i]
          if c.wrong:lower() == lw or (c.wrong:lower() == lr and c.right:lower() == lw) then
            table.remove(list, i)
          end
        end
        if lw ~= lr or wrong ~= right then
          table.insert(list, { wrong = wrong, right = right, hint = (arrow == "~") })
        end
      end
    end
  end
  f:close()
  return list
end

L.HEADER = "# Dictation corrections, learned when you fix a word after dictating.\n"
  .. "#   heard => should be   always replaced in new dictations\n"
  .. "#   heard ~> should be   only a hint to Whisper, because 'heard' is an everyday word\n"
  .. "# Edit or delete lines freely; later lines win.\n"

local function save(fix)
  local isNew = not hs.fs.attributes(FILE)
  local f = io.open(FILE, "a")
  if not f then return end
  if isNew then f:write(L.HEADER) end
  f:write(fix.wrong .. (fix.hint and " ~> " or " => ") .. fix.right .. "\n")
  f:close()
end

-- for the app's window: what's in the file, adding to it, and taking a line out again
L.list = load

function L.teach(wrong, right)
  local function tidy(s) return (s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
  wrong, right = tidy(wrong), tidy(right)
  if letters(wrong) == "" or right == "" or wrong == right or (wrong .. right):find("[=~]>") or wrong:find("^#") then return false end
  save({ wrong = wrong, right = right })
  return true
end

function L.forget(wrong)
  local f = io.open(FILE, "r")
  if not f then return false end
  local keep = {}
  for line in f:lines("L") do
    local w = not line:match("^%s*#") and line:match("^%s*(.-)%s*[=~]>")
    if not w or w:lower() ~= wrong:lower() then keep[#keep + 1] = line end
  end
  f:close()
  f = io.open(FILE .. ".new", "w")
  if not f then return false end
  local ok = f:write(table.concat(keep))
  return f:close() and ok and os.rename(FILE .. ".new", FILE) or false
end

local function phrasePattern(phrase)
  local parts = {}
  for word in phrase:gmatch("%S+") do
    local p = word:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    p = p:gsub("%a", function(c) return "[" .. c:lower() .. c:upper() .. "]" end)
    table.insert(parts, p)
  end
  return "%f[%w]" .. table.concat(parts, "%s+") .. "%f[%W]"
end

-- apply every learned fix to a new transcript
function L.apply(text)
  for _, c in ipairs(load()) do
    if not c.hint then
      text = text:gsub(phrasePattern(c.wrong), function(found)
        if found:find("^%u") and c.right:find("^%l") then        -- keep a sentence's capital
          return c.right:sub(1, 1):upper() .. c.right:sub(2)
        end
        return c.right
      end)
    end
  end
  return text
end

-- learned words to hand to Whisper as hints
function L.vocab()
  local seen, out = {}, {}
  local list = load()
  for i = #list, math.max(1, #list - 39), -1 do
    local r = list[i].right
    if not seen[r:lower()] then seen[r:lower()] = true; table.insert(out, r) end
  end
  if #out == 0 then return "" end
  return " " .. table.concat(out, ", ") .. "."
end

---------------------------------------------------------------- is it an everyday word?

-- looks a word up in the Mac's own word list, names and places included. It's in
-- alphabetical order, so halving finds a word in under a millisecond; reading it
-- all took 70 ms a time.
local known = {}
local function inWordList(w)
  if known[w] == nil then
    known[w] = false
    local f = io.open(WORD_LIST, "r")
    if f then
      local lo, hi = 0, f:seek("end")
      while hi - lo > 200 do
        local mid = (lo + hi) // 2
        f:seek("set", mid)
        f:read("l")                                  -- finish the line we landed in
        local line = f:read("l")
        if line and line:lower() < w then lo = mid else hi = mid end
      end
      f:seek("set", math.max(0, lo - 200))
      for line in f:lines() do
        line = line:lower()
        if line == w then known[w] = true; break end
        if line > w and f:seek() > hi + 200 then break end
      end
      f:close()
    end
  end
  return known[w]
end

-- also knows plurals and -ed/-ing forms ("letters", "waited", "baking")
local function isWord(w)
  w = w:lower():gsub("'s$", "")
  if inWordList(w) then return true end
  local stems = {}
  if w:match("ies$") then table.insert(stems, w:sub(1, -4) .. "y") end
  if w:match("es$") then table.insert(stems, w:sub(1, -3)) end
  if w:match("s$") then table.insert(stems, w:sub(1, -2)) end
  if w:match("ed$") then table.insert(stems, w:sub(1, -3)); table.insert(stems, w:sub(1, -2)) end
  if w:match("ing$") then table.insert(stems, w:sub(1, -4)); table.insert(stems, w:sub(1, -4) .. "e") end
  for _, s in ipairs(stems) do
    if #s >= 2 and inWordList(s) then return true end
  end
  return false
end

local function everyday(phrase)
  for w in phrase:gmatch("%S+") do if not isWord(w) then return false end end
  return true
end

---------------------------------------------------------------- is it a mishearing?

-- roughly how a word sounds: its consonants, with ones that sound alike treated as the same
local SAME = { b = "p", d = "t", g = "k", c = "k", q = "k", v = "f", z = "s", m = "n" }
local function sound(s)
  s = letters(s):gsub("^wr", "r"):gsub("^kn", "n"):gsub("ph", "f"):gsub("gh", ""):gsub("ck", "k")
    :gsub("c([eiy])", "s%1"):gsub("x", "ks")
  local out = ""
  for c in s:gsub("[aeiouyh]", ""):gmatch(".") do
    c = SAME[c] or c
    if c ~= out:sub(-1) then out = out .. c end
  end
  return out
end

local function soundsLike(a, b)
  a, b = sound(a), sound(b)
  if a == "" or b == "" then return false end
  return lev(a, b) / math.max(#a, #b) <= 0.25
end

local spot = {}
for row, keys in ipairs({ "qwertyuiop", "asdfghjkl", "zxcvbnm" }) do
  for i = 1, #keys do spot[keys:sub(i, i)] = { row, i + (row - 1) * 0.4 } end
end
local function besideOnKeyboard(a, b)
  local p, q = spot[a], spot[b]
  return p ~= nil and q ~= nil and math.abs(p[1] - q[1]) <= 1 and math.abs(p[2] - q[2]) <= 1
end

-- one key off, or two letters swapped: you mistyped, you weren't correcting
local function isTypo(w, r)
  if #w ~= #r then return false end
  local diffs = {}
  for i = 1, #w do if w:sub(i, i) ~= r:sub(i, i) then table.insert(diffs, i) end end
  local i, j = diffs[1], diffs[2]
  if #diffs == 1 then return besideOnKeyboard(w:sub(i, i), r:sub(i, i)) end
  return #diffs == 2 and j == i + 1 and w:sub(i, i) == r:sub(j, j) and w:sub(j, j) == r:sub(i, i)
end

-- Swapping these is grammar or a change of plan, not a word it misheard.
local COMMON = {}
for w in ([[there their theyre youre your where were would could should which whose right write through
  threw quite quiet these those about after every other than then monday tuesday wednesday thursday friday
  saturday sunday january february march april may june july august september october november december]]):gmatch("%a+") do
  COMMON[w] = true
end

-- Decide what to do about a word you changed. Returns the fix to learn, or nil.
-- prev/nxt are the unchanged words either side, if any.
local function judge(wrong, right, prev, nxt)
  local lw, lr = letters(wrong), letters(right)
  if wrong == right or lw == "" or lr == "" or COMMON[lr] then return nil end
  if lw:gsub("%d", "") == lr:gsub("%d", "") and lw ~= lr then return nil end      -- page 14 -> page 15
  local capital = right:find("^%u") ~= nil
  local special = right:sub(2):find("[%u%d]") ~= nil                              -- NASA, YouTube, iPhone
  local real = everyday(wrong)                                                    -- so never swapped everywhere
  local always = { wrong = wrong, right = right }
  local hint = { wrong = wrong, right = right, hint = true }

  if lw == lr then                          -- only capitals or spacing changed: youtube -> YouTube
    if (special and (not real or wrong:find(" "))) or (capital and not real and #lr >= 4) then return always end
    return nil
  end

  if not (capital or special) and #lr < 5 then return nil end                     -- to -> too, him -> her
  if lev(lw, lr) / math.max(#lw, #lr) > 0.67 then return nil end                  -- a different word altogether
  if lw:find(lr, 1, true) == 1 then return nil end                                -- cut short: still editing
  local longer = lr:find(lw, 1, true) == 1                                        -- Rob -> Robert
  if longer and not capital then return nil end                                   -- letter -> letters
  if not real and not longer then return always end

  -- One word of a name (Gulf Coast -> Gold Coast): learn the pair, so only that name changes.
  local function name(x) return x and x.a.core:find("^%u") and x.b.core:find("^%u") end
  if capital and nxt and nxt.b.core:find("^%u") and (wrong:find("^%u") or not name(nxt)) then
    return { wrong = wrong .. " " .. nxt.a.core, right = right .. " " .. nxt.b.core }
  end
  if capital and wrong:find("^%u") and name(prev) and not prev.first then
    return { wrong = prev.a.core .. " " .. wrong, right = prev.b.core .. " " .. right }
  end

  if longer then return hint end
  if not everyday(right) then
    if isTypo(lw, lr) then return nil end                                         -- you -> yoi
    return wrong:find(" ") and (capital or special) and always or hint            -- ice cloud -> iCloud
  end
  if (capital and not wrong:find("^%u")) or soundsLike(wrong, right) then return hint end
  return nil                                -- standing -> sitting: you changed your mind
end

---------------------------------------------------------------- comparing text

local function tokens(s)
  local t = {}
  for raw in s:gmatch("%S+") do
    local core = raw:gsub("^%p+", ""):gsub("%p+$", "")
    if core ~= "" then
      table.insert(t, { raw = raw, core = core, key = core:lower() })
      if #t >= MAX_WORDS then break end
    end
  end
  return t
end

-- word-level diff: list of {same=true,a,b} or {dels={...}, ins={...}}
local function diff(a, b)
  local n, m = #a, #b
  local dp = {}
  for i = 0, n do
    dp[i] = {}
    for j = 0, m do dp[i][j] = 0 end
  end
  for i = n - 1, 0, -1 do
    for j = m - 1, 0, -1 do
      if a[i + 1].key == b[j + 1].key then
        dp[i][j] = dp[i + 1][j + 1] + 1
      else
        dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1])
      end
    end
  end
  local out, cur, i, j = {}, nil, 0, 0
  local function flush() if cur then table.insert(out, cur); cur = nil end end
  while i < n or j < m do
    if i < n and j < m and a[i + 1].key == b[j + 1].key then
      flush()
      table.insert(out, { same = true, a = a[i + 1], b = b[j + 1], ai = i + 1 })
      i, j = i + 1, j + 1
    elseif j < m and (i == n or dp[i][j + 1] >= dp[i + 1][j]) then
      cur = cur or { dels = {}, ins = {}, ai = i + 1 }
      table.insert(cur.ins, b[j + 1]); j = j + 1
    else
      cur = cur or { dels = {}, ins = {}, ai = i + 1 }
      table.insert(cur.dels, a[i + 1]); i = i + 1
    end
  end
  flush()
  return out
end

local function join(list)
  local t = {}
  for _, x in ipairs(list) do table.insert(t, x.core) end
  return table.concat(t, " ")
end

-- the fixes between two versions of some text
function L.findFixes(before, after)
  local a = tokens(before)
  local blocks = diff(a, tokens(after))
  local function startsSentence(i) return i == 1 or a[i - 1].raw:find("[%.!?]$") ~= nil end
  local fixes = {}
  for k, blk in ipairs(blocks) do
    local wrong, right
    if blk.same then
      wrong, right = blk.a.core, blk.b.core
    elseif #blk.dels >= 1 and #blk.dels <= 3 and #blk.ins >= 1 and #blk.ins <= 3 then
      wrong, right = join(blk.dels), join(blk.ins)
    end
    if wrong and wrong ~= right then
      local prev, nxt = blocks[k - 1], blocks[k + 1]
      if prev and prev.same then prev.first = startsSentence(prev.ai) else prev = nil end
      if not (nxt and nxt.same) then nxt = nil end
      local fix = judge(wrong, right, prev, nxt)
      if fix then table.insert(fixes, fix) end
    end
  end
  return fixes
end

---------------------------------------------------------------- watching the text box

local watch          -- the box being watched, and what was dictated into it

-- the changed middle of two versions of the box, with a few words either side
local function changedParts(a, b)
  local n = math.min(#a, #b)
  local h = 0
  while h < n and a:byte(h + 1) == b:byte(h + 1) do h = h + 1 end
  local t = 0
  while t < n - h and a:byte(#a - t) == b:byte(#b - t) do t = t + 1 end
  local keep = math.max(0, h - 40)
  while keep > 0 and not a:sub(keep, keep):match("%s") do keep = keep - 1 end
  local cut = math.max(0, t - 40)
  while cut > 0 and not a:sub(#a - cut + 1, #a - cut + 1):match("%s") do cut = cut - 1 end
  return a:sub(keep + 1, #a - cut), b:sub(keep + 1, #b - cut)
end

-- was this phrase part of something you dictated (not something you typed)?
local function wasDictated(s, phrase)
  phrase = phrase:lower()
  for _, d in ipairs(s.dictated) do
    if d:lower():find(phrase, 1, true) then return true end
  end
  return false
end

-- compare the box now with how it was; show the note for any fixes found
local function check(s, text)
  if not text or text == s.baseline then return end
  local before, after = changedParts(s.baseline, text)
  s.baseline = text            -- later fixes are compared with this version
  local fixes = {}
  for _, fix in ipairs(L.findFixes(before, after)) do
    if wasDictated(s, fix.wrong) then table.insert(fixes, fix) end
  end
  L.note("learn: fixes found", #fixes)
  if #fixes > 0 then confirm.show(fixes, save) end    -- only ones you don't cross out get saved
end

-- stop watching the current text box (after a last look for fixes)
local function finalize()
  if not watch then return end
  local s = watch
  watch = nil
  s.timer:stop()
  check(s, s.stable)
end

local function poll()
  if L.busy() then             -- still dictating: leave the app alone, and keep watching after
    watch.deadline = math.max(watch.deadline, now() + WATCH_SECS)
    return
  end
  local v = watch.box:read()
  -- only trust text that has sat still for a moment (not half-typed words)
  if v and v == watch.prev then
    watch.stable = v
    watch.still = watch.still + 1
    if watch.still == SETTLE_POLLS then check(watch, v) end
  else
    watch.still = 0
  end
  watch.prev = v
  if now() > watch.deadline then finalize() end
end

-- just before new text goes in: pick up fixes made since the last lot
function L.before(box)
  if watch and box and box.value and watch.box:is(box) then check(watch, box.value) else finalize() end
end

-- new text has landed in this box, which now says `value`
function L.landed(box, value, text)
  if not (watch and watch.box:is(box)) then
    finalize()
    watch = { box = box, dictated = {} }
    watch.timer = hs.timer.new(POLL, poll, true):start()
  end
  table.insert(watch.dictated, text)
  if #watch.dictated > 20 then table.remove(watch.dictated, 1) end
  watch.baseline, watch.prev, watch.stable, watch.still = value, value, value, 0
  watch.deadline = now() + WATCH_SECS
end

-- Return often sends the message and clears the box, so look first. Only the look
-- happens here; comparing waits a moment, so the key press isn't held up.
function L.returnPressed()
  if not watch then return end
  local s, v = watch, watch.box:read()
  s.later = hs.timer.doAfter(0.01, function() check(s, v) end)
end

function L.stop() if watch then watch.timer:stop(); watch = nil end end

function L.setup(options)
  FILE, lev, letters = options.file, options.lev, options.letters
  L.file = FILE
end

L.isWord, L.soundsLike, L.confirm = isWord, soundsLike, confirm     -- for tests
return L
