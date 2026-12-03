-- Accessibility actions, inbound.
--
-- The semantics tree is what a screen reader *reads*; this is how it *acts*. A host names a
-- control and an action, and the toolkit turns that into the same events a person produces.
-- Nothing here knows what a button or a slider is: `press` is a tap at the zone's centre,
-- which works for every role, and `set_value` goes to the widget's optional `on_set`.
--
-- Events are queued, not applied mid-frame. The next frame reacts, which is exactly the
-- contract a person has.

local actions = {}

local function queue(ui, event)
  event.source = event.source or "agent"
  ui:queue_event(event)
end

--- Perform `action` on the zone `id`. Returns true when the action was accepted.
---   focus, press, set_value, increment, decrement
function actions.perform(ui, id, action, value)
  local zone = ui:find_zone(id)
  if not zone then return false end

  if action == "focus" then
    if not zone.focusable then return false end
    ui:focus_on(id)
    return true
  end

  if action == "press" then
    if zone.focusable then ui:focus_on(id) end
    local x = zone.rect.x + zone.rect.w / 2
    local y = zone.rect.y + zone.rect.h / 2
    queue(ui, { type = "pointer_move", x = x, y = y })
    queue(ui, { type = "pointer_down", x = x, y = y, button = 1 })
    queue(ui, { type = "pointer_up", x = x, y = y, button = 1 })
    return true
  end

  if action == "set_value" then
    if zone.on_set then
      zone.on_set(value)
      -- The widget takes the value on its next draw: a cached region it sits in must draw it
      -- (not its picture), and an idle window must wake to do so.
      if zone.cache ~= nil then ui:invalidate_cache(zone.cache) end
      ui:invalidate()
      return true
    end
    if zone.role == "textbox" then
      ui:focus_on(id)
      queue(ui, { type = "text", text = tostring(value) })
      return true
    end
    return false
  end

  if action == "increment" or action == "decrement" then
    ui:focus_on(id)
    queue(ui, {
      type = "key", key = action == "increment" and "up" or "down", mods = {},
    })
    return true
  end

  return false
end

return actions
