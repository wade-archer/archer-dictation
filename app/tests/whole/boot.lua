-- The app's own start file, on a pretend keyboard and text box. The tests in whole.swift press the key and read the box.
local HERE = debug.getinfo(1, "S").source:match("^@(.*/)")
local P, now = dofile(HERE .. "../pretend.lua"), mac.clock
local app = dofile(mac.facts.programs .. "/../Lua/boot.lua")
local function fn(down)
  P.taps[1].fn({ getKeyCode = function() return 63 end, rawFlags = function() return down and 0x800000 or 0 end, getFlags = function() return { fn = down } end,
    timestamp = function() return now() end, getProperty = function() return 0 end, getCharacters = function() return "" end })
end
app.press, app.release = function() fn(true) end, function() fn(false) end
app.typed = function() local t = P.box.text; P.box.text = ""; return t end
return app
