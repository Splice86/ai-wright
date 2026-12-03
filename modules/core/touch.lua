-- Touch, synthesized into the same pointer a mouse produces.
--
-- A toolkit does not need a second widget path for fingers. A tap is a press and a release;
-- a drag is a press that moved; a long press is the only right-click a touch screen has. The
-- one thing touch needs that a mouse does not is *panning*: a finger that moves over a scroll
-- view should scroll it, not start carrying a row. `touch` owns that decision, and the scroll
-- viewport asks it for the frame's delta.
--
-- The decision is made once, when the finger lands:
--
--   * on a zone that drags (a slider, a scrollbar thumb, a splitter, a title bar, a colour
--     square) the finger drags it, exactly as a mouse would, wherever it is;
--   * inside a scroll view, on anything else (a button, a row, a field -- a field and a
--     reorderable row say so with `touch_pan = true`), travel past a few pixels lets go of
--     the press and pans the view instead;
--   * anywhere else the press is an ordinary press: a finger that slides a little on a button
--     and lifts on it still clicks it.
--
-- A finger held still is a *hold*. On a zone that has a context action (one that asked
-- `ui:right_clicked(id)` the frame before, or carries `context = true`), it is a right click,
-- as before. On any other zone it is `ui:held(id)` / `ui:holding(id)`: the signal a tooltip
-- shows itself on. A held zone that drags keeps dragging; one that does not will not click
-- when the finger lifts (the person was asking what it is, not pressing it). `hold = false`
-- on a zone (an on-screen key with repeat) opts it out.
--
-- Multi-touch: the first finger is the pointer. Over the UI a second finger contributes its
-- movement to the same pan (two-finger scroll) but never becomes a second click. Over the
-- world, fingers belong to the program: `ui:unclaimed_touches()` lists them for a gesture
-- recogniser, and a second finger cancels the first finger's world press (a pinch is not a
-- marquee). A zone registered with `gestures = true` (a map view, an image viewer) gets the
-- same for the fingers that land on it: `ui:zone_touches(id)`.

local router = require("modules.core.router")

local touch = {}

local PAN_TRAVEL = 8     -- pixels a finger moves before a press in a scroll view is a pan
local HOLD_SECONDS = 0.55

local function slop_of(ui)
  if ui.touch_slop ~= nil then return ui.touch_slop end
  return (ui.theme and ui.theme.touch_slop) or 8
end

local function find_zone(ui, id)
  if id == nil then return nil end
  for index = #ui.prev_zones, 1, -1 do
    if ui.prev_zones[index].id == id then return ui.prev_zones[index] end
  end
  return nil
end

local function editable(zone)
  return zone ~= nil and zone.role == "textbox" and not zone.disabled and not zone.readonly
end
touch.editable = editable

