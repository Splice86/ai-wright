-- The Ui object: one per window, and the whole event contract.
--
-- Immediate mode with explicit rects, done properly:
--
--   ui:begin_frame(dt)          resolve last frame's input against last frame's rects
--   if ui:button{ id = "ok", rect = r, label = "OK" } then ... end
--   ui:end_frame()              report the cursor, run unclaimed shortcuts, retire state
--
-- A widget returns its result instead of taking a callback, so a screen reads as a function
-- of its state. Input is resolved at the start of the next frame against the zones that were
-- just drawn -- a click always lands on what the person saw, never on a layout that is about
-- to change.
--
-- The rules that make it portable:
--   * every id is a string or number, and is the widget's whole identity across frames;
--   * animation comes from `dt`, never the clock, so a recorded input sequence replays to the
--     same pixels; deadlines use an injected clock (`ui:now()`), so a test can fake those too;
--   * the toolkit never calls a host API: it calls the backend table (see backend.lua);
--   * a layer (menu, dialog, tooltip) is a draw-order and input-capture concept, not a
--     second renderer.

local rect = require("modules.core.rect")
local input = require("modules.core.input")
local backends = require("modules.core.backend")
local themelib = require("modules.core.theme")
local router = require("modules.core.router")
local inspect = require("modules.core.inspect")
local state = require("modules.core.state")
local clipboard = require("modules.core.clipboard")
local touch = require("modules.core.touch")
local actions = require("modules.core.actions")
local keys = require("modules.core.keys")
local geometry = require("modules.core.geometry")
local focus = require("modules.core.focus")
local dragdrop = require("modules.core.dragdrop")
local log = require("modules.core.log")
local cache = require("modules.core.cache")

-- A monotonic wall clock for deadlines. `ui.time` is the animation clock (a function of `dt`,
-- so a recorded input sequence replays); a deadline is about the real world, so it needs the
-- host's clock. `os.clock` is the fallback for headless specs, which pass their own `now`.
local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local Ui = {}
Ui.__index = Ui

function Ui.new(opts)
  opts = opts or {}
  local backend = backends.check(assert(opts.backend, "ai-wright: Ui.new needs a backend"))
  local self = setmetatable({}, Ui)
  self.backend = backend
  self.theme = opts.theme or themelib.build({ backend = backend, palette = opts.palette, scale = opts.scale,
    density = opts.density })
  self.scale = opts.scale or self.theme.scale or 1
  self.platform = opts.platform or (backend.platform and backend.platform()) or "linux"
  self.mod_key = input.mod_key(self.platform)

  local width, height
  if opts.width and opts.height then
    width, height = opts.width, opts.height
  else
    width, height = backend.size()
  end
  self.width, self.height = width or 1024, height or 640
  self.fixed_size = (opts.width ~= nil and opts.height ~= nil)

  self.queue = input.queue()
  self.states = {}
  self.anims = {}
  self.anim_seen = {}
  self.zones = {}
  self.prev_zones = {}
  self.layers = {}
  self.prev_layers = {}
  self.frame_layers = {}
  self.depth = 0
  self.layer_stack = {}

  self.clock = opts.clock or default_clock
  self.invalidated = true
  self.wake_at = nil
  self.awake = {}        -- reasons this frame asked to keep the window awake (`Ui:continuous`)
  self.prev_awake = {}
  self.frame = 0
  self.time = 0
  self.dt = 0
  self.focus = nil
  self.pending_focus = nil
  self.pointer = { x = -1, y = -1 }
  self.modifier_state = {}
  self.pending_keys = {}
  self.pending_text = {}

  self.hover_id = nil
  self.pressed_id = nil
  self.click_id = nil
  self.release_id = nil
  self.click_count = 0
  self.click_point = nil
  self.release_point = nil
  self.drag = nil
  self.wheel_id = nil
  self.wheel_dx = 0
  self.wheel_dy = 0
  self.pointer_owner = {}   -- button -> "ui" | "world", from press to release
  self.button_press = {}    -- button (2, 3, ...) -> the zone pressed and its drag, while held
  self.button_click = {}    -- button -> id, this frame
  self.button_release = {}  -- button -> id, this frame
  self.unclaimed = {}       -- pointer events the UI did not take, this frame
  self.files_drop = {}      -- zone id -> files dropped on it from outside, this frame
  self.files_unclaimed = {} -- files dropped where no zone accepts them, this frame
  self.in_frame = false
  self.cursor_kind = nil
  self.cursor_used = nil
  self.shortcuts = {}
  self.shortcut_order = {}
  self.deferred = {}
  self.last_click = nil
  self.edited = {}
  self.clip_buffer = ""
  self.errors = opts.errors or "print"
  self.touches = {}
  self.touch_primary = nil
  self.touch_hold = nil
  self.touch_moved = false
  self.touch_scroll_zone = nil
  self.touch_pan_dx = 0
  self.touch_pan_dy = 0
  self.touch_at = -100
  self.touch_slop = opts.touch_slop            -- nil: the theme's `touch_slop`
  self.touch_held_id = nil                     -- the zone a finger has just held (this frame)
  self.touch_text = nil                        -- the field a finger tapped: it wants a keyboard
  self.touch_lifted_zone = nil
  self.touch_unclaimed = {}                    -- fingers the UI did not take, this frame
  self.touch_zoned = {}                        -- zone id -> fingers on a `gestures` zone
  self.context_asked = {}                      -- zones asked `right_clicked` this frame
  self.prev_context = {}
  self.ask_system_keyboard = opts.system_keyboard ~= false
  self.system_keyboard_shown = false
  self.keyboard_rect = nil                     -- what an on-screen keyboard covers, this frame
  self.prev_keyboard_rect = nil
  self.dnd = nil
  self.drop = nil
  self.drop_hover = nil
  self.ime = { text = "", start = 0, length = 0 }
  self.ime_caret = nil
  self.ime_rect_sent = nil
  self.publish_a11y = opts.accessibility ~= false
  if opts.scaling then self:scale_to(opts.scaling) end
  return self
