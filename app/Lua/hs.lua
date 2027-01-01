-- The dictation program was written for Hammerspoon. This gives it the few parts of
-- Hammerspoon it uses, made from the app's own functions (the table "mac"), so the very
-- same program runs in both, and every test of it counts for the app too.

local mac = mac
local hs = {}

hs.appName = mac.facts.name
hs.openSettings, hs.quit, hs.relaunch = mac.openSettings, mac.quit, mac.relaunch
hs.autoLaunch = function() end           -- the app looks after this itself
hs.closePreferences = function() end

hs.timer = {
  new = mac.timer,                                                                   -- seconds, function, carry on after a fault
  doEvery = function(seconds, fn) return mac.timer(seconds, fn):start() end,
  doAfter = function(seconds, fn) return mac.timer(seconds, fn, false, true):start() end,
  secondsSinceEpoch = mac.time,
  absoluteTime = mac.clock,
}

hs.task = { new = mac.task }

local n = mac.keyNumbers
hs.eventtap = { new = mac.tap, event = {
  types = { keyDown = n.keyDown, keyUp = n.keyUp, flagsChanged = n.flagsChanged },
  properties = { eventSourceUserData = n.userData, keyboardEventAutorepeat = n["repeat"] },
  rawFlagMasks = { secondaryFn = n.fnMask, deviceRightAlternate = n.rightOptionMask },
  newKeyEvent = mac.newKey,
} }
hs.keycodes = { map = setmetatable({}, { __index = function(_, character) return mac.keyFor(character) end }) }

hs.pasteboard = {
  getContents = mac.getClip, setContents = mac.setClip, changeCount = mac.clipCount, clearContents = mac.clearClip,
  allContentTypes = mac.clipTypes,
  readURL = function() end,              -- not needed: readAllData keeps every item, files too
  readAllData = function() local all = mac.keepClip(); return all and { everything = all } or {} end,
  writeAllData = function(data) if data.everything then return mac.restoreClip(data.everything) end return mac.writeClip(data) end,
}

hs.application = { frontmostApplication = function()
  local front = mac.front()
  return front and { bundleID = function() return front.bundle end, pid = function() return front.pid end }
end }
hs.axuielement = {
  systemWideElement = mac.axSystem,
  applicationElement = function(app) return mac.axApp(app:pid()) end,
}

---------------------------------------------------------------- what you see

hs.screen = { mainScreen = function() return { frame = mac.screen } end }

hs.styledtext = {
  new = mac.styled,
  defaultFonts = { system = { name = "system" }, boldSystem = { name = "bold system" } },
  lineStyles = { single = 1 },
}
hs.drawing = { getTextDrawingSize = function(text, style)
  local w, h = mac.textSize(text, style and style.font, style and style.size)
  return { w = w, h = h }
end }

local Canvas = {}

-- canvas[3] = { … } makes a shape, canvas[3].text = "…" changes it
local function put(self, i, shape)
  local real = self.real
  real:put(i, shape)
  self.shapes[i] = setmetatable({}, { __index = shape, __newindex = function(_, what, value)
    shape[what] = value
    real:set(i, what, value)
  end })
end

local meta = {
  __index = function(self, k) if type(k) == "number" then return rawget(self, "shapes")[k] end return Canvas[k] end,
  __newindex = put,
}

function Canvas:appendElements(...)
  for _, shape in ipairs({ ... }) do
    if shape.type then put(self, #self.shapes + 1, shape) else self:appendElements(table.unpack(shape)) end
  end
end
function Canvas:frame(f) self.real:frame(f.x, f.y, f.w, f.h) end
function Canvas:transformation(scale) self.real:scale(scale) end
function Canvas:alpha(a) self.real:alpha(a) end
function Canvas:show(fade) self.real:show(fade) end
function Canvas:hide() self.real:hide() end
function Canvas:delete(fade) self.real:delete(fade) end
function Canvas:canvasMouseEvents(down, up, enterExit) self.real:events(down, up, enterExit) end
function Canvas:mouseCallback(fn) self.real:mouse(function(what, id) fn(self, what, id) end) end
function Canvas:imageFromCanvas() return self.real:picture() end
function Canvas:level() end              -- always above everything,
function Canvas:behaviorAsLabels() end   -- on every space,
function Canvas:clickActivating() end    -- and never in the way of the app you're using

hs.canvas = {
  new = function(f) return setmetatable({ real = mac.canvas(f.x, f.y, f.w, f.h), shapes = {} }, meta) end,
  matrix = { scale = function(by) return by end },
  windowLevels = {},
}

hs.menubar = { new = mac.menu }

-- a message in the middle of the screen, a little way up. A second one goes above the first.
local alerts = {}
local PAD, WIDEST = 18, 440

hs.alert = { show = function(text, seconds)
  local w, h = mac.textSize(text, "system", 14, WIDEST)
  local W, H = w + 44, h + 26
  local f, up = mac.screen(), 132
  for _, a in ipairs(alerts) do up = math.max(up, a.up + a.h + 10) end
  local c = hs.canvas.new({ x = f.x + (f.w - W) / 2 - PAD, y = f.y + f.h - up - H - PAD, w = W + 2 * PAD, h = H + 2 * PAD })
  c:appendElements({
    type = "rectangle", action = "strokeAndFill", frame = { x = PAD, y = PAD, w = W, h = H },
    roundedRectRadii = { xRadius = math.min(H / 2, 18), yRadius = math.min(H / 2, 18) },
    fillColor = { red = 0.06, green = 0.06, blue = 0.07, alpha = 0.96 }, strokeColor = { white = 1, alpha = 0.12 }, strokeWidth = 1,
    withShadow = true, shadow = { blurRadius = 14, color = { alpha = 0.45 }, offset = { h = -3, w = 0 } },
  }, {
    type = "text", text = text, textFont = "system", textSize = 14, textColor = { white = 1, alpha = 0.95 }, textAlignment = "center",
    frame = { x = PAD + 22, y = PAD + 13, w = w, h = h },
  })
  c:show(0.12)
  local this = { up = up, h = H, canvas = c }
  table.insert(alerts, this)
  hs.timer.doAfter(seconds or 2, function()
    c:delete(0.25)
    for i, a in ipairs(alerts) do if a == this then table.remove(alerts, i) break end end
  end)
end, _last = function() return alerts[#alerts] and alerts[#alerts].canvas end }

---------------------------------------------------------------- the Mac

hs.host = { operatingSystemVersion = mac.version }
hs.accessibilityState, hs.microphoneState = mac.accessibility, mac.microphone
hs.urlevent = { openURL = mac.openURL }
hs.caffeinate = { watcher = { systemDidWake = "woke", new = mac.waking } }
hs.json = { read = mac.readJSON, write = mac.writeJSON }
hs.fs = {
  attributes = mac.attributes,
  dir = function(path) local list, i = mac.list(path), 0; return function() i = i + 1; return list[i] end end,
}
hs.spoons = { scriptPath = function() return debug.getinfo(2, "S").source:match("^@(.*/)") end }

return hs
