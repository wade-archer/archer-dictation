-- A note at the bottom of the screen about something only you can do, such as allowing the
-- microphone. Clicking it opens the right page of System Settings.

local G = {}

local FONT   = (hs.styledtext.defaultFonts.system or {}).name or "Helvetica Neue"
local BOLD   = (hs.styledtext.defaultFonts.boldSystem or {}).name or FONT
local BUTTON = "Open Settings"
local H      = 58
local PAD    = 16         -- room for the shadow
local EDGE   = 16         -- space inside, at each end
local STAYS  = 180        -- seconds, unless it's done sooner

local canvas, timer

local function width(text, font, size)
  return math.ceil(hs.drawing.getTextDrawingSize(text, { font = font, size = size }).w) + 4
end

function G.hide()
  if timer then timer:stop(); timer = nil end
  if canvas then canvas:delete(); canvas = nil end
end

function G.show(title, text, onClick)
  G.hide()
  local textW = math.max(width(title, BOLD, 13), width(text, FONT, 12))
  local buttonW = width(BUTTON, BOLD, 12) + 22
  local W = EDGE + textW + 20 + buttonW + EDGE
  local f = hs.screen.mainScreen():frame()
  canvas = hs.canvas.new({ x = f.x + (f.w - W) / 2 - PAD, y = f.y + f.h - H - PAD - 14, w = W + 2 * PAD, h = H + 2 * PAD })
  canvas:level(hs.canvas.windowLevels.overlay)
  canvas:behaviorAsLabels({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
  canvas:clickActivating(false)
  canvas:canvasMouseEvents(false, true, false, false)
  canvas:appendElements({
    type = "rectangle", action = "strokeAndFill",
    frame = { x = PAD, y = PAD, w = W, h = H },
    roundedRectRadii = { xRadius = 14, yRadius = 14 },
    fillColor = { red = 0.06, green = 0.06, blue = 0.07, alpha = 0.96 },
    strokeColor = { white = 1, alpha = 0.12 }, strokeWidth = 1,
    withShadow = true,
    shadow = { blurRadius = 14, color = { alpha = 0.45 }, offset = { h = -3, w = 0 } },
  }, {
    type = "text", text = title, textFont = BOLD, textSize = 13, textColor = { white = 1, alpha = 0.95 },
    frame = { x = PAD + EDGE, y = PAD + 11, w = textW, h = 18 },
  }, {
    type = "text", text = text, textFont = FONT, textSize = 12, textColor = { white = 1, alpha = 0.7 },
    frame = { x = PAD + EDGE, y = PAD + 30, w = textW, h = 18 },
  }, {
    type = "rectangle", action = "fill",
    frame = { x = PAD + W - EDGE - buttonW, y = PAD + (H - 28) / 2, w = buttonW, h = 28 },
    roundedRectRadii = { xRadius = 8, yRadius = 8 },
    fillColor = { red = 1.00, green = 0.62, blue = 0.18 },
  }, {
    type = "text", text = BUTTON, textFont = BOLD, textSize = 12, textColor = { white = 0.05 }, textAlignment = "center",
    frame = { x = PAD + W - EDGE - buttonW, y = PAD + (H - 28) / 2 + 6, w = buttonW, h = 18 },
  })
  canvas:mouseCallback(function(_, what) if what == "mouseUp" then onClick() end end)
  canvas:show()
  timer = hs.timer.doAfter(STAYS, G.hide)
end

function G.showing() return canvas ~= nil end

-- for checking the look: saves the note as a PNG
function G.snapshot(path) if canvas then canvas:imageFromCanvas():saveToFile(path) end end

return G
