-- Puts text where the cursor is with ⌘V, checks that it landed, and leaves your
-- clipboard as it was.

local P = {
  MARK = 0x4157,                    -- tags our own ⌘V, so it isn't mistaken for you typing
  onBefore = function(_) end,       -- (box) just before new text goes in
  onLanded = function(_, _, _) end, -- (box, what it says now, text)
  note = function(...) end,         -- debug log
}

local MAX_FIELD = 50000             -- don't read giant documents
local ANSWER    = 0.4               -- seconds an app gets to answer before we give up on it
local LOOK      = 0.15              -- how often to check whether the text has landed
local NO_BOX, SLOW = 1.5, 3         -- how long to leave the text on the clipboard
local TYPABLE = { AXTextArea = true, AXTextField = true, AXComboBox = true, AXSearchField = true }

---------------------------------------------------------------- the box you're typing in

local Box = {}
Box.__index = Box

function Box:read()
  local ok, v = pcall(function() return self.el:attributeValue("AXValue") end)
  if ok and type(v) == "string" and #v <= MAX_FIELD then return v end
end

function Box:is(other)
  local ok, same = pcall(function() return self.el == other.el end)
  return ok and same == true
end

-- Some apps only describe what's in their windows if they're asked: Chrome and other browsers
-- when something wants to know what they are, Claude, Slack and so on when they're told to.
-- It takes them a moment, so this happens as you start talking, not when the text is ready.
function P.ask()
  pcall(function()
    local el = hs.axuielement.applicationElement(hs.application.frontmostApplication())
    el:setTimeout(ANSWER)
    el:setAttributeValue("AXManualAccessibility", true)
    el:attributeValue("AXRole")
    el:attributeValue("AXFocusedUIElement")       -- Safari's pages wait for this one
  end)
end

local known = {}      -- apps that have shown they can say which box you're in, by process number

-- nil when nothing is selected or it's a password box, which is never read
local function selectedBox()
  local system = hs.axuielement.systemWideElement()
  system:setTimeout(ANSWER)         -- a busy app mustn't freeze Hammerspoon, or key presses get lost
  local app = hs.application.frontmostApplication()
  local ok, el = pcall(function() return system:attributeValue("AXFocusedUIElement") end)
  local box
  if ok and el then
    el:setTimeout(ANSWER)
    local role = el:attributeValue("AXRole")
    if role ~= "AXSecureTextField" and el:attributeValue("AXSubrole") ~= "AXSecureTextField" then
      box = setmetatable({ el = el, role = role, app = app and app:bundleID() }, Box)
      -- some web editors make a whole page the box
      box.typable = TYPABLE[role] or role == "AXWebArea" and el:isAttributeSettable("AXValue") == true
      box.pid = app and app:pid() or 0
      if box.typable then known[box.pid] = true end
      box.value = box:read()
    end
  end
  system:setTimeout(0)              -- back to normal for anything else using Hammerspoon
  return box
end

---------------------------------------------------------------- your clipboard

local kept            -- what was on it before we borrowed it
local ours            -- its change number while our text is on it

local function keep()
  local items = hs.pasteboard.allContentTypes() or {}
  if #items > 1 then                -- several files copied together
    local files = hs.pasteboard.readURL(nil, true)
    if type(files) == "table" and #files == #items then kept = { files = files }; return end
  end
  kept = { data = hs.pasteboard.readAllData() or {} }
end

-- our text, marked as passing through so that clipboard history apps leave it out
local function lend(text)
  hs.pasteboard.writeAllData({ ["public.utf8-plain-text"] = text, ["org.nspasteboard.TransientType"] = "" })
  return hs.pasteboard.getContents() == text
end

local function giveBack()
  if hs.pasteboard.changeCount() ~= ours then return end   -- you've copied something since
  if kept.files then hs.pasteboard.writeObjects(kept.files)
  elseif next(kept.data) then hs.pasteboard.writeAllData(kept.data)
  else hs.pasteboard.clearContents() end
end

---------------------------------------------------------------- pasting

local function pressPaste()
  local event = hs.eventtap.event
  local v = hs.keycodes.map["v"] or 9        -- Greek, Russian and so on have no V: macOS then goes by its place
  local function key(mods, down)
    event.newKeyEvent(mods, v, down):setProperty(event.properties.eventSourceUserData, P.MARK):post()
  end
  key({ "cmd" }, true)
  key({}, false)        -- without ⌘, or macOS thinks it's still held until the next key press
  return true
end

local function letters(s) return (s:gsub("[^%w]", "")) end

local line = {}       -- texts waiting their turn, oldest first
local current         -- the paste being checked now
local pasteNext

-- a fault in one step mustn't stop the others, or block every paste after this one
local function try(what, fn, ...)
  local ok, result = pcall(fn, ...)
  if ok then return result end
  P.note("ERROR in", what .. ":", result)
end

local function finish(landed, value)
  local c = current
  current = nil
  c.timer:stop()
  if landed == false then try("copying", hs.pasteboard.setContents, c.text)
  else try("giving the clipboard back", giveBack) end
  if landed then try("learning", P.onLanded, c.box, value, c.text) end
  try("finishing", c.done, landed, c.box)
  pasteNext()
end

local function look()
  local c = current
  local waited = hs.timer.secondsSinceEpoch() - c.began
  local readable = c.box ~= nil and c.box.value ~= nil
  local typable = c.box ~= nil and c.box.typable
  if readable then
    local v = c.box:read()
    if v and v ~= c.box.value and letters(v):find(c.start, 1, true) then return finish(true, v) end
  end
  if waited < ((readable and typable and not c.sent) and SLOW or NO_BOX) then return end
  -- a browser you've just opened may only now have worked out which box you're in
  if not typable and not c.sent and c.start ~= "" then
    local box = try("finding the text box again", selectedBox)
    if box and box.typable and box.value and letters(box.value):find(c.start, 1, true) then
      c.box = box
      return finish(true, box.value)
    end
  end
  -- a box that can be read but isn't for typing in, and nothing changed: it went nowhere
  if readable and not typable and not c.sent then
    -- Firefox can't say which box you're in until you've clicked into another one since it was first asked
    c.box.unsure = c.box.role == "AXWebArea" and not known[c.box.pid]
    return finish(false)
  end
  finish(nil)
end

pasteNext = function()
  local c = table.remove(line, 1)
  if not c then return end
  current = c
  c.box = try("finding the text box", selectedBox)
  c.start = letters(c.text):sub(1, 20)
  try("learning", P.onBefore, c.box)
  kept = { data = {} }
  try("keeping the clipboard", keep)
  if not try("using the clipboard", lend, c.text) then hs.pasteboard.setContents(c.text) end
  ours = hs.pasteboard.changeCount()
  c.began = hs.timer.secondsSinceEpoch()
  c.timer = hs.timer.new(LOOK, function()
    local ok, err = pcall(look)
    if not ok then
      P.note("ERROR in checking the paste:", err)
      if current == c then finish(nil) end
    end
  end, true)
  if try("pressing ⌘V", pressPaste) then c.timer:start() else finish(false) end
end

-- done(landed, box): true = it's in, false = there was nowhere for it to go (or box.unsure) and it's been
-- left on the clipboard, nil = this app won't say. Pastes happen strictly one at a time, so
-- a slow app can't be handed the wrong text.
function P.paste(text, done)
  table.insert(line, { text = text, done = done })
  if not current then pasteNext() end
end

-- you pressed Return: the message may already have gone, leaving the box empty again
function P.returnPressed() if current then current.sent = true end end

return P
