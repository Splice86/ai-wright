-- A feed: a log of messages, newest at the bottom, that follows the newest one.
--
-- A comms log, a chat, a combat log, a build output. The program owns the entries and appends to
-- them; the feed owns only where it is scrolled to:
--
--   program.log[#program.log + 1] = { id = serial, text = "Bravo: landing zone hot", color = t.color.bad, time = now }
--   local clicked = feed.widget(ui, { id = "comms", rect = r, entries = program.log, now = now,
--     timestamps = true, fade_after = 12, fade_over = 20, fade_floor = 0.6, clickable = true })
--   if clicked then jump_to(clicked) end
--
-- The rules a person notices:
--   * it sticks to the bottom: a new entry scrolls into view, unless the person scrolled up to
--     read something, and then it stays where they put it until they scroll back to the bottom;
--   * content shorter than the view does not scroll at all -- the entries sit at the bottom of
--     the view, the wheel moves nothing, and there is no bar;
--   * the text width does not depend on whether there is a bar, so a feed that grows past its
--     view does not re-wrap every line the moment it does;
--   * age is measured on the clock the program passes in (`now`, in the units of `entry.time`),
--     never the wall clock, so a paused program's log does not fade and a replay fades the same.
--
-- An entry is { id, text, color, time, stamp }; all but `text` are optional. `stamp` is the
-- text of its timestamp when the program already formatted one.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local scroll = require("modules.core.scroll")

local feed = {}

local BAR = 9   -- what scroll.area takes for its bar; reserved always, so nothing re-wraps

--- "m:ss" for a time in seconds; the default timestamp.
function feed.clock_stamp(seconds)
  seconds = math.max(0, math.floor(seconds or 0))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

--- How opaque an entry of this age is: 1 until `fade_after`, then down to `fade_floor` over
--- `fade_over` seconds. 0 means it has expired and is not shown.
function feed.alpha(age, o)
  if not o.fade_after or not age or age <= o.fade_after then return 1 end
  local over = o.fade_over or 1
  local floor = o.fade_floor or 0
  if over <= 0 then return floor end
  local through = math.min(1, (age - o.fade_after) / over)
  return 1 - (1 - floor) * through
end

local function faded(color, alpha)
  if alpha >= 1 then return color end
  return { color[1], color[2], color[3], (color[4] or 1) * alpha }
end

--- Draw the feed. `o`:
---   id, rect, entries (oldest first), now, font, color, label
---   timestamps   true: a stamp column (entry.stamp, else format_time(entry.time))
---   format_time  function(time) -> string (default feed.clock_stamp)
---   fade_after, fade_over (default 1), fade_floor (default 0): fade with age; an entry that
---                fades to 0 is gone from the feed
---   clickable    true: an entry with an id is a row that can be clicked (zone `<id>:<entry.id>`)
---   focusable    true: the feed takes focus, and arrows/page keys scroll it
--- Returns the id of the entry clicked this frame (or nil), and whether the feed is following
--- the newest entry.
function feed.widget(ui, o)
  local t = ui.theme
  local id = assert(o.id, "feed.widget: an id is required")
  local r = o.rect
  local entries = o.entries or {}
  local font = o.font or t.font.small
  local lh = text.line_height(font)
  local pad = t.space.sm
  local state = ui:state(id)
  local scroller = scroll.of(ui, id)
  local format_time = o.format_time or feed.clock_stamp

  -- Measure everything that is still visible. `text.wrap` is cached per string and width, so
  -- a long log costs a lookup per entry, not a wrap.
  local shown, stamp_w = {}, 0
  for _, entry in ipairs(entries) do
    local age = (o.now and entry.time) and (o.now - entry.time) or nil
    local alpha = feed.alpha(age, o)
    if alpha > 0 then
      local stamp = nil
      if o.timestamps then
        stamp = entry.stamp or (entry.time and format_time(entry.time)) or ""
        stamp_w = math.max(stamp_w, text.width(font, stamp))
      end
      shown[#shown + 1] = { entry = entry, alpha = alpha, stamp = stamp, age = age }
    end
  end
  local stamp_gap = stamp_w > 0 and t.space.sm or 0
  local text_x = pad + math.ceil(stamp_w) + stamp_gap
  local text_w = math.max(1, r.w - BAR - text_x - pad)
  local total = 0
  for _, item in ipairs(shown) do
    item.lines = text.wrap(item.entry.text or "", font, text_w)
    item.y = total
    item.h = #item.lines * lh
    total = total + item.h
  end

  -- Follow the newest entry while the person is at the bottom. The first frame starts there
  -- rather than scrolling down from the top of a log that was already long.
  if state.follow == nil then state.follow = true end
  local bottom = math.max(0, total - r.h)
  if state.follow then
    scroller.target = bottom
    if not state.placed then scroller.offset = bottom end
  end
  state.placed = true

  local content, after = scroll.area(ui, {
    id = id, rect = r, content_height = total, step = lh * 3, row = lh,
    focusable = o.focusable == true, role = "log", label = o.label or "feed",
  })
  -- Whatever the wheel, the keys or the thumb did, being at the bottom is following.
  state.follow = after.target >= after.max - 0.5

  -- Shorter than the view: sit at the bottom of it, like a log that has only just begun.
  local top = content.y + math.max(0, r.h - total)
  local clicked = nil
  local next_change = nil
  for _, item in ipairs(shown) do
    local entry = item.entry
    local y = top + item.y
    if y + item.h > r.y and y < r.y + r.h then
      local row = rect.new(r.x, y, r.w - BAR, item.h)
      local zone_id = entry.id ~= nil and (tostring(id) .. ":" .. tostring(entry.id)) or nil
      local clickable = o.clickable and zone_id ~= nil
      if clickable and ui:is_hovered(zone_id) then
        ui.backend.set_color(faded(t.color.hover, item.alpha))
        ui.backend.rect("fill", row.x, row.y, row.w, row.h, t.radius_sm)
      end
      if item.stamp then
        text.draw(ui.backend, item.stamp, r.x + pad, y, { font = font, color = faded(t.color.faint, item.alpha) })
      end
      local color = faded(entry.color or o.color or t.color.ink, item.alpha)
      for line_index, line in ipairs(item.lines) do
        text.draw(ui.backend, line, r.x + text_x, y + (line_index - 1) * lh, { font = font, color = color })
      end
      local visible = zone_id and rect.intersect(row, r)
      if visible then
        ui:zone({ id = zone_id, rect = visible, role = clickable and "row" or "text",
          label = entry.text or "", value = item.stamp, cursor = clickable and "hand" or nil })
        if clickable and ui:clicked(zone_id) then clicked = entry.id end
      end
    end
    -- An entry that is fading, or will start to, is a reason to draw again then.
    if item.age and o.fade_after then
      local wait = o.fade_after - item.age
      if wait <= 0 and item.alpha > (o.fade_floor or 0) then wait = 1 / 30 end
      if wait > 0 and (next_change == nil or wait < next_change) then next_change = wait end
    end
  end
  scroll.end_area(ui)
  if next_change then ui:request_frame(next_change) end
  return clicked, state.follow
end

return feed
