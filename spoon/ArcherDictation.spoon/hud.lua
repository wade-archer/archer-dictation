-- Floating pill at the bottom of the screen for dictation.
--   starting               : the mic is still opening
--   listening / handsfree  : live bars that follow your voice level
--   transcribing           : a travelling wave
--   done / miss            : quick confirmation, then fades away
--
-- There's one window and one timer, and the timer does the fading. Hammerspoon's
-- own fades can't be interrupted: a pill shown again while it was still fading
-- out used to vanish for the whole dictation.

local H = {}

local W, HGT     = 228, 44
local NBARS      = 13
local BAR_W, GAP = 3, 3
local BARS_X     = 40
local LABEL_X    = BARS_X + NBARS * (BAR_W + GAP) + 8
local MAX_BAR    = 24
local PAD        = 18      -- room around the pill for its shadow
local SCALE      = 0.75    -- overall size of the pill (1 = original)
local FADE_IN, FADE_OUT = 0.10, 0.25
local FONT       = (hs.styledtext.defaultFonts.system or {}).name or "Helvetica Neue"

local ACCENT = {
  starting     = { red = 0.60, green = 0.60, blue = 0.62 },
  listening    = { red = 1.00, green = 0.27, blue = 0.23 },
  handsfree    = { red = 1.00, green = 0.62, blue = 0.18 },
  transcribing = { red = 0.47, green = 0.56, blue = 1.00 },
  done         = { red = 0.27, green = 0.86, blue = 0.47 },
  miss         = { red = 0.60, green = 0.60, blue = 0.62 },
}
local LABEL = {
  starting = "Starting mic",
  listening = "Listening", handsfree = "Hands-free",
  transcribing = "Transcribing", done = "Done", miss = "No speech",
}
local HOLD = { done = 0.55, miss = 0.9 }

-- canvas element indexes
local BG, GLOW, DOT, BAR1 = 1, 2, 3, 4
local TEXT = BAR1 + NBARS

local canvas, timer
local state                    -- what's going on now, or nil
local passing, passingEnds     -- a quick "Done" or "No speech", shown when nothing is going on
local shown, since = nil, 0    -- what's on screen, and since when
local alpha, lastTick = 0, 0
local level, target = 0, 0
local heights = {}

local now = hs.timer.secondsSinceEpoch

local function withAlpha(c, a)
  return { red = c.red, green = c.green, blue = c.blue, alpha = a }
end

local function frameFor()
  local f = hs.screen.mainScreen():frame()
  local w, h = (W + 2 * PAD) * SCALE, (HGT + 2 * PAD) * SCALE
  return { x = f.x + (f.w - w) / 2, y = f.y + f.h - h - 10, w = w, h = h }
end