local function record(list, kind, event, extra)
  local out = { type = kind, id = event.id, x = event.x, y = event.y }
  if extra then for key, value in pairs(extra) do out[key] = value end end
  list[#list + 1] = out
end

local function unclaimed(ui, kind, event, extra)
  record(ui.touch_unclaimed, kind, event, extra)
end

-- A finger that landed on a `gestures = true` zone belongs to that zone's recogniser.
local function zoned(ui, zone_id, kind, event, extra)
  local list = ui.touch_zoned[zone_id]
  if not list then
    list = {}
    ui.touch_zoned[zone_id] = list
  end
  record(list, kind, event, extra)
end

-- Where one finger's events go: the world's list, a gesture zone's list, or nowhere more.
local function route(ui, current, kind, event, extra)
  if current.owner == "world" then
    unclaimed(ui, kind, event, extra)
  elseif current.owner == "zone" then
    zoned(ui, current.zone, kind, event, extra)
  end
end

function touch.active(ui)
  return ui.touch_primary ~= nil
end

function touch.pan(ui)
  return ui.touch_pan_dx, ui.touch_pan_dy
end

--- The scroll zone the finger is panning, or the one it lifted from this frame (so the last
--- movement before the lift still scrolls it).
function touch.zone(ui)
  return ui.touch_scroll_zone or ui.touch_lifted_zone
end

--- The scroll zone a panning finger left this frame: where a fling starts.
function touch.lifted(ui)
  return ui.touch_lifted_zone
end

function touch.mouse_blocked(ui)
  return ui.touch_primary ~= nil or (ui.time - ui.touch_at) < 0.35
end

function touch.down(ui, event)
  local x, y = event.x, event.y
  local current = { x = x, y = y, start_x = x, start_y = y }
  ui.touches[event.id] = current

  if ui.touch_primary ~= nil then
    -- A second finger. It belongs where the first one does.
    local primary = ui.touches[ui.touch_primary]
    current.owner = primary and primary.owner or "ui"
    current.zone = primary and primary.zone
    route(ui, current, "touch_down", event)
    if current.owner ~= "ui" and not ui.touch_gesture then
      -- Two fingers on the world (or on a gesture zone) are a gesture, not the first
      -- finger's click, drag or box.
      ui.touch_gesture = true
      ui.press_id = nil
      ui.pressed_id = nil
      ui.drag = nil
      router.abandon(ui, "pointer_cancel")
    end
    return
  end

  local zone, layer, px, py = router.hit_near(ui, x, y, slop_of(ui))
  current.owner = (zone or (layer and layer.capture)) and "ui" or "world"
  if zone and zone.gestures then
    current.owner = "zone"
    current.zone = zone.id
  end
  route(ui, current, "touch_down", event)

  ui.touch_primary = event.id
  ui.touch_at = ui.time
  ui.touch_moved = false
  ui.touch_gesture = false
  ui.touch_lift = false
  ui.pointer = { x = px, y = py }
  ui.touch_hold = { id = event.id, x = px, y = py, at = ui.time, fired = false }

  local scroll_zone = router.hit(ui, x, y, function(candidate)
    return candidate.scrollable or candidate.pannable
  end)
  -- A pannable zone pans under a finger even if it drags for a mouse (a canvas's marquee);
  -- a draggable child on it (a node, a port, a slider) keeps its own drag.
  local drags = zone ~= nil and (zone.draggable or zone.gestures) and not zone.touch_pan
    and not zone.pannable
  ui.touch_mode = (scroll_zone and not drags) and "pan" or "press"
  ui.touch_scroll_zone = (ui.touch_mode == "pan") and scroll_zone.id or nil
  ui.touch_pressed_zone = zone and zone.id or nil
  router.pointer_down(ui, { x = px, y = py, button = 1, touch = true })
end

function touch.move(ui, event)
  local current = ui.touches[event.id]
  if not current then return end
  local dx, dy = event.x - current.x, event.y - current.y
  current.x, current.y = event.x, event.y
  route(ui, current, "touch_move", event, { dx = dx, dy = dy })

  if event.id == ui.touch_primary then
    local travelled = math.abs(event.x - current.start_x) + math.abs(event.y - current.start_y)
    if not ui.touch_moved and travelled > PAN_TRAVEL then
      ui.touch_moved = true
      if ui.touch_mode == "pan" then
        -- The finger is panning, not tapping: let go of the press so the release is not a
        -- click and a list does not start carrying a row.
        ui.press_id = nil
        ui.pressed_id = nil
        ui.drag = nil
      end
    end
    router.pointer_move(ui, { x = event.x, y = event.y })
  end
  -- The pan is the fingers' centre moving: each finger contributes its share, so two
  -- fingers moving together pan as far as one, not twice as far.
  local count = 0
  for _ in pairs(ui.touches) do count = count + 1 end
  count = math.max(1, count)
  ui.touch_pan_dx = ui.touch_pan_dx + dx / count
  ui.touch_pan_dy = ui.touch_pan_dy + dy / count
end

local function finish(ui)
  ui.touch_lifted_zone = ui.touch_scroll_zone
  ui.touch_primary = nil
  ui.touch_hold = nil
  ui.touch_scroll_zone = nil
  ui.touch_moved = false
  ui.touch_mode = nil
  ui.touch_pressed_zone = nil
  -- A lifted finger hovers nothing. It still hovers on the frame it lifts (a widget reading
  -- the pointer on its click sees it), and from the next frame the pointer is parked.
  ui.touch_lift = true
end

function touch.up(ui, event)
  local current = ui.touches[event.id]
  ui.touches[event.id] = nil
  if current then route(ui, current, "touch_up", event) end
  if event.id ~= ui.touch_primary then return end

  local hold = ui.touch_hold
  local x, y = router.snap_to(ui, ui.press_id, event.x, event.y, slop_of(ui))
  ui.pointer = { x = x, y = y }
  local tapped = not ui.touch_moved and not ui.touch_gesture
  local cancelled = (ui.touch_mode == "pan" and ui.touch_moved) or ui.touch_gesture
    or (hold and hold.fired and not hold.keep)
  if not cancelled then
    router.pointer_up(ui, { x = x, y = y, button = 1, touch = true })
  else
    ui.press_id = nil
    ui.drag = nil
  end
  router.abandon(ui, "pointer_up", x, y)

  -- A tap on an editable field asks for a keyboard. The press focused it; the tap (not a pan
  -- that happened to start on it) is what means "I want to type here".
  if tapped and ui.focus ~= nil and ui.focus == ui.touch_pressed_zone
    and editable(find_zone(ui, ui.focus)) then
    ui.touch_text = ui.focus
  end
  finish(ui)
end

function touch.cancel(ui, event)
  local current = ui.touches[event.id]
  ui.touches[event.id] = nil
  if current then route(ui, current, "touch_cancel", event) end
  if event.id ~= ui.touch_primary then return end
  ui.press_id = nil
  ui.drag = nil
  router.abandon(ui, "pointer_cancel")
  finish(ui)
  ui.touch_lifted_zone = nil
end

--- A finger held still. Called once per frame from `begin_frame`.
function touch.hold(ui)
  local hold = ui.touch_hold
  if not hold or ui.touch_moved or hold.fired or ui.touch_gesture then return false end
  if ui.time - hold.at < HOLD_SECONDS then return false end
  hold.fired = true

  local zone = router.hit(ui, hold.x, hold.y)
  -- A gesture zone's own recogniser decides what a hold is (`long_press`).
  if zone and (zone.hold == false or zone.gestures) then
    hold.keep = true
    return false
  end
  if zone and not zone.context and not ui.prev_context[zone.id] then
    -- No context action here: a hold is a question ("what is this?"), for a tooltip.
    ui.touch_held_id = zone.id
    hold.zone = zone.id
    hold.keep = zone.draggable == true and not zone.touch_pan
    if not hold.keep then
      ui.press_id = nil
      ui.pressed_id = nil
      ui.drag = nil
    end
    return true
  end

  ui.press_id = nil
  ui.pressed_id = nil
  ui.drag = nil
  if not zone and ui.pointer_owner[1] == "world" then
    -- The world's first-button press becomes its context press: close the one before opening
    -- the other, so a marquee does not complete as a click.
    router.pass_on(ui, { button = 1, x = hold.x, y = hold.y }, "pointer_cancel")
    ui.pointer_owner[1] = nil
  end
  router.pointer_down(ui, { x = hold.x, y = hold.y, button = 2, touch = true })
  return true
end

-- -- opt-in panning and zooming ---------------------------------------------
--
-- A zone registered with `pannable = true` is panned by a finger: `ui:pan(id)` answers the
-- frame's movement (the content follows the finger), with momentum after a flick. With
-- `zoomable = true` too, two fingers also pinch: `ui:zoom(id)` answers the frame's scale and
-- its focal point. A tap on the zone is still a tap: nothing moves until the finger has
-- travelled past the pan threshold, and then the whole travel is delivered at once.

local FLING_DECAY = 3.2
local FLING_START = 150   -- px/s: a slower release is a placed view, not a flick
local FLING_MIN = 40      -- px/s: a coast slower than this stops

local function find_zone_any(ui, id)
  for index = #ui.prev_zones, 1, -1 do
    if ui.prev_zones[index].id == id then return ui.prev_zones[index] end
  end
  return nil
end

--- Called once per frame from `begin_frame`, after the events: the panned zone's movement
--- and pinch for this frame, from the fingers' centre and spread.
function touch.frame(ui)
  ui.touch_frame_dx, ui.touch_frame_dy = 0, 0
  ui.touch_zoom_scale, ui.touch_zoom_x, ui.touch_zoom_y = 1, nil, nil
  local zone_id = ui.touch_scroll_zone
  if zone_id == nil then
    -- Two fingers that lift together end a pinch, and a pinch does not fling.
    ui.touch_lift_count = ui.touch_track and ui.touch_track.count or nil
    ui.touch_track = nil
    return
  end
  local count, cx, cy = 0, 0, 0
  local a, b = nil, nil
  for id, finger in pairs(ui.touches) do
    count = count + 1
    cx, cy = cx + finger.x, cy + finger.y
    if id == ui.touch_primary then a = finger elseif not b then b = finger end
  end
  if count == 0 then return end
  cx, cy = cx / count, cy / count
  local spread = 0
  if a and b then spread = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) end

  local track = ui.touch_track
  if not track or track.zone ~= zone_id then
    -- A new gesture: measure from where the finger landed, so the first frame past the
    -- threshold delivers the whole travel.
    local primary = ui.touches[ui.touch_primary]
    track = { zone = zone_id, count = 1, x = primary and primary.start_x or cx,
      y = primary and primary.start_y or cy, spread = 0 }
    ui.touch_track = track
  end
  if track.count ~= count then
    -- A finger came or went: start again from here, with no jump.
    track.count, track.x, track.y, track.spread = count, cx, cy, spread
    return
  end
  if not ui.touch_moved and count < 2 then return end
  ui.touch_frame_dx, ui.touch_frame_dy = cx - track.x, cy - track.y
  if count >= 2 and track.spread > 0 and spread > 0 then
    local zone = find_zone_any(ui, zone_id)
    if zone and zone.zoomable then
      ui.touch_zoom_scale, ui.touch_zoom_x, ui.touch_zoom_y = spread / track.spread, cx, cy
    end
  end
  track.x, track.y, track.spread = cx, cy, spread
end

--- This frame's pan of zone `id`: dx, dy in pixels, the way the content should move (with
--- the finger). Momentum after the finger lifts, dt-driven; a new touch stops it. Asking
--- twice in a frame answers the same. opts.mouse = a button (1: drag on the zone's own empty
--- space, 3: middle drag) that pans it for a mouse too.
function touch.pan_of(ui, id, opts)
  local state = ui:state("pan:" .. tostring(id))
  if state.frame == ui.frame then return state.dx, state.dy end
  state.frame = ui.frame
  local dx, dy = 0, 0
  local dt = ui.dt or 0
  if ui.touch_scroll_zone == id then
    dx, dy = ui.touch_frame_dx or 0, ui.touch_frame_dy or 0
    state.vx, state.vy = nil, nil
    if dt > 0 then
      state.tvx = (state.tvx or 0) * 0.35 + (dx / dt) * 0.65
      state.tvy = (state.tvy or 0) * 0.35 + (dy / dt) * 0.65
    end
  elseif ui.touch_lifted_zone == id then
    local vx, vy = state.tvx or 0, state.tvy or 0
    state.tvx, state.tvy = 0, 0
    if math.sqrt(vx * vx + vy * vy) >= FLING_START and (ui.touch_lift_count or 1) < 2 then
      state.vx, state.vy = vx, vy
    end
  elseif state.vx then
    dx, dy = state.vx * dt, state.vy * dt
    local decay = math.exp(-FLING_DECAY * dt)
    state.vx, state.vy = state.vx * decay, state.vy * decay
    if math.sqrt(state.vx ^ 2 + state.vy ^ 2) < FLING_MIN then
      state.vx, state.vy = nil, nil
    else
      ui:request_frame(1 / 60)
    end
  end
  local button = opts and opts.mouse
  if button and ui:is_active(id, button) and not ui:is_touch() then
    state.vx, state.vy = nil, nil
    local px, py = ui:pointer_at()
    if state.mouse_x then dx, dy = dx + px - state.mouse_x, dy + py - state.mouse_y end
    state.mouse_x, state.mouse_y = px, py
  else
    state.mouse_x, state.mouse_y = nil, nil
  end
  state.dx, state.dy = dx, dy
  return dx, dy
