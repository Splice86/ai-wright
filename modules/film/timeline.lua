-- film.timeline: when each scene is on screen. Pure.
--
--   local timeline = Timeline.build({ { duration = 2 }, { duration = 3, transition = "scan" } })
--   local at = Timeline.at(timeline, t)      -- at.current, at.time; during a change also at.before, at.progress
--
-- A scene is any table with a `duration` in seconds; keep in it whatever your drawing needs. A scene with a
-- `transition` other than "cut" starts before the one before it ends, and both are drawn during the overlap.
local Timeline = {}

Timeline.TRANSITION = 0.4

--- opts.transition: the default for scenes that name none (default "cut"); opts.transition_time.
function Timeline.build(scenes, opts)
  opts = opts or {}
  local entries, finish = {}, 0
  for index, scene in ipairs(scenes) do
    assert(type(scene.duration) == "number" and scene.duration > 0, "scene " .. index .. " needs a duration")
    local kind = scene.transition or (index > 1 and opts.transition) or "cut"
    local over = 0
    if index > 1 and kind ~= "cut" then
      over = math.min(scene.transition_time or opts.transition_time or Timeline.TRANSITION,
        scene.duration / 2, entries[index - 1].duration / 2)
    end
    local start = finish - over
    entries[index] = { scene = scene, index = index, start = start, duration = scene.duration, transition = kind, overlap = over }
    finish = start + scene.duration
  end
  return { entries = entries, duration = finish }
end

function Timeline.at(timeline, t)
  local entries = timeline.entries
  local current = entries[1]
  for _, entry in ipairs(entries) do
    if t >= entry.start then current = entry end
  end
  local out = { current = current, time = math.min(t - current.start, current.duration) }
  if current.overlap > 0 and out.time < current.overlap then
    local before = entries[current.index - 1]
    out.before, out.before_time = before, math.min(t - before.start, before.duration)
    out.progress = out.time / current.overlap
  end
  return out
end

function Timeline.frames(timeline, fps)
  return math.floor(timeline.duration * fps + 0.5)
end

return Timeline
