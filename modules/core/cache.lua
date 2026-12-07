-- Region caching: draw a part of the UI from a picture while nothing it shows has changed.
--
--   ui:cached("side", { rect = r, key = model.version }, function()
--     ...300 widgets...
--   end)
--
-- While `key` is unchanged and nothing below invalidates it, the region is drawn from a canvas
-- (one draw call) and `fn` is not called at all: no Lua work, no draws. The zones `fn` registered
-- when the picture was made are registered again from a copy (id, rect, role, label, value,
-- flags), so hit testing, focus traversal, automation and accessibility see every control on a
-- cached frame exactly as on a drawn one.
--
-- A cached frame is only correct while what `fn` would draw is a function of `key`. So the
-- picture is never used:
--   * while the region is live: the pointer or a finger is inside it, a zone in it is focused,
--     pressed or dragged, a key or text arrived this frame, or it is drawn inside a fading
--     `transition.paint` (the picture would keep the fade). Then `fn` draws straight to the
--     screen (hover, press and focus states are never cached), and the next quiet frame makes
--     a new picture;
--   * when the key, the rect, the window size, `ui.scale`, the theme or its palette, the DPI,
--     the layer depth or the code (a live reload replaced a module) changed, or `max_age`
--     seconds passed, or `ui:invalidate_cache(id)` was called (an accessibility `set_value` on
--     a zone in it does this: the zone carries `cache = id`);
--   * when `fn`, the last time it ran, asked for another frame (an animation, a spinner, a
--     caret), deferred a draw (`ui:defer`) or opened a layer: then it keeps drawing straight
--     through until a frame where it does none of those.
--
-- Without a canvas (the headless stub, a backend without `canvas_new`) `ui:cached` calls `fn`
-- every frame: the same draws and zones as without it. `ui.cache_simulate = true` makes it
-- record the backend calls instead of a canvas and replay them on a cached frame, so a spec
-- can prove a cached frame's zones and draws headlessly.
--
-- Cost and rules are in docs/PERFORMANCE.md, "Canvases for static content".

local cache = {}

cache.RETIRE_FRAMES = 600   -- a region not drawn for this many frames releases its canvas
cache.PAD = 2               -- pixels the canvas reaches past the rect on each side

local floor, ceil = math.floor, math.ceil

-- The backend calls a simulated picture records (everything that draws or changes draw state).
local RECORDED = { "rect", "line", "circle", "polygon", "print", "draw_image", "set_color", "set_font",
  "push_clip", "pop_clip", "set_blend", "set_shader", "push_transform", "pop_transform", "clear" }

local closed, cached   -- below cache.draw, which they serve

local function store(ui)
  local s = ui.caches
  if not s then
    s = { entries = {}, count = 0, hits = 0, renders = 0, direct = 0, loaded = {}, epoch = 0, epoch_frame = -1 }
    ui.caches = s
  end
  return s
end

-- A live reload replaces modules in `package.loaded`. Once a frame, any module whose value is not
-- the one seen before moves the epoch on, and every picture made before it is stale. A module
-- required for the first time does not.
local function code_epoch(ui, s)
  if s.epoch_frame == ui.frame then return s.epoch end
  s.epoch_frame = ui.frame
  local seen, changed = s.loaded, false
  for name, value in pairs(package.loaded) do
    local before = seen[name]
    if before ~= value then
      if before ~= nil then changed = true end
      seen[name] = value
    end
  end
  if changed then s.epoch = s.epoch + 1 end
  return s.epoch
end

local function contains(r, x, y)
  return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h
end