end

--- Is zone `id` coasting after a flick?
function touch.coasting(ui, id)
  local state = ui.states["pan:" .. tostring(id)]
  return state ~= nil and state.vx ~= nil
end

--- This frame's pinch on a `zoomable` zone: scale (multiply a zoom by it), and the focal
--- point x, y (nil when there is no pinch).
function touch.zoom_of(ui, id)
  if ui.touch_scroll_zone == id and ui.touch_zoom_x then
    return ui.touch_zoom_scale, ui.touch_zoom_x, ui.touch_zoom_y
  end
  return 1, nil, nil
end

--- Is zone `id` being held by a finger past the hold time (and it had no context action)?
function touch.holding(ui, id)
  local hold = ui.touch_hold
  return hold ~= nil and hold.zone ~= nil and hold.zone == id
end

--- The field a finger tapped, while it keeps the focus: it wants a keyboard. Called from
--- `end_frame`; asks the platform for its keyboard through the optional
--- `backend.text_input(on, x, y, w, h)` (which answers true when the platform shows one).
function touch.sync_text_input(ui)
  if ui.touch_text ~= nil and ui.touch_text ~= ui.focus then ui.touch_text = nil end
  local want = ui.touch_text
  if want == ui.text_input_for then return end
  ui.text_input_for = want
  if not ui.ask_system_keyboard or not ui.backend.text_input then
    ui.system_keyboard_shown = false
    return
  end
  if want then
    local zone = nil
    for _, candidate in ipairs(ui.zones) do
      if candidate.id == want then zone = candidate end
    end
    zone = zone or find_zone(ui, want)
    local r = zone and zone.rect or { x = 0, y = 0, w = 0, h = 0 }
    ui.system_keyboard_shown = ui.backend.text_input(true, r.x, r.y, r.w, r.h) == true
  else
    ui.backend.text_input(false)
    ui.system_keyboard_shown = false
  end
end

return touch
