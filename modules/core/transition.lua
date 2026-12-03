-- Enter and exit transitions: a progress that moves with `dt`, and a way to paint faded.
--
-- A dialog, a toast or a tooltip that blinks into existence reads as a glitch; one that takes
-- a tenth of a second to arrive reads as a thing arriving. This module is the whole mechanism:
--
--   local p = transition.step(ui, state, is_open)      -- 0 = gone, 1 = fully there
--   transition.paint(ui, p, { slide = 8 }, function() ...draw... end)
--
-- `step` is linear in `dt` and never reads a clock, so a recorded input sequence replays to
-- the same numbers and a headless spec sees the same frames every run. `paint` draws through a
-- thin wrapper over the backend that multiplies alpha and offsets coordinates; zones drawn
-- inside it keep their real rects, so a control that is sliding in is already where the
-- pointer will find it.
--
-- An exit is drawn, never interacted with. A caller that keeps something on screen while it
-- fades out draws it *without* a layer and without zones -- `record`/`replay` exist so a
-- composite like a dialog can repaint its last frame instead of re-running its controls.
--
-- Off switches, in order: `ui.reduced_motion = true` (the person asked for less motion: every
-- transition is instant), `opts.transition = false` (this one call), `opts.duration`, then
-- `ui.theme.transition` (seconds; 0 turns every transition off), then `transition.DURATION`.

local transition = {}

transition.DURATION = 0.14

--- The duration a transition should take, in seconds; 0 means "instant".
function transition.duration(ui, opts)
  if ui.reduced_motion then return 0 end
  if opts and opts.transition == false then return 0 end
  local seconds = opts and opts.duration
  if seconds == nil and ui.theme then seconds = ui.theme.transition end
  if seconds == nil then seconds = transition.DURATION end
  return math.max(0, seconds)
end

--- Move `slot.progress` toward 1 (open) or 0 (closed) by `dt / duration`. Returns the new
--- progress. A slot seen for the first time while open starts at 0, so the first frame is
--- already the first step of the entrance. While it moves it asks for a frame.
function transition.step(ui, slot, open, opts)
  local seconds = transition.duration(ui, opts)
  local target = open and 1 or 0
  local progress = slot.progress
  if progress == nil then progress = 0 end
  if seconds <= 0 then
    progress = target
  elseif progress < target then
    progress = math.min(target, progress + (ui.dt or 0) / seconds)
  elseif progress > target then
    progress = math.max(target, progress - (ui.dt or 0) / seconds)
  end
  if progress ~= target then ui:request_frame(1 / 60) end
  slot.progress = progress
  return progress
end

--- Ease-out: fast at first, settling at the end. Returns 0..1.
function transition.ease(progress)
  local p = math.max(0, math.min(1, progress or 0))
  return 1 - (1 - p) * (1 - p)
end

-- Every backend call a recording keeps (everything that draws or changes draw state).
local DRAW = { "rect", "line", "circle", "polygon", "print", "draw_image", "set_color", "set_font",
  "push_clip", "pop_clip", "set_blend", "set_shader", "push_transform", "pop_transform", "canvas_draw" }

--- A backend that forwards to `base` with alpha multiplied and every coordinate moved. Every
--- argument past the coordinates (an outline width, an image source, a print decoration) is
--- passed through as given.
local function shifted(base, alpha, dx, dy)
  local proxy = setmetatable({}, { __index = base })
  function proxy.set_color(color)
    base.set_color({ color[1], color[2], color[3], (color[4] or 1) * alpha })
  end
  function proxy.rect(mode, x, y, w, h, ...) base.rect(mode, x + dx, y + dy, w, h, ...) end
  function proxy.line(x1, y1, x2, y2, ...) base.line(x1 + dx, y1 + dy, x2 + dx, y2 + dy, ...) end
  function proxy.circle(mode, x, y, ...) base.circle(mode, x + dx, y + dy, ...) end
  function proxy.polygon(mode, points, ...)
    local moved = {}
    for index = 1, #points, 2 do
      moved[index] = points[index] + dx
      moved[index + 1] = points[index + 1] + dy
    end
    base.polygon(mode, moved, ...)
  end
  function proxy.print(content, x, y, ...) base.print(content, x + dx, y + dy, ...) end
  function proxy.draw_image(handle, x, y, w, h, tint, ...)
    local t = tint or { 1, 1, 1, 1 }
    base.draw_image(handle, x + dx, y + dy, w, h, { t[1], t[2], t[3], (t[4] or 1) * alpha }, ...)
  end
  function proxy.push_clip(x, y, w, h) base.push_clip(x + dx, y + dy, w, h) end
  if base.canvas_draw then
    -- A cached region's picture (premultiplied): moved, and faded by its optional alpha.
    function proxy.canvas_draw(handle, x, y, a)
      base.canvas_draw(handle, x + dx, y + dy, (a or 1) * alpha)
    end
  end
  return proxy
end

--- Draw `fn` faded and slid by progress `p`. `opts`: slide (pixels to travel; positive comes up
--- from below), slide_x. At p = 1 `fn` draws straight to the backend, so a settled overlay
--- costs nothing and produces exactly the operations it did before transitions existed. While
--- `fn` draws faded, `ui.transition_depth` is above 0: a `ui:cached` region inside draws live
--- rather than baking a half-faded frame into its picture.
function transition.paint(ui, p, opts, fn)
  local eased = transition.ease(p)
  local slide = (opts and opts.slide) or 0
  local slide_x = (opts and opts.slide_x) or 0
  local dx, dy = (1 - eased) * slide_x, (1 - eased) * slide
  if eased >= 1 then return fn() end
  local depth = ui.transition_depth or 0
  local base = ui.backend
  ui.backend = shifted(base, eased, dx, dy)
  ui.transition_depth = depth + 1
  local ok, err = xpcall(fn, debug.traceback)
  ui.backend = base
  ui.transition_depth = depth
  if not ok then error(err, 0) end
end

--- Run `fn` and keep a copy of every drawing call it made. Returns the recording, a plain list
--- `replay` can paint again later with no zones and no input.
function transition.record(ui, fn)
  local base = ui.backend
  local ops = {}
  local proxy = setmetatable({}, { __index = base })
  for _, name in ipairs(DRAW) do
    local forward = base[name]
    if forward then
      proxy[name] = function(...)
        ops[#ops + 1] = { name, select("#", ...), ... }
        return forward(...)
      end
    end
  end
  ui.backend = proxy
  local results = { xpcall(fn, debug.traceback) }
  ui.backend = base
  if not results[1] then error(results[2], 0) end
  return ops, unpack(results, 2)
end

--- Paint a recording again at progress `p` (see `paint`). Registers nothing: an exit is a
--- picture of the thing leaving, never the thing.
function transition.replay(ui, ops, p, opts)
  if not ops or p <= 0 then return end
  transition.paint(ui, p, opts, function()
    local backend = ui.backend
    for _, op in ipairs(ops) do
      backend[op[1]](unpack(op, 3, 2 + op[2]))
    end
  end)
end

return transition