local function build()
  canvas = hs.canvas.new(frameFor())
  canvas:level(hs.canvas.windowLevels.overlay)
  canvas:behaviorAsLabels({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
  canvas:transformation(hs.canvas.matrix.scale(SCALE))
  canvas[BG] = {
    type = "rectangle", action = "strokeAndFill",
    frame = { x = PAD, y = PAD, w = W, h = HGT },
    roundedRectRadii = { xRadius = HGT / 2, yRadius = HGT / 2 },
    fillColor = { red = 0.06, green = 0.06, blue = 0.07, alpha = 0.94 },
    strokeColor = { white = 1, alpha = 0.10 }, strokeWidth = 1,
    withShadow = true,
    shadow = { blurRadius = 14, color = { alpha = 0.45 }, offset = { h = -3, w = 0 } },
  }
  canvas[GLOW] = { type = "circle", action = "fill", center = { x = PAD + 22, y = PAD + HGT / 2 }, radius = 8 }
  canvas[DOT]  = { type = "circle", action = "fill", center = { x = PAD + 22, y = PAD + HGT / 2 }, radius = 4.5 }
  for i = 1, NBARS do
    heights[i] = 4
    canvas[BAR1 + i - 1] = {
      type = "rectangle", action = "fill",
      roundedRectRadii = { xRadius = 1.5, yRadius = 1.5 },
      frame = { x = PAD + BARS_X + (i - 1) * (BAR_W + GAP), y = PAD + HGT / 2 - 2, w = BAR_W, h = 4 },
      fillColor = { white = 1, alpha = 0.6 },
    }
  end
  canvas[TEXT] = {
    type = "text", text = "",
    frame = { x = PAD + LABEL_X, y = PAD + HGT / 2 - 9.5, w = W - LABEL_X - 14, h = 20 },
    textFont = FONT, textSize = 13, textColor = { white = 1, alpha = 0.92 },
  }
end

local function animate(t)
  local accent = ACCENT[shown]
  local live = (shown == "listening" or shown == "handsfree")
  local c = (NBARS + 1) / 2

  if live then
    level = level + (target - level) * 0.35
    target = target * 0.9                     -- falls back if levels stop arriving
  end

  for i = 1, NBARS do
    local h
    if live then
      local shape = 0.45 + 0.55 * math.cos((i - c) / c * math.pi / 2)
      local wobble = 0.72 + 0.28 * math.sin(t * 9 + i * 1.3)
      h = 4 + MAX_BAR * level * shape * wobble
    elseif shown == "transcribing" then
      local w = (math.sin(t * 7 - i * 0.55) + 1) / 2
      h = 5 + 13 * w * w
    else
      h = 4
    end
    heights[i] = heights[i] + (h - heights[i]) * 0.45
    local el = canvas[BAR1 + i - 1]
    local hh = heights[i]
    el.frame = { x = PAD + BARS_X + (i - 1) * (BAR_W + GAP), y = PAD + (HGT - hh) / 2, w = BAR_W, h = hh }
    if shown == "transcribing" then
      el.fillColor = withAlpha(accent, 0.55 + 0.45 * (hh - 5) / 13)
    else
      el.fillColor = { white = 1, alpha = 0.5 + 0.5 * math.min(1, (hh - 4) / MAX_BAR) }
    end
  end

  local pulse = (math.sin(t * 4) + 1) / 2
  canvas[DOT].fillColor = withAlpha(accent, live and (0.7 + 0.3 * pulse) or 1)
  canvas[GLOW].fillColor = withAlpha(accent, 0.18 + 0.17 * (live and level or pulse))
  canvas[GLOW].radius = 7 + 4 * (live and level or pulse * 0.5)
  -- say how to finish, so a pill left on by a stray tap explains itself
  if shown == "handsfree" and t > 1.5 then canvas[TEXT].text = "Tap to finish" end
  if shown == "transcribing" and t > 4 then canvas[TEXT].text = "Still working" end
end

local function tick()
  local t = now()
  local step = math.min(0.1, t - lastTick)
  lastTick = t
  if passing and t >= passingEnds then passing = nil end

  local want = state or passing
  if want and want ~= shown then
    shown, since = want, t
    canvas[TEXT].text = LABEL[want]
  end
  if want then alpha = math.min(1, alpha + step / FADE_IN)
  else alpha = math.max(0, alpha - step / FADE_OUT) end

  if alpha == 0 and not want then
    canvas:hide()
    timer:stop()
    shown = nil
    return
  end
  canvas:alpha(alpha)
  animate(t - since)
end

local function wake()
  if not canvas then build() end
  if not timer then timer = hs.timer.new(1 / 40, tick, true) end   -- true: one bad frame doesn't stop it
  if not timer:running() then
    level, target, alpha, shown = 0, 0, 0, nil
    lastTick = now() - 1 / 40
    canvas:frame(frameFor())
    canvas:alpha(0)
    canvas:show()
    timer:start()
  end
  tick()
end

-- show what's going on until told otherwise; nil = nothing is
function H.set(new)
  if new == state then return end
  state = new
  if new then passing = nil end
  if new or shown then wake() end
end

-- a quick word at the end, unless something else is already going on
function H.flash(what)
  if state then return end
  passing, passingEnds = what, now() + HOLD[what]
  wake()
end

-- voice level in dB (about -70 quiet room to -10 loud voice)
function H.level(db)
  local n = (db + 55) / 38
  if n < 0 then n = 0 elseif n > 1 then n = 1 end
  if n > target then target = n end
end

-- for checking the look: saves the pill as a PNG
function H.snapshot(path)
  if canvas then canvas:imageFromCanvas():saveToFile(path) end
end

return H
