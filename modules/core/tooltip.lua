-- Tooltips: a fact about the thing under the pointer, after a pause.
--
-- A tooltip is not a widget and not a layer: it takes no input, it has no focus, and it must
-- never intercept a click. It is a *deferred draw* attached to a zone that already exists.
--
--   if widgets.button(ui, { id = "save", ... }) then save() end
--   tooltip.widget(ui, { id = "save", text = "Write the file (Ctrl+S)" })
--
-- The delay is held in the widget state, so moving between two buttons shows the second one
-- promptly only if the pointer actually left the first. That is the behaviour people expect
-- and the one every native toolkit implements slightly differently.
--
-- Long text wraps at `max_width` (an explicit "\n" breaks too); `spans` takes a rich.lua span
-- list instead of `text`. The box sits below-right of the pointer and flips to the other side
-- of it when that would leave the window; a tooltip shown because its control has keyboard
-- focus sits under the control instead, and above it when there is no room below. It fades in
-- and out (transition.lua); while it fades out it is a picture, nothing more.
--
-- On a touch screen there is no hover: a finger held on the control (`ui:held`) shows the
-- tooltip at once, under the control, and it stays 1.5 s after the finger lifts. A finger
-- merely resting on a control does not count as hover, and focus a tap gave is not keyboard
-- focus, so neither shows one.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local rich = require("modules.core.rich")
local transition = require("modules.core.transition")

local tooltip = {}

local DEFAULT_DELAY = 0.45
local GAP = 14
local PAD_X = 8
local PAD_Y = 5
local MAX_WIDTH = 320
local LINGER = 1.5   -- seconds a tooltip a finger asked for stays after the finger lifts

--- The lines and size of the box, before it is placed. Plain text keeps one print per line.
local function measure(ui, o, font, color)
  local max_inner = math.max(1, (o.max_width or MAX_WIDTH * (ui.scale or 1)) - PAD_X * 2)
  if o.spans then
    local layout = rich.layout(o.spans, max_inner, { font = font, color = color })
    local widest = 0
    for _, line in ipairs(layout.lines) do
      local last = line.segments[#line.segments]
      if last then widest = math.max(widest, last.x + last.w) end
    end
    return { layout = layout }, math.ceil(widest) + PAD_X * 2, layout.height + PAD_Y * 2
  end
  local lines = text.wrap(o.text, font, max_inner)
  local widest = 0
  for _, line in ipairs(lines) do widest = math.max(widest, text.width(font, line)) end
  local height = font:getHeight() + (#lines - 1) * text.line_height(font) + PAD_Y * 2
  return { lines = lines }, math.ceil(widest) + PAD_X * 2, height
end

--- Where the box goes: around the pointer, or around the control when it is shown for focus.
local function place(ui, w, h, anchor)
  local root = ui:root()
  local right, bottom = root.x + root.w, root.y + root.h
  local x, y
  if anchor then
    x, y = anchor.x, anchor.y + anchor.h + PAD_Y
    if y + h > bottom then y = anchor.y - PAD_Y - h end
    if x + w > right then x = anchor.x + anchor.w - w end
  else
    local px, py = ui:pointer_at()
    x, y = px + GAP, py + GAP
    if x + w > right then x = px - PAD_X - w end
    if y + h > bottom then y = py - PAD_Y - h end
  end
  return rect.clamp_inside(rect.new(x, y, w, h), root)
end

local function draw(ui, shape)
  local t = ui.theme
  local box, font = shape.box, shape.font
  ui.backend.set_color(t.alpha(t.color.shadow, 0.7))
  ui.backend.rect("fill", box.x + 2, box.y + 3, box.w, box.h, t.radius_sm)
  ui.backend.set_color(t.color.panel2)
  ui.backend.rect("fill", box.x, box.y, box.w, box.h, t.radius_sm)
  ui.backend.set_color(t.color.line_strong)
  ui.backend.rect("line", box.x + 0.5, box.y + 0.5, box.w - 1, box.h - 1, t.radius_sm)
  if shape.layout then
    rich.draw(ui, shape.layout, box.x + PAD_X, box.y + PAD_Y)
  else
    local lh = text.line_height(font)
    for index, line in ipairs(shape.lines) do
      text.draw(ui.backend, line, box.x + PAD_X, box.y + PAD_Y + (index - 1) * lh, {
        font = font, color = shape.color,
      })
    end
  end
end

--- Register a tooltip for an existing zone id. Call it every frame, right after the widget that
--- owns the zone; for a zone that is not hovered, keyboard-focused or held by a finger it only
--- finishes a fade-out.
---   id, text | spans, delay, max_width, font, color, transition (false), duration
--- Returns true while the tooltip is shown.
function tooltip.widget(ui, o)
  local has_content = (o.text ~= nil and o.text ~= "") or (o.spans ~= nil and #o.spans > 0)
  local state = ui:state("tooltip:" .. tostring(o.id))
  -- A finger has no hover: a resting finger is not a question, a held one is. The hold shows
  -- the tooltip at once, and it stays a moment after the finger lifts.
  if ui:held(o.id) then state.linger_until = ui.time + LINGER end
  local touched = ui:holding(o.id)
    or (state.linger_until ~= nil and ui.time < state.linger_until)
  if not touched then state.linger_until = nil end
  local hovered = ui:is_hovered(o.id) and not ui:is_touch()
  local focused = ui:is_focused(o.id) and not ui.focus_by_touch
  local wanted = has_content and (hovered or focused or touched)
  if wanted then
    state.held = (state.held or 0) + ui.dt
  else
    state.held = 0
    state.shown = false
  end
  state.motion = state.motion or {}
  -- `wanted`, not only the time held: with `delay = 0` a held time of 0 is already enough.
  local live = wanted and (touched or state.held >= (o.delay or DEFAULT_DELAY))
  if live and state.linger_until and not ui:holding(o.id) then
    ui:request_frame(state.linger_until - ui.time)
  end
  local progress = transition.step(ui, state.motion, live, o)

  if live then
    local t = ui.theme
    local font = o.font or t.font.small
    local color = o.color or t.color.ink
    local shape, w, h = measure(ui, o, font, color)
    local anchor = nil
    if not hovered then
      local zone = ui:find_zone(o.id)
      anchor = zone and zone.rect
    end
    shape.box = place(ui, w, h, anchor)
    shape.font, shape.color = font, color
    state.shape = shape
    state.shown = true
  end
  if progress <= 0 or not state.shape then
    if not live then state.shape = nil end
    return live
  end

  local shape = state.shape
  local slide = -ui.theme.space.xs
  ui:defer(function()
    transition.paint(ui, progress, { slide = slide }, function() draw(ui, shape) end)
  end)
  return live
end

--- The box the tooltip for `id` is drawn in (or was last drawn in while fading out), or nil.
function tooltip.box(ui, id)
  local state = ui.states["tooltip:" .. tostring(id)]
  return state and state.shape and rect.copy(state.shape.box) or nil
end

--- Forget a tooltip immediately (a menu opened, the row was removed): no fade-out.
function tooltip.hide(ui, id)
  local state = ui.states["tooltip:" .. tostring(id)]
  if state then
    state.held = 0
    state.shown = false
    state.shape = nil
    if state.motion then state.motion.progress = 0 end
  end
end

function tooltip.is_shown(ui, id)
  local state = ui.states["tooltip:" .. tostring(id)]
  return state ~= nil and state.shown == true
end

return tooltip
