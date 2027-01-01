-- "Learned: Jon → John  ✕" note at the bottom of the screen.
-- Fixes are only saved when the note runs out (about 5 seconds). Click ✕ on a
-- row to throw that fix away. Hovering over the note pauses the countdown.

local C = {}

local FONT  = (hs.styledtext.defaultFonts.system or {}).name or "Helvetica Neue"
local BOLD  = (hs.styledtext.defaultFonts.boldSystem or {}).name or FONT
local SIZE  = 12
local ROW_H = 30
local PADX  = 14
local BTN   = 18
local PAD   = 14          -- room for the shadow
local HOLD  = 5           -- seconds before fixes are saved
local ABOVE = 58          -- leaves room for the dictation pill underneath

local DIM   = { white = 1, alpha = 0.5 }
local GREEN = { red = 0.45, green = 0.9, blue = 0.6 }

local canvas, timer, pending, onKeep

-- element positions: 1 background, 2 countdown line, then 4 per row
local PROGRESS = 2
local function el(part, i)
  return 2 + (i - 1) * 4 + ({ text = 1, x = 2, xa = 3, xb = 4 })[part]
end
local remaining, paused, W, H = 0, false, 0, 0

local function label(f)
  local base = { font = { name = FONT, size = SIZE }, color = DIM }
  if f.dropped then
    return hs.styledtext.new("Won't learn  " .. f.wrong .. " → " .. f.right,
      { font = { name = FONT, size = SIZE }, color = { white = 1, alpha = 0.35 } })
  end
  if f.hint then
    return hs.styledtext.new("Listen for  ", base)
      .. hs.styledtext.new(f.right, { font = { name = BOLD, size = SIZE }, color = GREEN })
      .. hs.styledtext.new("   (\"" .. f.wrong .. "\" stays as is)", base)
  end
  return hs.styledtext.new("Learned  ", base)
    .. hs.styledtext.new(f.wrong, { font = { name = FONT, size = SIZE }, color = DIM,
         strikethroughStyle = hs.styledtext.lineStyles.single })
    .. hs.styledtext.new("  →  ", base)
    .. hs.styledtext.new(f.right, { font = { name = BOLD, size = SIZE }, color = GREEN })
end

local function clear()
  if timer then timer:stop(); timer = nil end
  if canvas then canvas:delete(0.25); canvas = nil end
end

-- time's up: take the note away, then save what wasn't crossed out
local function close()
  local list, cb = pending, onKeep
  pending, onKeep = nil, nil
  clear()
  for _, f in ipairs(list or {}) do
    if not f.dropped then
      local ok, err = pcall(cb, f)
      if not ok then print("ArcherDictation: " .. tostring(err)) end
    end
  end
end

local function allDropped()
  for _, f in ipairs(pending or {}) do if not f.dropped then return false end end
  return true
end

-- the ✕ for row i was clicked
local function drop(i)
  local f = pending and pending[i]
  if not f or f.dropped then return end
  f.dropped = true
  canvas[el("text", i)].text = label(f)
  canvas[el("x", i)].fillColor = { white = 1, alpha = 0 }
  canvas[el("xa", i)].strokeColor = { white = 1, alpha = 0 }
  canvas[el("xb", i)].strokeColor = { white = 1, alpha = 0 }
  if allDropped() then
    remaining = math.min(remaining, 0.8)   -- nothing left to save: fade out soon
  end
end
C._drop = drop

local function tick()
  if not canvas then return end
  if not paused then remaining = remaining - 0.05 end
  local frac = math.max(0, remaining / HOLD)
  canvas[PROGRESS].frame = { x = PAD + 12, y = PAD + H - 3, w = (W - 24) * frac, h = 1.5 }
  if remaining <= 0 then close() end
end

