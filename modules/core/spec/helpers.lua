-- A screen you can drive: frames, clicks, keys, text. No window, no GPU, no clock.
--
-- The harness is deliberately the same input path the gallery uses -- queue an event, draw a
-- frame, resolve it against what was drawn. A test that passes here is a test about the
-- toolkit, not about a test-only shortcut.

local backend = require("modules.core.backend")
local theme = require("modules.core.theme")
local Ui = require("modules.core")

local helpers = {}

--- A writable scratch path for a spec that touches files. `os.tmpname()` is not portable: on Windows it
--- returns a bare name at the drive root (`\sipc.`), which a normal user cannot create.
function helpers.tmp_path(name)
  local directory = os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp"
  return (directory:gsub("[/\\]$", "")) .. "/ai-wright-spec-" .. name
end

local Screen = {}
Screen.__index = Screen

--- `build(ui, program)` is called once per frame, exactly like a window's draw function.
function helpers.screen(build, opts)
  opts = opts or {}
  local stub = backend.stub({
    width = opts.width or 900,
    height = opts.height or 600,
    char_width = opts.char_width or 8,
    line_height = opts.line_height or 16,
    images = opts.images,
    screen_keyboard = opts.screen_keyboard,
    image_width = opts.image_width,
    image_height = opts.image_height,
  })
  local ui = Ui.new({
    backend = stub,
    theme = theme.build({ backend = stub, font = false, scale = opts.scale or 1, density = opts.density }),
    width = opts.width or 900,
    height = opts.height or 600,
    platform = opts.platform or "linux",
    accessibility = opts.accessibility,
    clock = opts.clock,
    system_keyboard = opts.system_keyboard,
  })
  local screen = setmetatable({
    ui = ui,
    backend = stub,
    build = build,
    program = opts.program or {},
    dt = opts.dt or 1 / 60,
  }, Screen)
  return screen
end

function Screen:frame(times)
  for _ = 1, times or 1 do
    self.ui:begin_frame(self.dt)
    self.build(self.ui, self.program)
    self.ui:end_frame()
  end
  return self
end

function Screen:zone(id)
  return self.ui:find_zone(id)
end

function Screen:center(id)
  local zone = self:zone(id)
  assert(zone, "no zone named " .. tostring(id))
  return zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h / 2
end

function Screen:move(x, y)
  self.pointer = { x = x, y = y }
  self.ui:queue_event({ type = "pointer_move", x = x, y = y })
  return self
end

function Screen:down(x, y, button, mods)
  self.ui:queue_event({ type = "pointer_down", x = x, y = y, button = button or 1, mods = mods })
  return self
end

function Screen:up(x, y, button, mods)
  self.ui:queue_event({ type = "pointer_up", x = x, y = y, button = button or 1, mods = mods })
  return self
end

--- Press and release on a zone's centre: one frame down, one frame up. That is two host
--- events, and a widget that places a caret on press needs to see the press frame.
function Screen:click(id, opts)
  opts = opts or {}
  local x, y = self:center(id)
  if opts.offset then x, y = x + opts.offset, y + (opts.dy or 0) end
  self:move(x, y)
  self:down(x, y, opts.button, opts.mods)
  self:frame()
  if opts.hold then return self end
  self:up(x, y, opts.button, opts.mods)
  return self:frame()
end

function Screen:click_at(x, y, button)
  self:move(x, y):down(x, y, button)
  self:frame()
  self:up(x, y, button)
  return self:frame()
end

function Screen:drag(id, to)
  local x, y = self:center(id)
  self:move(x, y):down(x, y)
  self:frame()
  self:move(to, y)
  self:frame()
  self:up(to, y)
  return self:frame()
end

function Screen:key(key, mods)
  self.ui:queue_event({ type = "key", key = key, mods = mods or {} })
  return self:frame()
end

function Screen:keys(...)
  for _, key in ipairs({ ... }) do
    local mods = {}
    local name = key
    if type(key) == "table" then name, mods = key[1], key.mods or {} end
    self.ui:queue_event({ type = "key", key = name, mods = mods })
  end
  return self:frame()
end

function Screen:type(content)
  self.ui:queue_event({ type = "text", text = content })
  return self:frame()
end

function Screen:touch(kind, id, x, y)
  self.pointer = { x = x, y = y }
  self.ui:queue_event({ type = kind, id = id or 1, x = x, y = y, touch = true })
  return self
end

function Screen:tap(x, y, id)
  self:touch("touch_down", id or 1, x, y)
  self:frame()
  self:touch("touch_up", id or 1, x, y)
  return self:frame()
end

function Screen:wheel(dy, dx)
  local point = self.pointer or self.ui.pointer
  self.ui:queue_event({ type = "wheel", x = point.x, y = point.y, dx = dx or 0, dy = dy })
  return self:frame()
end

function Screen:snapshot()
  return self.ui:snapshot()
end