-- Is someone interacting with the region right now? Answers the reason, or nil.
local function live(ui, entry, r)
  -- Inside a fading or sliding `transition.paint` the backend is a proxy: a picture taken now
  -- would keep the half-faded frame, so the region draws through it instead.
  if (ui.transition_depth or 0) > 0 then return "transition" end
  local p = ui.pointer
  if p.x >= 0 and contains(r, p.x, p.y) then return "pointer" end
  for _, finger in pairs(ui.touches) do
    if contains(r, finger.x, finger.y) then return "touch" end
  end
  if #ui.pending_keys > 0 or #ui.pending_text > 0 then return "keyboard" end
  local ids = entry.ids
  if ids then
    if ui.focus ~= nil and ids[ui.focus] then return "focus" end
    if ui.pending_focus ~= nil and ids[ui.pending_focus] then return "focus" end
    if ui.press_id ~= nil and ids[ui.press_id] then return "press" end
    if ui.drag and ids[ui.drag.id] then return "drag" end
    for _, press in pairs(ui.button_press) do
      if ids[press.id] then return "press" end
    end
  end
  return nil
end

-- Why the picture cannot be used this frame, or nil when it can.
local function stale(ui, s, entry, opts, x, y, w, h)
  if not entry.picture then return "new" end
  if entry.dirty then return entry.dirty end
  if opts.key ~= entry.key then return "key" end
  if x ~= entry.x or y ~= entry.y or w ~= entry.w or h ~= entry.h then return "rect" end
  if ui.width ~= entry.window_w or ui.height ~= entry.window_h then return "window" end
  if ui.scale ~= entry.scale then return "scale" end
  if ui.theme ~= entry.theme or ui.theme.color ~= entry.palette then return "theme" end
  if ui.depth ~= entry.depth then return "layer" end
  local dpi = ui.backend.dpi and ui.backend.dpi() or 1
  if dpi ~= entry.dpi then return "dpi" end
  if code_epoch(ui, s) ~= entry.epoch then return "reload" end
  if opts.max_age and ui.time - entry.born >= opts.max_age then return "age" end
  return nil
end

