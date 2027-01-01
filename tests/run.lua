-- Runs every scenario against the program in ../spoon. Needs a plain Lua 5.4:
--   lua run.lua <folder of this file> <scratch folder> [part of a scenario's name]
--   lua run.lua <folder of this file> <scratch folder> "" until-one-fails [name of the one to try first]
local T, SCRATCH, ONLY = arg[1] .. "/", arg[2], arg[3] ~= "" and arg[3] or nil
local UNTIL, FIRST = arg[4] == "until-one-fails", arg[5]
local SPOON = T .. "../spoon/ArcherDictation.spoon/"
local AS_APP = os.getenv("AS_APP")               -- the way Archer Dictation.app runs it, instead of Hammerspoon
local Sim = dofile(T .. "sim.lua")

-- a pretend Mac with dictation installed and running. before(s) can change it first.
function Mac(name, settings, before)
  local s = Sim.new({ home = SCRATCH .. "/" .. name })
  s.src = SPOON
  s.base = s.home .. "/Library/Application Support/Archer Dictation"
  local sub = "Library/Application Support/Archer Dictation/"
  s.file(sub .. "bin/dictation-mic"); s.file(sub .. "bin/Transcriber.app/Contents/MacOS/whisper-cli")
  s.file(sub .. "models/ggml-large-v3-turbo-q5_0.bin"); s.file(sub .. "settings.json", "{}")
  s.file(sub .. "words.txt", "Archer Works\nByron Bay\nFinal Cut Pro\n")
  if AS_APP then
    s.hs.appName = "Archer Dictation"
    s.hs.openSettings = function(page) s.page = page end
    s.hs.quit = function() s.quits = (s.quits or 0) + 1 end
  end
  local set = { keepReady = true, history = false, key = "fn", setUp = true, log = true }
  for k, v in pairs(settings or {}) do set[k] = v end
  s.json[s.base .. "/settings.json"] = set
  function s.boot() s.spoon = s.load(SPOON .. "init.lua"); s.spoon:start() end
  if before then before(s) end
  s.trusted = s.access
  s.boot(); s.run(4)
  if not before then s.alerts = {} end
  function s.logText() return s.read(sub .. "log.txt") end
  return s
end

if arg[4] == "library" then return end
local good, bad = 0, 0
local list = dofile(T .. "scenarios.lua")
if FIRST then for i, sc in ipairs(list) do if sc.name == FIRST then table.insert(list, 1, table.remove(list, i)); break end end end
for i, sc in ipairs(list) do
  if not ONLY or sc.name:find(ONLY, 1, true) then
    local s = Mac("new" .. i, sc.settings, sc.before)
    local ok, problem = xpcall(sc.run, debug.traceback, s)
    if not ok then problem = "TEST ERROR " .. problem end
    -- faults the program caught itself are written to its log
    local fault = #s.errors > 0 and s.errors[1] or (not sc.name:find("unexpected error") and s.logText():match("ERROR[^\n]*"))
    if fault then problem = (problem and problem .. "\n        " or "") .. "fault: " .. fault end
    s.clearUp()
    if #s.dropped > 0 then problem = (problem and problem .. "\n        " or "") .. "let go of something still in use: " .. table.concat(s.dropped, ", ") end
    if problem then bad = bad + 1; print("FAIL  " .. sc.name .. "\n        " .. problem); if ONLY then print(s.logText()) end
    else good = good + 1; print("ok    " .. sc.name) end
    s.spoon:stop(); s.done()
    if UNTIL and bad > 0 then break end
  end
end
print(string.format("\n%d right, %d wrong", good, bad))