-- show the note; keep(fix) is called for every fix not crossed out
function C.show(new, keep)
  local fixes = {}
  -- earlier fixes still on screen stay there, and you get the full time again
  for _, f in ipairs(pending or {}) do if not f.dropped then table.insert(fixes, f) end end
  for _, f in ipairs(new) do
    for i, g in ipairs(fixes) do if g.wrong == f.wrong then table.remove(fixes, i) break end end
    table.insert(fixes, f)
  end
  clear()
  pending, onKeep = fixes, keep
  remaining, paused = HOLD, false

  local textW = 0
  for _, f in ipairs(fixes) do
    local sz = hs.drawing.getTextDrawingSize(label(f))
    -- leave room for the "Won't learn" wording too
    local sz2 = hs.drawing.getTextDrawingSize(label({ wrong = f.wrong, right = f.right, dropped = true }))
    textW = math.max(textW, sz.w, sz2.w)
  end
  W = math.ceil(textW) + PADX * 2 + BTN + 10
  H = #fixes * ROW_H + 6

  local scr = hs.screen.mainScreen():frame()
  canvas = hs.canvas.new({
    x = scr.x + (scr.w - W) / 2 - PAD, y = scr.y + scr.h - H - 14 - PAD - ABOVE,
    w = W + 2 * PAD, h = H + 2 * PAD,
  })
  canvas:level(hs.canvas.windowLevels.overlay)
  canvas:behaviorAsLabels({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
  canvas:clickActivating(false)          -- clicking ✕ won't pull focus from your app
  canvas:canvasMouseEvents(false, false, true, false)

  canvas:appendElements({
    id = "bg", type = "rectangle", action = "strokeAndFill",
    frame = { x = PAD, y = PAD, w = W, h = H },
    roundedRectRadii = { xRadius = 12, yRadius = 12 },
    fillColor = { red = 0.06, green = 0.06, blue = 0.07, alpha = 0.95 },
    strokeColor = { white = 1, alpha = 0.10 }, strokeWidth = 1,
    withShadow = true,
    shadow = { blurRadius = 12, color = { alpha = 0.45 }, offset = { h = -3, w = 0 } },
  }, {
    id = "progress", type = "rectangle", action = "fill",
    frame = { x = PAD + 12, y = PAD + H - 3, w = W - 24, h = 1.5 },
    fillColor = { red = GREEN.red, green = GREEN.green, blue = GREEN.blue, alpha = 0.6 },
  })

  for i, f in ipairs(fixes) do
    local y0 = PAD + 3 + (i - 1) * ROW_H
    local cx, cy = PAD + W - PADX - BTN / 2, y0 + ROW_H / 2
    local s = BTN * 0.18
    canvas:appendElements({
      id = "text" .. i, type = "text", text = label(f),
      frame = { x = PAD + PADX, y = y0 + (ROW_H - 16) / 2, w = textW + 4, h = 18 },
    }, {
      id = "x" .. i, type = "circle", action = "fill",
      center = { x = cx, y = cy }, radius = BTN / 2,
      fillColor = { white = 1, alpha = 0.10 },
      trackMouseDown = true, trackMouseEnterExit = true,
    }, {
      id = "xa" .. i, type = "segments", action = "stroke", strokeWidth = 1.5,
      strokeColor = { white = 1, alpha = 0.75 }, strokeCapStyle = "round",
      coordinates = { { x = cx - s * 1.4, y = cy - s * 1.4 }, { x = cx + s * 1.4, y = cy + s * 1.4 } },
    }, {
      id = "xb" .. i, type = "segments", action = "stroke", strokeWidth = 1.5,
      strokeColor = { white = 1, alpha = 0.75 }, strokeCapStyle = "round",
      coordinates = { { x = cx + s * 1.4, y = cy - s * 1.4 }, { x = cx - s * 1.4, y = cy + s * 1.4 } },
    })
  end

  canvas:mouseCallback(function(_, msg, id)
    if id == "_canvas_" then
      if msg == "mouseEnter" then paused = true
      elseif msg == "mouseExit" then paused = false; remaining = math.max(remaining, 2) end
      return
    end
    local i = tonumber(tostring(id):match("^x(%d+)$"))
    if not i or not pending or pending[i].dropped then return end
    if msg == "mouseEnter" then
      canvas[el("x", i)].fillColor = { red = 1, green = 0.3, blue = 0.3, alpha = 0.85 }
    elseif msg == "mouseExit" then
      canvas[el("x", i)].fillColor = { white = 1, alpha = 0.10 }
    elseif msg == "mouseDown" then
      drop(i)
    end
  end)

  canvas:show(0.15)
  timer = hs.timer.new(0.05, tick, true):start()
end

function C.isOpen() return pending ~= nil end

-- for checking the look: saves the note as a PNG
function C.snapshot(path)
  if canvas then canvas:imageFromCanvas():saveToFile(path) end
end

return C
