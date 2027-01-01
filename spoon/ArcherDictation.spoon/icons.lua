-- Menu bar icons for dictation, drawn in code so they stay crisp.
--   idle         : microphone (follows light/dark menu bar)
--   recording    : red microphone
--   transcribing : little waveform

local I = {}

local SIZE = 18
local BLACK = { white = 0, alpha = 1 }
local RED   = { red = 1, green = 0.23, blue = 0.19, alpha = 1 }

local function render(elements)
  local c = hs.canvas.new({ x = 0, y = 0, w = SIZE, h = SIZE })
  c:appendElements(elements)
  local img = c:imageFromCanvas()
  c:delete()
  return img
end

local function mic(color)
  local line = { type = "segments", action = "stroke", strokeColor = color,
                 strokeWidth = 1.5, strokeCapStyle = "round", closed = false }
  local function seg(coords)
    local e = {}
    for k, v in pairs(line) do e[k] = v end
    e.coordinates = coords
    return e
  end
  return render({
    { type = "rectangle", action = "fill", fillColor = color,
      frame = { x = 6.25, y = 1.5, w = 5.5, h = 9.5 },
      roundedRectRadii = { xRadius = 2.75, yRadius = 2.75 } },
    seg({ { x = 3.75, y = 8.25 },
          { x = 14.25, y = 8.25, c1x = 3.75, c1y = 13.75, c2x = 14.25, c2y = 13.75 } }),
    seg({ { x = 9, y = 12.4 }, { x = 9, y = 15.5 } }),
    seg({ { x = 6.25, y = 15.75 }, { x = 11.75, y = 15.75 } }),
  })
end

local function wave()
  local heights = { 4, 8.5, 13, 8.5, 4 }
  local els = {}
  for i, h in ipairs(heights) do
    table.insert(els, { type = "rectangle", action = "fill", fillColor = BLACK,
      frame = { x = 1.6 + (i - 1) * 3.3, y = (SIZE - h) / 2, w = 1.9, h = h },
      roundedRectRadii = { xRadius = 0.95, yRadius = 0.95 } })
  end
  return render(els)
end

function I.build()
  return {
    idle         = { image = mic(BLACK), template = true },
    recording    = { image = mic(RED),   template = false },
    transcribing = { image = wave(),     template = true },
  }
end

return I