end

-- -- geometry ------------------------------------------------------------

function Ui:size()
  return geometry.size(self)
end

function Ui:root()
  return geometry.root(self)
end

-- -- scale ---------------------------------------------------------------

--- A design size at the current scale, rounded to a whole pixel: the same rounding the
--- theme applies to its spacing and type, so `ui:px(12)` lines up with `theme.space.md`.
function Ui:px(n)
  return math.floor(n * self.scale + 0.5)
end

--- Rebuild the theme at `scale` (fonts, spacing, sizes). A no-op when it is unchanged, so
--- it is safe to call every frame. Returns true when the theme was replaced: anything that
--- kept a reference to the old `ui.theme` must read it again.
function Ui:set_scale(scale)
  if scale == self.scale and self.theme.scale == scale then return false end
  self.theme = themelib.rescale(self.theme, self.backend, scale)
  self.scale = scale
  self:invalidate()
  return true
end

--- Scale with the window: `spec` is `theme.fit_scale`'s ({ width=, height=, min=, max=,
--- user=, dpi=, step= }), re-evaluated at each `begin_frame` and applied only when the
--- result changes. `ui:scale_to(nil)` stops following and keeps the current scale. Change a
--- setting (the player's UI scale) by calling it again with the new spec.
function Ui:scale_to(spec)
  self.scaling = spec
  if spec then self:rescale() end
end

--- Apply the scaling spec to the current window size now. Returns true if the theme changed.
function Ui:rescale()
  if not self.scaling then return false end
  local dpi = self.scaling.dpi and self.backend.dpi and self.backend.dpi() or 1
  return self:set_scale(themelib.fit_scale(self.scaling, self.width, self.height, dpi))
end

-- -- state ---------------------------------------------------------------

function Ui:state(id)
  return state.get(self, id)
end

function Ui:forget(id)
  state.forget(self, id)
  cache.forget(self, id)
end

function Ui:animate(key, target, speed)
  return state.animate(self, key, target, speed)
end

function Ui:is_edited(id, window)
  return state.is_edited(self, id, window)
end

function Ui:mark_edited(id)
  state.mark_edited(self, id)
end

function Ui:caret_visible(id)
  return state.caret_visible(self, id)
end

-- -- zones ---------------------------------------------------------------

--- Register a rectangle that was just drawn. `spec` may carry:
---   id, rect, focusable, draggable, role, label, value, cursor, scrollable, context_menu
---   (true: a right click opens a menu here; a zone that asks `right_clicked` says so already)
---   accepts_files  true: files dropped on the window here are this zone's (`ui:files_dropped`)
--- A zone is how the *next* frame's pointer knows what it is over. Drawn inside `ui:cached`,
--- it is given `cache` = that region's id.
function Ui:zone(spec)
  assert(spec and spec.rect and spec.id ~= nil, "ai-wright: zone needs an id and a rect")
  local zone = spec
  zone.layer = self.depth
  -- The cached region drawing it, if any, so an action on the zone can redraw that region.
  local watch = self.cache_watch
  if watch and zone.cache == nil then zone.cache = watch.id end
  self.zones[#self.zones + 1] = zone
  if self.depth > 0 then
    local layer = self.layer_stack[self.depth]
    if layer then layer.zones[#layer.zones + 1] = zone end
  end
  return zone
end

--- The zone under a point, honoring the topmost capturing layer. See router.lua.
function Ui:hit(x, y, filter)
  return router.hit(self, x, y, filter)
end

--- Would the UI take a pointer event at (x, y) on the frame now on screen? True over any zone
--- and anywhere a capturing layer is open. Returns wants, zone_id. Safe between frames (in a
--- host callback) and inside one.
function Ui:wants_pointer(x, y)
  return router.wants(self, x, y)
end

--- The pointer events this frame that the UI did not take, in arrival order: what belongs to
--- the world under the UI. Each is { type = "pointer_down"|"pointer_up"|"wheel"|
--- "pointer_cancel", x, y, button, dx, dy, mods, clicks }. A press and its release always go
--- to the same side. Valid from `begin_frame` until the next one.
function Ui:unclaimed_pointer()
  return self.unclaimed
end

-- -- layers --------------------------------------------------------------

--- Begin an overlay: a menu, a dialog, a tooltip. While it is open it is drawn last, and a
--- capturing layer owns the pointer and the keyboard.
---   id       stable identity
---   rect     the interactive area (screen coords)
---   capture  true: nothing underneath receives input (default for modal)
---   modal    true: also blocks global shortcuts (default = capture)
---   keyboard true: focus may live inside
---   dismiss  function(reason, x, y): escape, outside click, or explicit close
---   ambient  true: drawn and hit above everything, but owns no focus and no Escape, and
---            hands no focus back when it closes (the on-screen keyboard). Use capture=false.
function Ui:begin_layer(spec)
  local depth = #self.layer_stack + 1
  local capture = spec.capture
  if capture == nil then capture = spec.modal ~= false end
  local modal = spec.modal
  if modal == nil then modal = capture end
  -- A layer is rebuilt every frame. It is still the *same* layer while its id keeps
  -- appearing, so the focus it displaced is saved once, on the frame it opened.
  local previous = nil
  for index = #self.prev_layers, 1, -1 do
    if self.prev_layers[index].id == spec.id then
      previous = self.prev_layers[index]
      break
    end
  end
  local layer = {
    id = spec.id,
    rect = spec.rect or self:root(),
    capture = capture,
    modal = modal,
    keyboard = spec.keyboard ~= false,
    dismiss = spec.dismiss,
    zones = {},
    layer_index = depth,
    opened = previous == nil,
    saved_focus = previous and previous.saved_focus or self.focus,
    depth = depth,
    ambient = spec.ambient or nil,
  }
  self.layer_stack[depth] = layer
  self.frame_layers[#self.frame_layers + 1] = layer
  self.depth = depth
  if self.backend.flush then self.backend.flush() end   -- a batching backend keeps layers apart
  return layer
end

function Ui:end_layer()
  if self.backend.flush then self.backend.flush() end
  local layer = self.layer_stack[self.depth]
  self.layer_stack[self.depth] = nil
  self.depth = self.depth - 1
  return layer
end

function Ui:top_layer()
  return self.frame_layers[#self.frame_layers]
end

function Ui:layer_open(id)
  for index = #self.layers, 1, -1 do
    if self.layers[index].id == id then return true end
  end
  for index = #self.frame_layers, 1, -1 do
    if self.frame_layers[index].id == id then return true end
  end
  return false
end

-- -- focus ---------------------------------------------------------------

function Ui:focus_on(id)
  focus.on(self, id)
  self:invalidate()
end

function Ui:is_focused(id)
  return focus.is(self, id)
end

--- Does the code drawing right now sit where the keyboard is? False behind a layer that owns
--- the keyboard (an open menu, a dialog).
function Ui:keyboard_here()
  return focus.reaches(self)
end

--- Focused *and* reachable: the question a widget asks before it takes a key or text. A
--- field behind an open menu is still focused (its ring, its caret, the place focus returns
--- to) but the keys belong to the menu.
function Ui:has_keyboard(id)
  return focus.is(self, id) and focus.reaches(self)
end

function Ui:focus_order()
  return focus.order(self)
end

function Ui:focus_next(direction)
  return focus.next(self, direction)
end

-- -- the frame -----------------------------------------------------------

-- -- on-demand drawing --------------------------------------------------

--- Ask for a frame even though no input arrived. A socket message, a finished job, a button
--- whose state changed from a timer: anything that changes what the window would draw.
function Ui:invalidate()
  self.invalidated = true
  local watch = self.cache_watch          -- asked while a cached region draws: it is animating
  if watch and not watch.busy then watch.busy = "frame" end
end

--- Ask for a frame after `after` seconds. Widgets use this for the one thing only they know:
--- a caret blink, a toast expiry, an animation that has not settled.
function Ui:request_frame(after)
  if not after or after <= 0 then
    self:invalidate()
    return
  end
  local watch = self.cache_watch
  if watch and not watch.busy then watch.busy = "frame" end
  local at = self:now() + after
  if self.wake_at == nil or at < self.wake_at then self.wake_at = at end
end

--- Would a frame do anything? The loop asks this after input, I/O and deadlines.
function Ui:needs_frame(now)
  if self.invalidated then return true end
  if self.wake_at == nil then return false end
  return (now or self:now()) >= self.wake_at
end

--- Keep the window redrawing for as long as the caller keeps asking: a video, a live canvas, a busy spinner,
--- a program view. This is an OPT-IN. The default is the opposite: an idle window draws nothing.
---
---     function my_canvas(ui, rect)
---       ui:continuous("my_canvas")          -- every wake, up to the loop's ~60Hz cap
---       ui:continuous("my_video", 30)       -- or paced: about 30 frames a second
---       ...draw...
---     end
---
--- It is asked *during the draw*, every frame, so it ends by itself: the frame the element is not drawn (its
--- page closed, its window hidden) or stops asking, the window goes back to sleep. There is nothing to turn
--- off and nothing to leak, which is why this is a call and not a flag.
---
--- `reason` names the asker. It is the answer to "why is this window awake?": it is in the log (debug level,
--- when a reason starts and stops), in `ui:awake_reasons()`, and in the accessibility snapshot's `awake`.
--- `fps` (optional) paces the redraw; without it every wake draws.
function Ui:continuous(reason, fps)
  assert(type(reason) == "string" and reason ~= "", "ai-wright: continuous needs a reason naming the asker")
  if self.awake[reason] == nil then
    self.awake[reason] = fps or true
    if self.prev_awake[reason] == nil then
      log.debug("redraw", { state = "on", reason = reason, fps = fps })
    end
  end
  if fps and fps > 0 then
    self:request_frame(1 / fps)
  else
    self:invalidate()
  end
end

--- Who asked to keep this window awake in the frame just drawn, sorted. Empty for an idle window.
function Ui:awake_reasons()
  local out = {}
  for reason in pairs(self.awake) do out[#out + 1] = reason end
  table.sort(out)
  return out
end

function Ui:now()
  return self.clock()
end

function Ui:queue_event(event)
  keys.push(self, event)
  self:invalidate()
end

function Ui:begin_frame(dt)
  self.invalidated = false
  self.wake_at = nil
  self.prev_awake = self.awake
  self.awake = {}
  self.frame = self.frame + 1
  self.dt = dt or 0
  self.time = self.time + self.dt
  self.prev_zones = self.zones
  self.prev_layers = self.layers
  self.zones = {}
  self.layers = {}
  self.frame_layers = {}
  self.layer_stack = {}
  self.depth = 0
  self.in_frame = true
  -- A batching backend records this frame's draws until `end_frame` (backend/love.lua).
  if not self.batch_open and self.backend.batch_begin then
    self.batch_open = true
    self.backend.batch_begin()
  end

  self.hover_id = nil
  self.pressed_id = nil
  self.click_id = nil
  self.release_id = nil
  self.click_count = 0
  self.click_point = nil
  self.release_point = nil
  self.wheel_id = nil
  self.wheel_dx = 0
  self.wheel_dy = 0
  self.cursor_kind = nil
  self.deferred = {}
  self.touch_pan_dx = 0
  self.touch_pan_dy = 0
  self.right_click_id = nil
  self.right_click_point = nil
  self.button_click = {}
  self.button_release = {}
  self.unclaimed = {}
  self.files_drop = {}
  self.files_unclaimed = {}
  self.drop = nil
  self.drop_hover = nil
  self.ime_caret = nil
  self.touch_pan_dx = 0
  self.touch_pan_dy = 0
  self.touch_held_id = nil
  self.touch_lifted_zone = nil
  self.touch_unclaimed = {}
  self.touch_zoned = {}
  self.prev_context = self.context_asked
  self.context_asked = {}
  self.prev_keyboard_rect = self.keyboard_rect
  self.keyboard_rect = nil
  -- A finger that lifted last frame hovers nothing now (see touch.lua).
  if self.touch_lift then
    self.touch_lift = false
    if self.touch_primary == nil then
      self.pointer = { x = -1, y = -1 }
      self.hover_id = nil
    end
  end

  if not self.fixed_size then
    self.width, self.height = self.backend.size()
  end
  if self.scaling then self:rescale() end

  local events = self.queue:drain()
  for _, event in ipairs(events) do
    self:dispatch(event)
  end

  -- A finger held still is a long press: the only right-click a touch screen has.
  touch.hold(self)
  -- The panned zone's movement and pinch this frame (`ui:pan`, `ui:zoom`).
  touch.frame(self)

  -- Hover is a function of the pointer, not of a move event: a stationary mouse over a
  -- button still hovers it.
  if self.pointer.x >= 0 then
    local zone = router.hover(self, self.pointer.x, self.pointer.y)
    self.hover_id = zone and zone.id or nil
    if self.dnd then
      self.drop_hover = (zone and zone.accepts and zone.accepts(self.dnd.payload))
        and zone.id or nil
    end
  end
end

local function raw_done(backend, ...)
  backend.raw_end()
  return ...
end

--- Draw with the host's graphics API directly, in the middle of a frame: a program view, a canvas,
--- a 3D panel. A batching backend holds the frame's draws until a flush, so drawing around it
--- would land under widgets drawn before it; `raw` flushes first, then calls `draw(...)` and
--- returns what it returns. Inside it nothing is held back: backend draws and LÖVE draws keep
--- the order they are made in. Without batching it only calls `draw`.
---
---     ui:raw(function() love.graphics.draw(canvas, x, y) end)
function Ui:raw(draw, ...)
  local backend = self.backend
  if not backend.raw_begin then
    if backend.flush then backend.flush() end
    return draw(...)
  end
  backend.raw_begin()
  return raw_done(backend, draw(...))
end

--- Draw something after everything else in this frame. A menubar opens a dropdown from the
--- top of the screen, but the dropdown must paint over the body that is drawn after it; the
--- same problem a tooltip has. Deferring is the immediate-mode answer to z-order. A draw
--- deferred from inside a deferred draw (a context menu on a popup's field) runs after it,
--- in the same frame.
function Ui:defer(draw)
  self.deferred[#self.deferred + 1] = draw
end

--- Draw `fn` as a cached region: while `opts.key` is unchanged and nothing invalidates it, the
--- region is drawn from a canvas and `fn` is not called; its zones are registered again from a
--- copy. opts: rect (required), key, max_age (seconds), enabled. See cache.lua and
--- docs/PERFORMANCE.md, "Canvases for static content".
function Ui:cached(id, opts, fn, ...)
  return cache.draw(self, id, opts, fn, ...)
end

--- Draw a cached region again on its next quiet frame (nil: every region).
function Ui:invalidate_cache(id)
  cache.invalidate(self, id)
end

--- What the region caches hold: entries, hits, renders, direct, bytes, regions. See cache.lua.
function Ui:cache_stats()
  return cache.stats(self)
end

function Ui:end_frame()
  for reason in pairs(self.prev_awake) do
    if self.awake[reason] == nil then log.debug("redraw", { state = "off", reason = reason }) end
  end
  -- A deferred draw may defer another (a popup's field opens its context menu): drain until
  -- nothing is left. A draw that defers itself every time is a bug, not a z-order.
  local rounds = 0
  while #self.deferred > 0 do
    rounds = rounds + 1
    if rounds > 64 then
      self.deferred = {}
      error("ui:defer: deferred draws kept deferring more after 64 rounds", 0)
    end
    local deferred = self.deferred
    self.deferred = {}
    for _, draw in ipairs(deferred) do draw() end
  end

  -- Layers drawn this frame replace last frame's for the next hit test.
  local before = self.prev_layers
  self.layers = self.frame_layers
  self.frame_layers = {}
  self.layer_stack = {}
  self.in_frame = false

  -- A layer that stopped being drawn has closed: hand its displaced focus back.
  for _, old in ipairs(before) do
    local still = false
    for _, current in ipairs(self.layers) do
      if current.id == old.id then still = true break end
    end
    if not still and old.saved_focus and not old.ambient then self.pending_focus = old.saved_focus end
  end

  if self.pending_focus then
    self.focus = self.pending_focus
    self.pending_focus = nil
  end

  -- Cursor: the hovered zone asked for it. (Widgets always set `cursor` on the zone; the
  -- instance state is the wrong place to look.)
  local kind = "arrow"
  if self.hover_id then
    local zone = self:find_zone(self.hover_id)
    if zone and zone.cursor then kind = zone.cursor end
  end
  if self.cursor_kind then kind = self.cursor_kind end
  if kind ~= self.cursor_used then
    self.cursor_used = kind
    if self.backend.use_cursor and self.backend.cursor then
      local handle = self.backend.cursor(kind)
      if handle then self.backend.use_cursor(handle) end
    end
  end

  -- A drag is drawn over everything, including overlays: it is the thing the person is
  -- holding, and it must follow the pointer.
  if self.dnd then self:draw_drag_ghost() end
  if self.batch_open then
    self.batch_open = false
    self.backend.batch_end()      -- submits the frame's draws
  end

  -- The accessibility tree is published once per frame, after it is final. A host with no
  -- screen reader to talk to simply does not implement this.
  if self.publish_a11y and self.backend.publish_accessibility then
    self.backend.publish_accessibility(inspect.semantics(self, self.zones), self.focus)
  end
  touch.sync_text_input(self)
  if self.ime_caret and self.backend.ime_rect then
    local r = self.ime_caret
    if not self.ime_rect_sent or self.ime_rect_sent.x ~= r.x or self.ime_rect_sent.y ~= r.y
      or self.ime_rect_sent.w ~= r.w or self.ime_rect_sent.h ~= r.h then
      self.ime_rect_sent = { x = r.x, y = r.y, w = r.w, h = r.h }
      self.backend.ime_rect(r.x, r.y, r.w, r.h)
    end
  end

  -- Unclaimed keys become accelerators. A widget consumes what it handles while drawing, so
  -- a shortcut can never steal a character from a focused field.
  if self:top_capture_keyboard() and #self.pending_keys > 0 then
    router.run_shortcuts(self)
  end
  for index = #self.pending_keys, 1, -1 do table.remove(self.pending_keys, index) end
  for index = #self.pending_text, 1, -1 do table.remove(self.pending_text, index) end

  -- Retire state for widgets nobody has asked about in a while, and region caches with it.
  state.sweep(self)
  cache.sweep(self)
end

function Ui:top_capture_keyboard()
  local top = self.layers[#self.layers]
  if not top then return true end
  if not top.modal then return true end
  return top.keyboard
end

--- Register a global accelerator. `mod` means cmd on macOS and ctrl elsewhere.
-- -- drag and drop -------------------------------------------------------

function Ui:begin_drag(payload, opts)
  return dragdrop.begin(self, payload, opts)
end

function Ui:is_dragging_payload()
  return self.dnd ~= nil
end

function Ui:drag_payload()
  return self.dnd and self.dnd.payload or nil
end

function Ui:cancel_drag()
  dragdrop.cancel(self)
end

function Ui:is_drop_hover(id)
  return self.drop_hover == id
end

--- The payload dropped on `id` this frame, or nil. A target calls this while drawing itself.
function Ui:dropped_on(id)
  if self.drop and self.drop.zone == id then return self.drop.payload end
  return nil
end

--- The files and directories dropped from outside the window on `id` this frame, as
--- `{ { path = string, directory = bool }, ... }` in arrival order, or nil. Only a zone registered
--- with `accepts_files = true` receives them; several files dropped at once arrive in one list.
function Ui:files_dropped(id)
  return self.files_drop[id]
end

--- Files dropped this frame where no zone accepts them (and no capturing layer refused them):
--- `{ { path, directory, x, y }, ... }`, empty when none. What belongs to the world under the UI.
function Ui:unclaimed_files()
  return self.files_unclaimed
end

function Ui:draw_drag_ghost()
  dragdrop.draw_ghost(self)
end

-- -- touch ---------------------------------------------------------------

function Ui:is_touch() return touch.active(self) end
function Ui:touch_pan() return touch.pan(self) end
function Ui:touch_zone() return touch.zone(self) end
--- The scroll zone a panning finger lifted from this frame: where a fling starts.
function Ui:touch_lifted() return touch.lifted(self) end

--- A finger held `id` still past the hold time this frame, and `id` has no context action.
--- The signal for a tooltip: a touch screen has no hover.
function Ui:held(id) return self.touch_held_id ~= nil and self.touch_held_id == id end

--- `id` was held (as `held`) and the finger is still down.
function Ui:holding(id) return touch.holding(self, id) end

--- The touches this frame on fingers the UI did not take (they landed on the world), in
--- arrival order: { type = "touch_down"|"touch_move"|"touch_up"|"touch_cancel", id, x, y,
--- dx, dy }. Feed them to `modules.core.gesture`. Valid from `begin_frame` until the next one.
function Ui:unclaimed_touches() return self.touch_unclaimed end

local NO_TOUCHES = setmetatable({}, { __newindex = function() error("read-only") end })

--- The touches this frame on fingers that landed on zone `id`, registered with
--- `gestures = true` (a map, an image viewer, a node graph): the same events as
--- `unclaimed_touches`, for the zone's own `modules.core.gesture` recogniser. The first
--- finger still presses the zone (a tap is `ui:clicked(id)`); a second one cancels that press.
function Ui:zone_touches(id) return self.touch_zoned[id] or NO_TOUCHES end

--- This frame's pan of a `pannable = true` zone: dx, dy, the way its content follows the
--- finger (one finger, or the centre of two). After a flick it coasts and slows (dt-driven);
--- a new touch on it stops that. A tap is still a tap: nothing moves before the pan
--- threshold. opts.mouse = 1 (drag on the zone's own empty space) or 3 (middle drag) pans
--- it with a mouse too. Ask once per frame (asking again answers the same).
function Ui:pan(id, opts) return touch.pan_of(self, id, opts) end

--- This frame's pinch on a zone with `pannable = true, zoomable = true`: scale (multiply
--- the zoom by it) and the focal point x, y; 1, nil, nil when there is none.
function Ui:zoom(id) return touch.zoom_of(self, id) end

--- Is a pannable zone still moving after a flick?
function Ui:pan_coasting(id) return touch.coasting(self, id) end

--- The editable field a finger tapped, while it keeps focus: it wants a keyboard. nil
--- otherwise (a mouse click, a pan that began on it, focus moved away, `hide_keyboard`).
function Ui:wants_text_input() return self.touch_text end

--- Stop asking for a keyboard for the focused field; it keeps focus. A tap on it asks again.
function Ui:hide_keyboard()
  self.touch_text = nil
  self:invalidate()
end

--- Is the platform showing its own on-screen keyboard (the backend's `text_input` said so)?
function Ui:system_keyboard() return self.system_keyboard_shown == true end

--- Where an on-screen keyboard covers the window: the rect `osk` drew this frame, else the
--- last frame's, else nil. Layout and scroll views keep the focused field above it.
function Ui:keyboard_cover() return self.keyboard_rect or self.prev_keyboard_rect end
function Ui:set_keyboard_cover(r) self.keyboard_rect = r end

--- Mouse events right after a touch are the host's own emulation; acting on both would
--- click twice for one finger.
function Ui:mouse_blocked() return touch.mouse_blocked(self) end

function Ui:touch_down(event)
  touch.down(self, event)
end

function Ui:touch_move(event)
  touch.move(self, event)
end

function Ui:touch_up(event)
  touch.up(self, event)
end

function Ui:touch_cancel(event)
  touch.cancel(self, event)
end

--- Tell the host where the text caret is, so an IME candidate window lands next to it.
function Ui:ime_rect(x, y, w, h)
  self.ime_caret = { x = x, y = y, w = w, h = h }
end

function Ui:ime_preedit()
  return self.ime
end

--- Register a global accelerator. `mod` means cmd on macOS and ctrl elsewhere.
function Ui:shortcut(binding, action)
  if not self.shortcuts[binding] then
    self.shortcut_order[#self.shortcut_order + 1] = binding
  end
  self.shortcuts[binding] = { action = action, binding = binding }
  return self
end

-- -- input dispatch ------------------------------------------------------

function Ui:dispatch(event)
  router.dispatch(self, event)
end

-- -- widget queries ------------------------------------------------------

function Ui:is_hovered(id)
  return self.hover_id == id
end

function Ui:is_pressed(id)
  return self.pressed_id == id
end

-- `button` is 1 (left, the default), 2 (right) or 3 (middle) in the queries below. The left
-- button keeps its own rules (focus, `draggable`); the others track any zone they press.
function Ui:is_active(id, button)
  if button and button ~= 1 then
    local press = self.button_press[button]
    return press ~= nil and press.id == id
  end
  return self.press_id == id or (self.drag ~= nil and self.drag.id == id)
end

function Ui:is_dragging(id, button)
  if button and button ~= 1 then return self:is_active(id, button) end
  return self.drag ~= nil and self.drag.id == id
end

--- Pressed and released on `id`. For button 2 this fires on the release; `right_clicked`
--- stays the press-time answer a context menu wants.
function Ui:clicked(id, button)
  if button and button ~= 1 then
    if button == 2 and id ~= nil then self.context_asked[id] = true end
    return self.button_click[button] == id
  end
  return self.click_id == id
end

function Ui:released(id, button)
  if button and button ~= 1 then return self.button_release[button] == id end
  return self.release_id == id
end

function Ui:right_clicked(id)
  -- Asking is what makes a long press on `id` a context click rather than a hold (touch.lua).
  if id ~= nil then self.context_asked[id] = true end
  return self.right_click_id == id
end

function Ui:clicks()
  return self.click_count > 0 and self.click_count or 1
end

function Ui:pointer_at()
  return self.pointer.x, self.pointer.y
end

function Ui:drag_delta(button)
  if button and button ~= 1 then
    local press = self.button_press[button]
    if not press then return 0, 0 end
    return press.dx, press.dy
  end
  if not self.drag then return 0, 0 end
  return self.drag.dx, self.drag.dy
end

function Ui:press_point()
  local point = self.click_point or self.pointer
  return point.x, point.y
end

function Ui:wheel_delta(id)
  if self.wheel_id ~= id then return 0, 0 end
  return self.wheel_dx, self.wheel_dy
end

function Ui:mods()
  return self.modifier_state
end

function Ui:mod_down(name)
  return self.modifier_state[name or self.mod_key] == true
end

function Ui:set_cursor(kind)
  self.cursor_kind = kind
end

--- Perform an accessibility action on a widget, by id. See actions.lua.
function Ui:action(id, action, value)
  return actions.perform(self, id, action, value)
end

function Ui:take_key(matcher, peek)
  return keys.take(self, matcher, peek)
end

function Ui:take_text()
  return keys.text(self)
end

function Ui:has_key(matcher)
  return keys.has(self, matcher)
end

-- -- clipboard -----------------------------------------------------------

function Ui:clipboard_get()
  return clipboard.get(self)
end

function Ui:clipboard_set(text)
  clipboard.set(self, text)
end

-- -- introspection -------------------------------------------------------

--- Read-only views over the last frame. See inspect.lua.
function Ui:snapshot()
  return inspect.snapshot(self)
end

function Ui:semantics()
  return inspect.semantics(self)
end

function Ui:find_zone(id)
  return inspect.find_zone(self, id)
end

return Ui
