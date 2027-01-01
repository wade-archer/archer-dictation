-- A pretend keyboard, text box and permissions for the app's own layer, so nothing of yours is read or typed into.
local mac = mac
local P = { box = { text = "", role = "AXTextArea" }, taps = {}, pressed = 0 }
local box, element = P.box, { setTimeout = function(s) return s end, setAttributeValue = function() return false end, isAttributeSettable = function() return true end }
function element:attributeValue(what)
  if what == "AXFocusedUIElement" then return element elseif what == "AXRole" then return box.role elseif what == "AXValue" then return box.text end
end
mac.axSystem, mac.axApp = function() return element end, function() return element end
mac.front = function() return { bundle = "com.example.pretend", pid = 1 } end
mac.accessibility, mac.microphone = function() return true end, function() return true end
mac.tap = function(types, fn) local t = { fn = fn, on = false }; function t:start() t.on = true; return t end; function t:stop() t.on = false; return t end; function t:isEnabled() return t.on end; P.taps[#P.taps + 1] = t; return t end
mac.newKey = function(mods, code, down)
  return { setProperty = function(self, _, mark) self.mark = mark; return self end, post = function(self)
    if down and mods[1] == "cmd" and code == mac.keyFor("v") then P.pressed = P.pressed + 1; box.text = box.text .. mac.getClip() end
  end }
end
return P
