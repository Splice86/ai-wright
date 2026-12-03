-- The router: one host event in, one line of consequence out.
--
-- This file is separated from `init.lua` because it is the part a port must get exactly
-- right. It has no drawing and no widget knowledge: it decides *which* zone a point or a key
-- belongs to, in the order a person expects:
--
--   a capturing layer, then the zones drawn after it, then the base frame;
--   Escape before any widget; Tab as focus traversal; everything else queued for widgets.
--
-- Hit testing is against the *previous* frame's zones. That is the rule that makes an
-- immediate-mode toolkit honest: a click lands on what was on screen when the person clicked,
-- not on the layout that is about to replace it.

local rect = require("modules.core.rect")
local input = require("modules.core.input")

local router = {}

--- The zone under a point, honoring the topmost capturing layer. Returns zone, layer.
--- `filter(zone)` narrows what counts -- the wheel wants the topmost *scrollable* zone, not
--- whatever row happens to be under the pointer.
function router.hit(ui, x, y, filter)
  return router.hit_in(ui.prev_zones, ui.prev_layers, x, y, filter)
end

--- The same test against any frame's zones and layers. `router.wants` uses it on the frame
--- that is on screen *now*, which between frames is `ui.zones`, not `ui.prev_zones`.
function router.hit_in(zones, layers, x, y, filter)
  local function first_in(layer)
    for index = #layer.zones, 1, -1 do
      local zone = layer.zones[index]
      if rect.contains(zone.rect, x, y) and (not filter or filter(zone)) then
        return zone
      end
    end
    return nil
  end

  local capture_layer = nil
  for index = #layers, 1, -1 do
    if layers[index].capture then
      capture_layer = layers[index]
      break
    end
  end
  if capture_layer then
    local zone = first_in(capture_layer)
    if zone then return zone, capture_layer end
    -- Layers drawn above the capturing one (a tooltip over a dialog) may still be hit.
    for index = #layers, capture_layer.layer_index + 1, -1 do
      local layer = layers[index]
      local above = first_in(layer)
      if above then return above, layer end
    end
    return nil, capture_layer
  end
  for index = #zones, 1, -1 do
    local zone = zones[index]
    if rect.contains(zone.rect, x, y) and (not filter or filter(zone)) then
      return zone, nil
    end
  end
  return nil, nil
end

--- Would the UI take a pointer event at this point? True over any zone, and anywhere while a
--- capturing layer is open (it owns the whole pointer, including a click that dismisses it).
--- A panel background registers no zone, so it does not block; a backdrop that should is
--- given one (`ui:zone{ id = "hud", rect = r }`). Returns wants, zone_id.
---
--- Between frames the frame on screen is `ui.zones`; inside a frame it is `ui.prev_zones`.
function router.wants(ui, x, y)
  local zones, layers = ui.prev_zones, ui.prev_layers
  if not ui.in_frame then zones, layers = ui.zones, ui.layers end
  local zone, layer = router.hit_in(zones, layers, x, y)
  if zone then return true, zone.id end
  return layer ~= nil and layer.capture == true, nil
end

-- A pointer event the UI did not take, kept for the program (`ui:unclaimed_pointer()`).
local function pass_on(ui, event, kind)
  ui.unclaimed[#ui.unclaimed + 1] = { type = kind or event.type, x = event.x, y = event.y,
    button = event.button, dx = event.dx, dy = event.dy, mods = event.mods,
    clicks = event.clicks, touch = event.touch }
end
router.pass_on = pass_on

-- Distance from a point to a rect (0 inside).
local function distance_to(r, x, y)
  local dx = math.max(r.x - x, 0, x - (r.x + r.w))
  local dy = math.max(r.y - y, 0, y - (r.y + r.h))
  return math.sqrt(dx * dx + dy * dy)
end

