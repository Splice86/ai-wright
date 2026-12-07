-- Per-widget state: the slot, its lifetime, and the small animations every widget shares.
--
-- The program owns values; this owns interaction. A slot is created on first use, touched every
-- frame its widget is drawn, and retired after ten seconds of not being drawn -- long enough
-- for a dialog to close and reopen without losing a caret, short enough that a screen the
-- person left does not keep its scroll positions forever. Animations retire the same way.
--
-- Animation is a function of `dt`, never the clock: the same frame sequence produces the same
-- numbers, which is what makes a recorded input sequence replayable.

local state = {}

local PERSIST_FRAMES = 600

function state.get(ui, id)
  assert(id ~= nil, "ai-wright: every widget needs an id")
  local slot = ui.states[id]
  if not slot then
    slot = { id = id }
    ui.states[id] = slot
  end
  slot.seen = ui.frame
  local watch = ui.cache_watch      -- a cached region is drawing: its cached frames keep this alive
  if watch then watch.states[id] = true end
  return slot
end

function state.forget(ui, id)
  ui.states[id] = nil
  if ui.focus == id then ui.focus = nil end
end

--- Smooth a value toward a target. Returns the value for *this* frame.
function state.animate(ui, key, target, speed)
  local current = ui.anims[key] or target
  local factor = 1 - math.exp(-(speed or 16) * ui.dt)
  current = current + (target - current) * factor
  if math.abs(target - current) < 0.001 then
    current = target
  else
    -- A value still moving is an animation, and an animation is a reason to wake.
    ui:request_frame(1 / 60)
  end
  ui.anims[key] = current
  ui.anim_seen[key] = ui.frame
  return current
end

function state.is_edited(ui, id, window)
  local at = ui.edited[id]
  return at ~= nil and (ui.time - at) < (window or 0.4)
end

function state.mark_edited(ui, id)
  ui.edited[id] = ui.time
end

--- A caret that blinks, but stays solid while a person is typing.
function state.caret_visible(ui, id)
  if id and state.is_edited(ui, id) then return true end
  return (ui.time % 1.06) < 0.53
end

--- Retire slots and animations nobody has drawn in a while. Called once per frame by the core.
function state.sweep(ui)
  -- An animation not asked for in as long is at rest wherever it is drawn next.
  for key, seen in pairs(ui.anim_seen) do
    if ui.frame - seen > PERSIST_FRAMES then
      ui.anims[key] = nil
      ui.anim_seen[key] = nil
    end
  end
  for id, slot in pairs(ui.states) do
    if slot.seen ~= ui.frame and ui.frame - (slot.seen or 0) > PERSIST_FRAMES
      and id ~= ui.focus and not (ui.drag and ui.drag.id == id) then
      ui.states[id] = nil
      ui.edited[id] = nil
    end
  end
end

return state
