-- Focus: one id for the window, one order per frame, one stack per layer.
--
-- Tab order is the order zones were drawn, restricted to the top layer that actually owns
-- the keyboard. That is not an accident: a menu's items should be reachable and the pane
-- behind it should not, and rebuilding the order from the frame means there is no second
-- list to keep in sync with the widgets.

local focus = {}

function focus.on(ui, id)
  ui.focus_by_touch = false
  if id == nil then
    ui.focus = nil
    return
  end
  if ui.focus ~= id then
    ui.focus = id
    local slot = ui.states[id]
    if slot then slot.caret_goal = nil end
  end
end

function focus.is(ui, id)
  return ui.focus == id
end

--- The layer that owns the keyboard: the topmost capturing layer of the last frame, if it
--- takes the keyboard at all. nil means the keyboard is the base frame's.
function focus.owner(ui)
  for index = #ui.prev_layers, 1, -1 do
    local layer = ui.prev_layers[index]
    if layer.capture then
      if layer.keyboard then return layer end
      return nil
    end
  end
  return nil
end

--- Does the code drawing *right now* sit where the keyboard is? True on the base frame when
--- no layer owns the keyboard, and inside the owning layer (or anything nested in it) when
--- one does. A focused field behind an open menu is still focused -- its ring, its caret,
--- its place to come back to -- but the keys belong to the menu.
function focus.reaches(ui)
  local owner = focus.owner(ui)
  if not owner then return true end
  for depth = ui.depth, 1, -1 do
    local layer = ui.layer_stack[depth]
    if layer and layer.id == owner.id then return true end
  end
  return false
end

--- Focusable ids in draw order, restricted to the layer that owns the keyboard. Membership is
--- the layer's own zones, not its depth: a popup deferred to the end of the frame is at depth 1
--- like the panel it opened from, and Tab must not walk out of it into that panel.
function focus.order(ui)
  local order = {}
  local seen = {}
  local capture = focus.owner(ui)
  local inside = nil
  if capture then
    inside = {}
    for _, zone in ipairs(capture.zones or {}) do inside[zone] = true end
  end
  for _, zone in ipairs(ui.prev_zones) do
    if zone.focusable and not seen[zone.id] then
      if not capture or inside[zone] then
        seen[zone.id] = true
        order[#order + 1] = zone.id
      end
    end
  end
  return order
end

function focus.next(ui, direction)
  local order = focus.order(ui)
  if #order == 0 then return nil end
  direction = direction or 1
  local at = nil
  for index, id in ipairs(order) do
    if id == ui.focus then at = index break end
  end
  local next_at
  if not at then
    next_at = direction > 0 and 1 or #order
  else
    next_at = ((at - 1 + direction) % #order) + 1
  end
  ui.focus = order[next_at]
  ui.focus_by_touch = false
  return ui.focus
end

return focus