-- A zone a finger may land *near*: one a person acts on, not a container around others.
local function slop_target(zone)
  return zone.role ~= nil and not zone.scrollable and not zone.disabled
    and zone.role ~= "window" and zone.role ~= "scrollarea" and zone.role ~= "canvas"
end

--- The zone a finger at (x, y) means. A fingertip is wider than a mouse pointer: when the
--- point is on no zone, or only on a container (a scroll area, a window frame, a zone with no
--- role), the nearest control within `slop` pixels that is drawn above it wins. Layout does
--- not change; only the touch hit area grows. Returns zone, layer, x, y -- the point moved
--- inside the chosen zone, so everything downstream (a slider's value, a caret) sees a point
--- on the control.
function router.hit_near(ui, x, y, slop)
  local zone, layer = router.hit(ui, x, y)
  if not slop or slop <= 0 then return zone, layer, x, y end
  if zone and slop_target(zone) then return zone, layer, x, y end

  local pool, base = ui.prev_zones, 0
  if layer and layer.capture then pool = layer.zones end
  if zone then
    for index = #pool, 1, -1 do
      if pool[index] == zone then base = index break end
    end
  end
  local best, best_d = nil, slop
  for index = #pool, base + 1, -1 do
    local candidate = pool[index]
    if slop_target(candidate) then
      local d = distance_to(candidate.rect, x, y)
      if d > 0 and d <= best_d then best, best_d = candidate, d end
    end
  end
  if not best then return zone, layer, x, y end
  local r = best.rect
  local px = math.max(r.x, math.min(r.x + r.w - 1, x))
  local py = math.max(r.y, math.min(r.y + r.h - 1, y))
  return best, layer, px, py
end

--- The point (x, y) pulled inside zone `id`'s rect when it is within `slop` of it: a finger
--- that lifts just off the control it pressed still releases on it.
function router.snap_to(ui, id, x, y, slop)
  if id == nil or not slop or slop <= 0 then return x, y end
  for index = #ui.prev_zones, 1, -1 do
    local zone = ui.prev_zones[index]
    if zone.id == id then
      local r = zone.rect
      if distance_to(r, x, y) <= slop then
        return math.max(r.x, math.min(r.x + r.w - 1, x)), math.max(r.y, math.min(r.y + r.h - 1, y))
      end
      return x, y
    end
  end
  return x, y
end

--- Hover is more forgiving than a click: a capturing layer only blocks hover *inside its own
--- rectangle*. That is what lets the pointer leave a submenu and land on another menu item,
--- or on the toolbar that opened it, without the popup eating the hover.
function router.hover(ui, x, y)
  for index = #ui.prev_layers, 1, -1 do
    local layer = ui.prev_layers[index]
    for zone_index = #layer.zones, 1, -1 do
      local zone = layer.zones[zone_index]
      if rect.contains(zone.rect, x, y) then return zone end
    end
    if layer.capture and rect.contains(layer.rect, x, y) then return nil end
  end
  for index = #ui.prev_zones, 1, -1 do
    local zone = ui.prev_zones[index]
    if rect.contains(zone.rect, x, y) then return zone end
  end
  return nil
end

function router.pointer_down(ui, event)
  local now = ui.time
  local last = ui.last_click
  local count = 1
  if last and now - last.at < 0.45
    and math.abs(last.x - event.x) < 6 and math.abs(last.y - event.y) < 6 then
    count = (last.count or 1) + 1
  end
  ui.last_click = { at = now, x = event.x, y = event.y, count = count }
  local button = event.button or 1

  -- One owner per press, decided here and kept until the matching release: a press the UI
  -- took never releases into the world, and a world press released over a panel still ends
  -- in the world (a marquee dragged onto the HUD completes).
  local zone, layer = router.hit(ui, event.x, event.y)
  if zone or (layer and layer.capture) then
    ui.pointer_owner[button] = "ui"
  else
    ui.pointer_owner[button] = "world"
    pass_on(ui, { x = event.x, y = event.y, button = button, mods = event.mods,
      clicks = count, touch = event.touch }, "pointer_down")
  end

  if button ~= 1 then
    if button == 2 then
      ui.right_click_id = zone and zone.id or nil
      ui.right_click_point = { x = event.x, y = event.y }
    end
    -- Right and middle presses track their own zone and drag, apart from the left button's.
    if zone then
      ui.button_press[button] = { id = zone.id, start_x = event.x, start_y = event.y,
        x = event.x, y = event.y, dx = 0, dy = 0 }
    end
    return
  end

  if not zone then
    -- A click *outside* a dismissable overlay dismisses it and is swallowed. Outside means
    -- outside the layer's own rect, not merely off a zone inside it: a click on a dialog's
    -- empty padding is still a click on the dialog, and must not close it.
    if layer and layer.dismiss
      and (layer.rect == nil or not rect.contains(layer.rect, event.x, event.y)) then
      layer.dismiss("outside", event.x, event.y)
      return
    end
    ui.focus = nil
    return
  end

  ui.press_id = zone.id
  ui.pressed_id = zone.id
  ui.click_point = { x = event.x, y = event.y }
  -- A row inside a list focuses the list, not the row: `focus_target` keeps one tab stop
  -- per control without making every row a stop. A `keep_focus` zone (an on-screen
  -- keyboard's key) is pressed without taking focus from the field it types into.
  if not zone.keep_focus then
    ui.focus = zone.focus_target or (zone.focusable and zone.id or nil)
    -- Focus a finger gave is not keyboard focus: a tooltip does not show for it.
    ui.focus_by_touch = event.touch == true
  end
  if zone.draggable then
    ui.drag = { id = zone.id, start_x = event.x, start_y = event.y,
      x = event.x, y = event.y, dx = 0, dy = 0 }
  end
end

function router.pointer_up(ui, event)
  ui.release_point = { x = event.x, y = event.y }
  local button = event.button or 1
  local owner = ui.pointer_owner[button]
  ui.pointer_owner[button] = nil
  if owner == nil then
    -- No press was seen (it landed before the window had focus): judge the release alone.
    local zone, layer = router.hit(ui, event.x, event.y)
    owner = (zone or (layer and layer.capture)) and "ui" or "world"
  end
  if owner == "world" then pass_on(ui, event, "pointer_up") end

  if button ~= 1 then
    local press = ui.button_press[button]
    ui.button_press[button] = nil
    if press then
      local zone = router.hit(ui, event.x, event.y)
      if zone and zone.id == press.id then
        ui.button_release[button] = press.id
        ui.button_click[button] = press.id
      end
    end
    return
  end

  -- A payload is offered to whatever is under the pointer, and accepted by its own rule.
  if ui.dnd then
    local target = router.hover(ui, event.x, event.y)
    if target and target.accepts and target.accepts(ui.dnd.payload) then
      ui.drop = { zone = target.id, payload = ui.dnd.payload, x = event.x, y = event.y }
    end
    ui.dnd = nil
    ui.drop_hover = nil
  end

  local zone = router.hit(ui, event.x, event.y)
  if zone and zone.id == ui.press_id then
    ui.release_id = zone.id
    ui.click_id = zone.id
    ui.click_count = ui.last_click and ui.last_click.count or 1
  end
  ui.press_id = nil
  ui.drag = nil
end

--- Drop every held press without a click: focus loss, or a touch that turned into a pan or a
--- long press. Each press the world owned is closed for it with `kind` ("pointer_cancel" or
--- "pointer_up" at x, y), so a world gesture never waits for a release that will not come.
function router.abandon(ui, kind, x, y)
  for button = 1, 8 do
    if ui.pointer_owner[button] == "world" then
      pass_on(ui, { button = button, x = x, y = y }, kind)
    end
  end
  ui.pointer_owner = {}
  ui.button_press = {}
end

function router.key_event(ui, event)
  local key = event.key
  local mods = event.mods or {}

  -- Escape belongs to the top overlay before it belongs to a widget.
  if key == "esc" then
    local top = nil
    for index = #ui.prev_layers, 1, -1 do
      -- An ambient layer (the on-screen keyboard) is above everything but owns no Escape, and
      -- nor does one that takes no keyboard (a toast): a toast over a dialog must not keep
      -- Escape from closing the dialog.
      local layer = ui.prev_layers[index]
      if not layer.ambient and layer.keyboard ~= false then top = layer break end
    end
    if top and top.dismiss then
      top.dismiss("escape")
      return
    end
  end

  -- Escape abandons a drag before it becomes a drop. Overlays still get first refusal above.
  if key == "esc" and ui.dnd then
    ui:cancel_drag()
    return
  end

  if key == "tab" and not (mods.ctrl or mods.alt or mods.cmd) then
    ui:focus_next(mods.shift and -1 or 1)
    return
  end

  ui.pending_keys[#ui.pending_keys + 1] = event
end

--- The pointer moved: carry the drags it holds and recompute hover. A finger's move uses
--- the same function, so a slider or a title bar drags the same under either.
function router.pointer_move(ui, event)
  ui.pointer = { x = event.x, y = event.y }
  if event.mods then ui.modifier_state = event.mods end
  if ui.drag then
    ui.drag.x, ui.drag.y = event.x, event.y
    ui.drag.dx = event.x - ui.drag.start_x
    ui.drag.dy = event.y - ui.drag.start_y
  end
  for _, press in pairs(ui.button_press) do
    press.x, press.y = event.x, event.y
    press.dx, press.dy = event.x - press.start_x, event.y - press.start_y
  end
  local zone = router.hover(ui, event.x, event.y)
  ui.hover_id = zone and zone.id or nil
end

--- A file or directory dropped on the window from outside: `{ type = "file_drop", path, directory, x, y }`.
--- It goes to the topmost zone under the point that says `accepts_files = true` (as the wheel goes to
--- the topmost scrollable one), honouring a capturing layer: a modal refuses a drop on what is beneath
--- it. Every drop of a frame on the same zone lands in one list (`ui:files_dropped(id)`); a drop no zone
--- took, outside a capturing layer, is kept for the world (`ui:unclaimed_files()`).
function router.file_drop(ui, event)
  local x, y = event.x or ui.pointer.x, event.y or ui.pointer.y
  local file = { path = tostring(event.path), directory = event.directory == true }
  local zone, layer = router.hit(ui, x, y, function(z) return z.accepts_files == true end)
  if zone then
    local files = ui.files_drop[zone.id]
    if not files then
      files = {}
      ui.files_drop[zone.id] = files
    end
    files[#files + 1] = file
  elseif not (layer and layer.capture) then
    ui.files_unclaimed[#ui.files_unclaimed + 1] = { path = file.path, directory = file.directory, x = x, y = y }
  end
end

--- Turn one normalized event into frame state. Called once per event, in arrival order.
function router.dispatch(ui, event)
  local kind = event.type
  if kind == "pointer_move" then
    router.pointer_move(ui, event)
  elseif kind == "pointer_leave" then
    -- The cursor left the window, or the window lost focus. **Hover is a claim about where the
    -- pointer is, and the window no longer knows.** Hover is recomputed every frame from
    -- `ui.pointer` (a stationary mouse still hovers the button under it), so a remembered
    -- point would keep hovering a zone the cursor is not on -- and a menu would act on that
    -- stale row the moment the window came back. Parking the pointer outside every screen
    -- (`-1, -1`) is what `begin_frame` already treats as "no pointer": nothing is hovered
    -- until a real move arrives.
    --
    -- An open menu is left open. Leaving the window is not a choice to dismiss it, and a
    -- submenu that closed because the cursor crossed the window edge would look like a menu
    -- that breaks at random. Its `state.path` is cleared by the menu itself the first frame
    -- with no hover, which is the same path a move off the row takes.
    ui.pointer = { x = -1, y = -1 }
    ui.hover_id = nil
    if event.mods then ui.modifier_state = event.mods end
  elseif kind == "pointer_down" then
    ui.pointer = { x = event.x, y = event.y }
    if event.mods then ui.modifier_state = event.mods end
    router.pointer_down(ui, event)
  elseif kind == "pointer_up" then
    ui.pointer = { x = event.x, y = event.y }
    if event.mods then ui.modifier_state = event.mods end
    router.pointer_up(ui, event)
  elseif kind == "wheel" then
    ui.pointer = { x = event.x or ui.pointer.x, y = event.y or ui.pointer.y }
    local zone = router.hit(ui, ui.pointer.x, ui.pointer.y, function(z)
      return z.scrollable or z.pannable or z.zoomable
    end)
    if zone then
      ui.wheel_id = zone.id
      ui.wheel_dx = ui.wheel_dx + (event.dx or 0)
      ui.wheel_dy = ui.wheel_dy + (event.dy or 0)
    end
    -- A wheel over any part of the UI belongs to it, scrollable or not: a HUD panel must not
    -- zoom the map under it.
    local over, layer = router.hit(ui, ui.pointer.x, ui.pointer.y)
    if not over and not (layer and layer.capture) then
      pass_on(ui, { type = "wheel", x = ui.pointer.x, y = ui.pointer.y,
        dx = event.dx or 0, dy = event.dy or 0, mods = event.mods })
    end
  elseif kind == "file_drop" then
    router.file_drop(ui, event)
  elseif kind == "key" then
    if event.mods then ui.modifier_state = event.mods end
    router.key_event(ui, event)
  elseif kind == "text" then
    ui.pending_text[#ui.pending_text + 1] = event.text
    ui.ime = { text = "", start = 0, length = 0 }
  elseif kind == "ime_preedit" then
    ui.ime = { text = event.text or "", start = event.start or 0, length = event.length or 0 }
  elseif kind == "ime_commit" then
    ui.pending_text[#ui.pending_text + 1] = event.text or ""
    ui.ime = { text = "", start = 0, length = 0 }
  elseif kind == "focus_lost" then
    -- Fingers on a window that lost focus will not be heard lifting: cancel them, so a
    -- gesture recogniser fed from the touch lists sees "touch_cancel".
    local held = {}
    for id, finger in pairs(ui.touches or {}) do held[#held + 1] = { id = id, x = finger.x, y = finger.y } end
    for _, finger in ipairs(held) do ui:touch_cancel(finger) end
    ui.modifier_state = {}
    ui.drag = nil
    ui.press_id = nil
    -- A world press will never see its release now: say so, so a marquee is abandoned.
    router.abandon(ui, "pointer_cancel")
    ui.ime = { text = "", start = 0, length = 0 }
  elseif kind == "resize" then
    if event.width then ui.width = event.width end
    if event.height then ui.height = event.height end
  elseif kind == "touch_down" then
    if event.mods then ui.modifier_state = event.mods end
    ui:touch_down(event)
  elseif kind == "touch_move" then
    ui:touch_move(event)
  elseif kind == "touch_up" then
    ui:touch_up(event)
  elseif kind == "touch_cancel" then
    ui:touch_cancel(event)
  end
end

--- Keys no widget claimed become accelerators. This is why a focused field can own "q"
--- without breaking a global shortcut: the field consumed the key before this ran.
function router.run_shortcuts(ui)
  local index = 1
  while index <= #ui.pending_keys do
    local event = ui.pending_keys[index]
    local fired = false
    for _, binding in ipairs(ui.shortcut_order) do
      local entry = ui.shortcuts[binding]
      if entry and input.matches(binding, event.key, event.mods, ui.mod_key) then
        entry.action(event)
        fired = true
        break
      end
    end
    if fired then
      table.remove(ui.pending_keys, index)
    else
      index = index + 1
    end
  end
end

return router
