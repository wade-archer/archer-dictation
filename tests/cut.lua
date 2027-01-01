-- Cuts up a real recording the way the program does, for long_test.py.
--   lua cut.lua <folder of split.lua> <recording> <its loudness readings> <start of the names for the pieces>
hs = { fs = { attributes = function(p) local f = io.open(p, "rb"); if not f then return nil end; local n = f:seek("end"); f:close(); return { size = n } end } }
local split = dofile(arg[1] .. "/split.lua")
local levels = {}; for l in io.lines(arg[3]) do levels[#levels + 1] = tonumber(l) end
local rec = { path = arg[2], levels = levels, seconds = (hs.fs.attributes(arg[2]).size - 44) / 32000 }
for i, piece in ipairs(split.pieces(rec) or { { { from = 1, to = math.huge }, whole = true } }) do
  local to = piece.whole and arg[2] or arg[4] .. i .. ".wav"
  if not piece.whole then assert(split.save(arg[2], piece, to)) end
  print(to)
end