-- A watch over one run of `fn`: what it touched and whether it asked for more frames.
-- `Ui:invalidate`/`request_frame` set `busy` on it (fn is animating); `state.get` adds the slots
-- fn touched, which a cached frame keeps alive.
local function watch_begin(ui, id)
  local w = { id = id, frame = ui.frame, zones_from = #ui.zones + 1, deferred = #ui.deferred,
    layers = #ui.frame_layers, states = {}, busy = false }
  ui.cache_watch = w
  return w
end

local function watch_end(ui, w)
  ui.cache_watch = nil
  if #ui.deferred > w.deferred then w.busy = "defer" end
  if #ui.frame_layers > w.layers then w.busy = "layer" end
end

-- A copy of every zone `fn` registered: plain fields and its own rect, so nothing the frame
-- does later can change the recorded one.
local function copy_zones(ui, from)
  local zones, ids = {}, {}
  for index = from, #ui.zones do
    local zone = ui.zones[index]
    local copy = {}
    for key, value in pairs(zone) do copy[key] = value end
    local zr = zone.rect
    copy.rect = { x = zr.x, y = zr.y, w = zr.w, h = zr.h }
    zones[#zones + 1] = copy
    ids[zone.id] = true
  end
  return zones, ids
end

local function release(entry)
  if entry.canvas then
    if entry.release then entry.release(entry.canvas) end
    entry.canvas = nil
  end
  entry.picture = false
  entry.ops = nil
end

-- Run `fn` with every backend draw call written down (the simulated picture).
local function record_ops(ui, fn, ...)
  local base = ui.backend
  local ops = {}
  local proxy = setmetatable({}, { __index = base })
  for _, name in ipairs(RECORDED) do
    local forward = base[name]
    if forward then
      proxy[name] = function(...)
        ops[#ops + 1] = { name, select("#", ...), ... }
        return forward(...)
      end
    end
  end
  ui.backend = proxy
  local results = { xpcall(fn, debug.traceback, ...) }
  ui.backend = base
  if not results[1] then error(results[2], 0) end
  return ops, unpack(results, 2)
end

local function replay_ops(ui, ops)
  local backend = ui.backend
  for index = 1, #ops do
    local op = ops[index]
    backend[op[1]](unpack(op, 3, 2 + op[2]))
  end
end

-- Render `fn` into the entry's canvas (made or remade at this size first). Returns false when the
-- backend could not make one, then fn's results.
local function record_canvas(ui, entry, x, y, w, h, fn, ...)
  local backend = ui.backend
  local dpi = backend.dpi and backend.dpi() or 1
  if not entry.canvas or entry.cw ~= w or entry.ch ~= h or entry.cdpi ~= dpi then
    release(entry)
    local canvas, pw, ph = backend.canvas_new(w, h)
    if not canvas then return false end
    entry.canvas, entry.cw, entry.ch, entry.cdpi = canvas, w, h, dpi
    entry.pw, entry.ph = pw or w, ph or h
    entry.release = backend.canvas_release
  end
  backend.canvas_begin(entry.canvas, x, y)
  local results = { xpcall(fn, debug.traceback, ...) }
  backend.canvas_end()
  if not results[1] then
    entry.picture = false
    error(results[2], 0)
  end
  return true, unpack(results, 2)
end

local function direct_done(ui, entry, w, ...)
  watch_end(ui, w)
  entry.busy = w.busy
  -- The ids drawn now, so focus moving onto one keeps the region live from the next frame.
  local ids = entry.ids or {}
  for index = w.zones_from, #ui.zones do ids[ui.zones[index].id] = true end
  entry.ids = ids
  return ...
end

local function draw_direct(ui, s, entry, id, fn, ...)
  local w = watch_begin(ui, id)
  s.direct = s.direct + 1
  return direct_done(ui, entry, w, fn(...))
end

local function finish_record(ui, s, entry, w, opts, x, y, ww, hh)
  watch_end(ui, w)
  entry.zones, entry.ids = copy_zones(ui, w.zones_from)
  entry.states = w.states
  entry.busy = w.busy
  entry.dirty = false
  entry.picture = true
  entry.key = opts.key
  entry.x, entry.y, entry.w, entry.h = x, y, ww, hh
  entry.window_w, entry.window_h = ui.width, ui.height
  entry.scale, entry.theme, entry.palette = ui.scale, ui.theme, ui.theme.color
  entry.depth = ui.depth
  entry.dpi = ui.backend.dpi and ui.backend.dpi() or 1
  entry.epoch = code_epoch(ui, s)
  entry.born = ui.time
  s.renders = s.renders + 1
end

local function draw_hit(ui, s, entry)
  if entry.canvas then
    ui.backend.canvas_draw(entry.canvas, entry.ox, entry.oy)
  elseif entry.ops then
    replay_ops(ui, entry.ops)
  end
  for _, zone in ipairs(entry.zones) do ui:zone(zone) end
  local states, frame = ui.states, ui.frame
  for sid in pairs(entry.states) do
    local slot = states[sid]
    if slot then slot.seen = frame end
  end
  s.hits = s.hits + 1
end

--- Draw `fn` as a cached region. opts: rect (required: the screen area `fn` draws inside),
--- key (any value: the picture is kept while it is `==` the last one), max_age (seconds),
--- pad (pixels kept past the rect on each side, default 2), enabled (false: just call fn).
--- Returns what `fn` returned when it ran; nothing on a frame drawn from the picture.
function cache.draw(ui, id, opts, fn, ...)
  assert(id ~= nil and type(opts) == "table" and opts.rect, "ai-wright: ui:cached needs an id and opts.rect")
  assert(type(fn) == "function", "ai-wright: ui:cached needs a function to draw")
  local s = store(ui)
  if s.open ~= nil and s.open_frame == ui.frame then
    error("ai-wright: ui:cached('" .. tostring(id) .. "') inside ui:cached('" .. tostring(s.open)
      .. "'): nested caches are not supported; cache the outer region or the inner one", 2)
  end
  ui.cache_watch = nil   -- left over from a frame that raised inside fn
  s.open, s.open_frame = id, ui.frame
  return closed(s, cached(ui, s, id, opts, fn, ...))
end

-- The region is drawn: a ui:cached after this one is not nested in it.
function closed(s, ...)
  s.open = nil
  return ...
end

function cached(ui, s, id, opts, fn, ...)
  local r = opts.rect
  local canvas_ok = ui.backend.canvas_new ~= nil
  if opts.enabled == false or not (canvas_ok or ui.cache_simulate) or r.w <= 0 or r.h <= 0 then
    return fn(...)
  end

  local entry = s.entries[id]
  if not entry then
    entry = { id = id, picture = false, dirty = false }
    s.entries[id] = entry
    s.count = s.count + 1
  end
  entry.seen = ui.frame
  -- Whole pixels: the canvas covers the rect and `pad` around it (an outline centred on the
  -- rect's edge, antialiasing), and is drawn where it was rendered.
  local pad = opts.pad or cache.PAD
  local x, y = floor(r.x - pad), floor(r.y - pad)
  local w, h = ceil(r.x + r.w + pad) - x, ceil(r.y + r.h + pad) - y

  local reason = live(ui, entry, r) or (entry.busy and ("busy:" .. entry.busy)) or nil
  if reason then
    entry.last = reason
    entry.dirty = reason      -- what is on screen now is not the picture: make a new one when quiet
    return draw_direct(ui, s, entry, id, fn, ...)
  end

  reason = stale(ui, s, entry, opts, x, y, w, h)
  if not reason then
    entry.last = "hit"
    draw_hit(ui, s, entry)
    return
  end
  entry.last = reason

  local wch = watch_begin(ui, id)
  if canvas_ok then
    local packed = { record_canvas(ui, entry, x, y, w, h, fn, ...) }
    if not packed[1] then
      -- No canvas at this size (out of memory, too large): draw straight through this frame.
      watch_end(ui, wch)
      entry.picture, entry.dirty = false, false
      s.direct = s.direct + 1
      return fn(...)
    end
    entry.ox, entry.oy = x, y
    finish_record(ui, s, entry, wch, opts, x, y, w, h)
    ui.backend.canvas_draw(entry.canvas, x, y)
    return unpack(packed, 2)
  end
  local packed = { record_ops(ui, fn, ...) }
  entry.ops = packed[1]
  finish_record(ui, s, entry, wch, opts, x, y, w, h)
  return unpack(packed, 2)
end

--- Mark a region stale (nil: every region); the next quiet frame draws it again.
function cache.invalidate(ui, id)
  local s = ui.caches
  if not s then return end
  if id == nil then
    for _, entry in pairs(s.entries) do entry.dirty = "invalidated" end
  elseif s.entries[id] then
    s.entries[id].dirty = "invalidated"
  end
end

--- Release a region's canvas and forget it.
function cache.forget(ui, id)
  local s = ui.caches
  local entry = s and s.entries[id]
  if not entry then return end
  release(entry)
  s.entries[id] = nil
  s.count = s.count - 1
end

--- Once per frame (end_frame): release regions not drawn for `RETIRE_FRAMES` frames.
function cache.sweep(ui)
  local s = ui.caches
  if not s or s.count == 0 then return end
  for id, entry in pairs(s.entries) do
    if ui.frame - (entry.seen or 0) > cache.RETIRE_FRAMES then cache.forget(ui, id) end
  end
end

--- What the caches hold: { entries, hits, renders, direct, bytes, regions = { id = { w, h,
--- pixel_w, pixel_h, bytes, last } } }. `last` is why the region was drawn as it was on the
--- frame it was last seen: "hit", or the reason it was not ("key", "pointer", "busy:frame"...).
function cache.stats(ui)
  local s = ui.caches
  local out = { entries = 0, hits = 0, renders = 0, direct = 0, bytes = 0, regions = {} }
  if not s then return out end
  out.entries, out.hits, out.renders, out.direct = s.count, s.hits, s.renders, s.direct
  for id, entry in pairs(s.entries) do
    local bytes = entry.canvas and (entry.pw * entry.ph * 4) or 0
    out.bytes = out.bytes + bytes
    out.regions[id] = { w = entry.cw, h = entry.ch, pixel_w = entry.pw, pixel_h = entry.ph, bytes = bytes,
      last = entry.last, zones = entry.zones and #entry.zones or 0 }
  end
  return out
end

return cache