--- Every piece of text the last frame painted, as a box. The stub font is monospaced, so a
--- box is exact: `char_width` per byte, `line_height` tall. `clip` is the clip in force
--- (the intersection of the stack), or nil; `clips` every clip on the stack as it was pushed.
function helpers.text_boxes(log)
  local boxes, stack, raw = {}, {}, {}
  for _, op in ipairs(log) do
    if op.op == "clip" then
      local outer = stack[#stack]
      local c = { x = op.x, y = op.y, w = op.w, h = op.h }
      if outer then
        local x1, y1 = math.max(c.x, outer.x), math.max(c.y, outer.y)
        local x2 = math.min(c.x + c.w, outer.x + outer.w)
        local y2 = math.min(c.y + c.h, outer.y + outer.h)
        c = { x = x1, y = y1, w = math.max(0, x2 - x1), h = math.max(0, y2 - y1) }
      end
      stack[#stack + 1] = c
      raw[#raw + 1] = { x = op.x, y = op.y, w = op.w, h = op.h }
    elseif op.op == "unclip" then
      stack[#stack] = nil
      raw[#raw] = nil
    elseif op.op == "print" and op.text and op.text:find("%S") then
      local font = op.font
      boxes[#boxes + 1] = { text = op.text, x = op.x, y = op.y,
        w = font:getWidth(op.text), h = font:getHeight(), clip = stack[#stack], clips = { unpack(raw) } }
    end
  end
  return boxes
end

--- Text whose top or bottom the clip cuts off, in a viewport too short to be scrolling it:
--- a one-line control that is cropping its own glyphs. (A tall scroll view may cut a row
--- in half at its edge; that is scrolling, not a bug. Horizontal cuts are a field
--- scrolling its value, also by design.)
function helpers.text_cropped(box)
  local c = box.clip
  if not c or c.h >= box.h * 2 then return false end
  local inside = box.y < c.y + c.h and c.y < box.y + box.h
  if not (inside and (box.y < c.y or box.y + box.h > c.y + c.h)) then return false end
  -- The clip that does the cutting decides: a table cell's own clip inside a scrolling body
  -- intersects to a short one, but the cut is the body's, at its edge -- scrolling.
  for _, clip in ipairs(box.clips or {}) do
    if (box.y < clip.y or box.y + box.h > clip.y + clip.h) and clip.h < box.h * 2 then return true end
  end
  return false
end

-- The part of a text box its clip lets through: a label drawn twice, each copy clipped to its
-- own side of an edge (a progress bar's two inks), is one label on screen.
local function visible(box)
  local c = box.clip
  if not c then return box end
  local x1, y1 = math.max(box.x, c.x), math.max(box.y, c.y)
  local x2, y2 = math.min(box.x + box.w, c.x + c.w), math.min(box.y + box.h, c.y + c.h)
  return { x = x1, y = y1, w = math.max(0, x2 - x1), h = math.max(0, y2 - y1) }
end

function helpers.text_collide(a, b)
  a, b = visible(a), visible(b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

--- What is wrong with the text the last frame painted (`log`, the stub's draw log), as
--- messages: a piece cropped by a clip too short to be scrolling it, and two pieces that cover
--- each other. `name` prefixes each message.
function helpers.text_faults(log, name)
  local faults = {}
  local boxes = helpers.text_boxes(log)
  for i = 1, #boxes do
    if helpers.text_cropped(boxes[i]) then
      local c = boxes[i].clip
      faults[#faults + 1] = string.format("%s: %q at y=%d..%d is cropped by a clip at y=%d..%d",
        name, boxes[i].text, boxes[i].y, boxes[i].y + boxes[i].h, c.y, c.y + c.h)
    end
    for j = i + 1, #boxes do
      if helpers.text_collide(boxes[i], boxes[j]) then
        faults[#faults + 1] = string.format("%s: %q at (%d,%d) and %q at (%d,%d)", name,
          boxes[i].text, boxes[i].x, boxes[i].y, boxes[j].text, boxes[j].x, boxes[j].y)
      end
    end
  end
  return faults
end

--- Text that sits on a control's edge: the visible part of a piece of text that reaches into a
--- control's rect (a zone that takes focus) but comes within `edge` of its border or crosses it.
--- A control's own text is padded off its border; a page's text drawn over a field's frame is
--- not. Text its clip cuts (a row scrolled half out of a list) is scrolling, not a fault, and is
--- left out. Returns messages, `name` first.
function helpers.text_on_edges(log, zones, edge, name)
  local faults = {}
  for _, b in ipairs(helpers.text_boxes(log)) do
    local c = b.clip
    local whole = not c or (b.x >= c.x and b.y >= c.y and b.x + b.w <= c.x + c.w and b.y + b.h <= c.y + c.h)
    if whole then
      local box = b
      for _, zone in ipairs(zones) do
        local r = zone.rect
        if zone.focusable and r and b.x < r.x + r.w and r.x < b.x + b.w and b.y < r.y + r.h and r.y < b.y + b.h then
          local inside = b.x >= r.x + edge and b.y >= r.y + edge and b.x + b.w <= r.x + r.w - edge
            and b.y + b.h <= r.y + r.h - edge
          if not inside then
            faults[#faults + 1] = string.format("%s: %q at (%d,%d %dx%d) is on the edge of %s (%d,%d %dx%d)", name,
              box.text, b.x, b.y, b.w, b.h, tostring(zone.id), r.x, r.y, r.w, r.h)
          end
        end
      end
    end
  end
  return faults
end

return helpers
