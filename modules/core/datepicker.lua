-- A date field with a calendar in a popup.
--
--   local value, changed = datepicker.widget(ui, {
--     id = "due", rect = r, value = "2026-10-19", label = "Due date",
--     min = "2026-01-01", max = "2027-12-31",
--   })
--
-- A date crosses this API as an ISO string and nothing else. A table would leak one
-- calendar's representation into every program, and a timestamp would drag the host's time zone
-- into a widget that is about dates, not instants. ISO strings also sort: `compare` is a
-- string comparison, which is why it is three lines long.
--
-- The calendar itself is pure Gregorian arithmetic on integers. `os.time` is avoided on
-- purpose: it is local-time based, it cannot represent every year on every host, and it
-- would make the spec depend on the machine's clock.
--
-- The popup is a capturing layer drawn through `ui:defer` -- the same recipe `select` uses.
-- It paints over whatever is drawn after the form, it owns the pointer and the calendar keys
-- while it is open, and escape or a click outside closes it *without* touching the value.
--
-- Zone ids are stable, because tests and hosts address them:
--   <id>                     the control itself
--   <id>:prev, <id>:next     the month stepper in the popup header
--   <id>:day:<YYYY-MM-DD>    one day cell (disabled cells still register, so a click on a
--                            greyed day is swallowed instead of dismissing the popup)
-- The layer that holds the popup is `datepicker:<id>`.

local rect = require("modules.core.rect")
local text = require("modules.core.text")
local keyboard = require("modules.core.keyboard")

local datepicker = {}

local floor = math.floor

-- -- pure calendar arithmetic --------------------------------------------

local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

-- Sakamoto's month shift, indexed by month, so `weekday` stays one expression.
local MONTH_SHIFT = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }

local MONTH_NAMES = {
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
}

--: Monday first: a calendar is read to find the working week, not a Sunday service.
local WEEKDAY_INITIALS = { "M", "T", "W", "T", "F", "S", "S" }

--: Six rows always. A calendar that changes height while you page through it makes the
--: next-month button move under the pointer that is about to click it.
local ROWS = 6

function datepicker.leap(year)
  return (year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0
end

--- 28..31. Month 13 is not a month, so the table lookup falls back to the shortest month
--- rather than returning nil and turning a bad value into a crash inside a frame.
function datepicker.days_in_month(year, month)
  if month == 2 and datepicker.leap(year) then return 29 end
  return MONTH_DAYS[month] or 30
end

--- Year, month, day from an ISO string -- or nil when the string is not a real date.
function datepicker.parse(iso)
  if type(iso) ~= "string" then return nil end
  local y, m, d = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m < 1 or m > 12 then return nil end
  if d < 1 or d > datepicker.days_in_month(y, m) then return nil end
  return y, m, d
end

--- The ISO string for a date. Two digits everywhere, so string order is date order.
function datepicker.format(year, month, day)
  return string.format("%04d-%02d-%02d", floor(year), floor(month), floor(day))
end

--- 1..7 with 1 = Monday. Computed, never looked up: a table of weekdays is a table that is
--- wrong after 2100.
function datepicker.weekday(year, month, day)
  local y = year
  if month < 3 then y = y - 1 end
  local zero = (y + floor(y / 4) - floor(y / 100) + floor(y / 400)
    + MONTH_SHIFT[month] + day) % 7
  -- Sakamoto counts from Sunday; the toolkit reads weeks Monday-first.
  return (zero + 6) % 7 + 1
end

--- Move a month by `delta`, carrying the year in both directions. Returns year, month.
function datepicker.add_months(year, month, delta)
  local total = year * 12 + (month - 1) + (delta or 0)
  -- Floor, not truncate: paging back from January must land on December of the year before,
  -- and truncation would send it to January of the year after.
  local shifted = floor(total / 12)
  return shifted, total - shifted * 12 + 1
end

--- -1, 0 or 1. Zero-padded ISO strings compare exactly like the dates they spell, so there is
--- no need to parse either side. A nil value sorts before every date, which is what an empty
--- field means when it is compared against a bound.
function datepicker.compare(a, b)
  if a == b then return 0 end
  if a == nil then return -1 end
  if b == nil then return 1 end
  if a < b then return -1 end
  return 1
end

--- The 42 cells a month view shows, as `{ iso, year, month, day, outside }`. The leading and
--- trailing days belong to the neighbouring months and stay selectable: a person clicking the
--- 31st under a November header does not expect nothing to happen.
local function cells_for(year, month)
  local lead = datepicker.weekday(year, month, 1) - 1
  local days = datepicker.days_in_month(year, month)
  local cells = {}
  for index = 0, ROWS * 7 - 1 do
    local y, m, d = year, month, index - lead + 1
    if d < 1 then
      y, m = datepicker.add_months(year, month, -1)
      d = datepicker.days_in_month(y, m) + d
    elseif d > days then
      d = d - days
      y, m = datepicker.add_months(year, month, 1)
    end
    cells[#cells + 1] = {
      iso = datepicker.format(y, m, d), year = y, month = m, day = d, outside = m ~= month,
    }
  end
  return cells
end

-- -- drawing helpers ------------------------------------------------------

--- A calendar mark at `size` px, drawn entirely from lines so the popup needs no icon set and
--- every backend renders it identically.
local function calendar_mark(ui, x, y, size, color)
  ui.backend.set_color(color)
  ui.backend.rect("line", x + 0.5, y + 0.5, size - 1, size - 1, 2)
  ui.backend.line(x, y + size * 0.34, x + size, y + size * 0.34)
  ui.backend.line(x + size * 0.3, y + size * 0.06, x + size * 0.3, y + size * 0.28)
  ui.backend.line(x + size * 0.7, y + size * 0.06, x + size * 0.7, y + size * 0.28)
end

--- A chevron pointing `dir` (1 = right). Two strokes: the same mark `select` uses, so an
--- open dropdown and an open calendar feel like one family of overlay.
local function chevron(ui, cx, cy, dir, color, reach)
  local r = reach or 4
  ui.backend.set_color(color)
  ui.backend.line(cx + 2 * dir, cy - r, cx - 2 * dir, cy)
  ui.backend.line(cx - 2 * dir, cy, cx + 2 * dir, cy + r)
end

-- -- the widget -----------------------------------------------------------

--- Returns value, changed. See the file header for the full spec.
function datepicker.widget(ui, o)
  local t = ui.theme
  local id = o.id
  local sid = tostring(id)
  local enabled = o.enabled ~= false
  local state = ui:state(id)
  local value = o.value
  local changed = false
  -- `today` is an option, not a clock read, so a spec and a screenshot host are reproducible.
  local today = o.today or os.date("%Y-%m-%d")
  local min, max = o.min, o.max

  -- A control that is disabled mid-edit leaves its calendar closed: a popup nobody can use is
  -- worse than a value nobody can change.
  if not enabled then state.open = false end

  local function in_range(iso)
    if iso == nil then return false end
    if min and datepicker.compare(iso, min) < 0 then return false end
    if max and datepicker.compare(iso, max) > 0 then return false end
    return true
  end

  local function pick(iso)
    state.open = false
    state.hot = iso
    if iso ~= value then
      value = iso
      changed = true
    end
  end

  -- Keyboard opens the calendar too, and lands on the same month the value is in.
  if enabled and not state.open and keyboard.open(ui, id) then
    state.open = true
    local y, m, d = datepicker.parse(value)
    if not y then y, m, d = datepicker.parse(today) end
    if y then
      state.view_y, state.view_m = y, m
      state.hot = datepicker.format(y, m, d)
    end
  end

  -- The control opens and closes. A click *outside* the popup never reaches here: the layer
  -- turns it into a dismiss and swallows it, so this branch only ever sees the control.
  if enabled and ui:clicked(id) then
    state.open = not state.open
    if state.open then
      -- Opening lands on a month the person can act in: the value, else today, else wherever
      -- the calendar was left the last time it was open.
      local y, m, d = datepicker.parse(value)
      if not y then y, m, d = datepicker.parse(today) end
      if not y then
        y, m, d = state.view_y or 2000, state.view_m or 1, 1
      end
      state.view_y, state.view_m = y, m
      state.hot = datepicker.format(y, m, d)
    end
  end

  -- A host may open the calendar by setting `state.open` (a demo, an automation plan, a
  -- keyboard shortcut). The month still has to come from the value, not from the year 2000.
  if state.open and not state.view_y then
    local y, m, d = datepicker.parse(value)
    if not y then y, m, d = datepicker.parse(today) end
    if y then
      state.view_y, state.view_m = y, m
      state.hot = datepicker.format(y, m, d)
    end
  end

  local view_y = state.view_y or 2000
  local view_m = state.view_m or 1
  local hot = state.hot

  -- Paging keeps the highlighted day with the view, clamped to the new month's length: a
  -- person standing on the 31st who pages to February expects the 28th, not a vanished cursor.
  local function page(delta)
    view_y, view_m = datepicker.add_months(view_y, view_m, delta)
    local y, m, d = datepicker.parse(hot)
    d = y and math.min(d, datepicker.days_in_month(view_y, view_m)) or 1
    hot = datepicker.format(view_y, view_m, d)
    state.view_y, state.view_m, state.hot = view_y, view_m, hot
  end

  -- Arrows walk the grid, so the whole calendar is reachable without the page buttons, and a
  -- step off the end of a month carries into the next one.
  local function step(delta)
    local y, m, d = datepicker.parse(hot)
    if not y then return end
    d = d + delta
    while d < 1 do
      y, m = datepicker.add_months(y, m, -1)
      d = d + datepicker.days_in_month(y, m)
    end
    while d > datepicker.days_in_month(y, m) do
      d = d - datepicker.days_in_month(y, m)
      y, m = datepicker.add_months(y, m, 1)
    end
    hot = datepicker.format(y, m, d)
    view_y, view_m = y, m
    state.view_y, state.view_m, state.hot = y, m, hot
  end

  local open = enabled and state.open == true

  if open then
    if ui:clicked(sid .. ":prev") then
      page(-1)
    elseif ui:clicked(sid .. ":next") then
      page(1)
    else
      -- The click is resolved against the six rows that were on screen last frame, which is
      -- exactly the grid `cells_for` rebuilds here.
      for _, cell in ipairs(cells_for(view_y, view_m)) do
        if ui:clicked(sid .. ":day:" .. cell.iso) then
          if in_range(cell.iso) then pick(cell.iso) end
          break
        end
      end
    end
    if state.open then
      -- The keys belong to the popup while it is open, whichever control holds focus.
      if ui:take_key("left") then step(-1)
      elseif ui:take_key("right") then step(1)
      elseif ui:take_key("up") then step(-7)
      elseif ui:take_key("down") then step(7)
      elseif ui:take_key("pageup") then page(-1)
      elseif ui:take_key("pagedown") then page(1)
      elseif ui:take_key("enter") then
        if hot and in_range(hot) then pick(hot) end
      end
      -- Escape is not read here: the router hands it to the layer's dismiss before any widget
      -- sees it, which is what makes every overlay in the toolkit close the same way.
    end
  end

  -- -- the closed control: a select that happens to hold a date --------------

  local r = o.rect
  local focus = ui:is_focused(id)
  local hovered = enabled and ui:is_hovered(id)
  local hover = ui:animate("hover:" .. sid, hovered and 1 or 0, 18)
  local bg = t.color.sunk
  if hover > 0 then bg = t.mix(bg, t.color.hover, hover * 0.7) end
  ui.backend.set_color(bg)
  ui.backend.rect("fill", r.x, r.y, r.w, r.h, t.radius_sm)
  ui.backend.set_color(focus and t.color.accent
    or (hovered and t.color.line_strong or t.color.line))
  ui.backend.rect("line", r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1, t.radius_sm)

  local font = t.font.body
  local mark_size = math.min(14, r.h - t.space.md)
  local mark_x = r.x + r.w - t.space.md - mark_size
  calendar_mark(ui, mark_x, r.y + (r.h - mark_size) / 2, mark_size,
    enabled and t.color.mute or t.color.faint)

  local filled = value ~= nil and value ~= ""
  local shown = filled and value or (o.placeholder or "Choose a date")
  local row_y = text.middle(r.y, r.h, font)
  text.draw(ui.backend, text.ellipsize(shown, font, mark_x - r.x - t.space.md), r.x + t.space.sm,
    row_y, { font = font, color = filled and (enabled and t.color.ink or t.color.faint)
      or t.color.faint })

  -- A caption above the box, the convention `field` and `slider` already use: the toolkit
  -- never guesses a label's rect, so a label is either drawn by the caller or right here.
  if o.label then
    text.draw(ui.backend, o.label, r.x, r.y - text.line_height(t.font.small) - 2,
      { font = t.font.small, color = t.color.mute })
  end
  if focus then
    ui.backend.set_color(t.alpha(t.color.accent, 0.8))
    ui.backend.rect("line", r.x - 1.5, r.y - 1.5, r.w + 3, r.h + 3, t.radius_sm + 2)
  end

  ui:zone({ id = id, rect = r, focusable = enabled, role = "combobox",
    label = o.label or shown, value = value, disabled = not enabled,
    cursor = enabled and "hand" or nil })

  -- -- the popup -------------------------------------------------------------

  if state.open then
    local pad = t.space.sm
    local cell_w = math.max(t.row + t.space.xs, font:getWidth("30") + t.space.md)
    local cell_h = t.row
    local header_h = t.control
    local week_h = text.line_height(t.font.tiny) + t.space.xs
    local grid_w = cell_w * 7
    local title_w = t.font.ui:getWidth("September 2026") + t.space.xl * 2
    local width = math.max(grid_w, title_w) + pad * 2
    local height = pad * 2 + header_h + week_h + cell_h * ROWS
    local below = r.y + r.h + 2
    local top = below
    if below + height > ui.height - t.space.sm then
      top = math.max(t.space.sm, r.y - height - 2)
    end
    local panel = rect.clamp_inside(rect.new(r.x, top, width, height), ui:root())
    local grid_x = panel.x + (panel.w - grid_w) / 2
    local header_y = panel.y + pad
    local week_y = header_y + header_h
    local grid_y = week_y + week_h
    -- Read back from the state, not from the locals above: a step or a page inside this same
    -- frame has already moved the month, and the popup must draw the month the person chose.
    local shown_y = state.view_y or view_y
    local shown_m = state.view_m or view_m
    local cells = cells_for(shown_y, shown_m)
    local today_iso = datepicker.parse(today) and today or nil
    local chosen = value
    local cursor = state.hot

    -- Deferred, so the calendar paints over the panes that are drawn after this form.
    ui:defer(function()
      ui:begin_layer({
        id = "datepicker:" .. sid,
        rect = panel,
        capture = true,
        modal = true,
        -- Every way out of the popup leaves the value alone. A calendar that commits while
        -- you are merely paging around is a calendar you learn to fear.
        dismiss = function() state.open = false end,
      })
      ui.backend.set_color(t.alpha(t.color.shadow, 0.7))
      ui.backend.rect("fill", panel.x + 2, panel.y + 3, panel.w, panel.h, t.radius)
      ui.backend.set_color(t.color.panel2)
      ui.backend.rect("fill", panel.x, panel.y, panel.w, panel.h, t.radius)
      ui.backend.set_color(t.color.line_strong)
      ui.backend.rect("line", panel.x + 0.5, panel.y + 0.5, panel.w - 1, panel.h - 1, t.radius)

      local button_w = math.min(header_h, cell_w)
      local prev_r = rect.new(panel.x + pad, header_y, button_w, header_h)
      local next_r = rect.new(panel.x + panel.w - pad - button_w, header_y, button_w, header_h)
      for _, side in ipairs({
        { id = sid .. ":prev", box = prev_r, dir = -1, label = "previous month" },
        { id = sid .. ":next", box = next_r, dir = 1, label = "next month" },
      }) do
        local over = ui:is_hovered(side.id)
        if over then
          ui.backend.set_color(t.color.hover)
          ui.backend.rect("fill", side.box.x, side.box.y, side.box.w, side.box.h, t.radius_sm)
        end
        local cx, cy = side.box.x + side.box.w / 2, side.box.y + side.box.h / 2
        chevron(ui, cx, cy, side.dir, over and t.color.ink or t.color.mute)
        -- `focus_target = id` keeps focus on the control: the popup is part of the control, not
        -- a second tab stop, so tabbing never lands inside a transient month grid.
        ui:zone({ id = side.id, rect = side.box, role = "button", label = side.label,
          focus_target = id, cursor = "hand" })
      end

      local title_font = t.font.ui
      text.draw(ui.backend, MONTH_NAMES[shown_m] .. " " .. tostring(shown_y),
        prev_r.x + prev_r.w, text.middle(header_y, header_h, title_font),
        { font = title_font, color = t.color.ink, align = "center",
          width = next_r.x - (prev_r.x + prev_r.w) })

      for index, initial in ipairs(WEEKDAY_INITIALS) do
        text.draw(ui.backend, initial, grid_x + (index - 1) * cell_w, week_y, {
          font = t.font.tiny, color = t.color.faint, align = "center", width = cell_w,
        })
      end

      for index, cell in ipairs(cells) do
        local col = (index - 1) % 7
        local row = floor((index - 1) / 7)
        local box = rect.new(grid_x + col * cell_w, grid_y + row * cell_h, cell_w, cell_h)
        local day_id = sid .. ":day:" .. cell.iso
        local usable = in_range(cell.iso)
        local selected = cell.iso == chosen
        local over = usable and ui:is_hovered(day_id)
        local ring = rect.inset(box, 3)

        if selected then
          ui.backend.set_color(t.color.accent)
          ui.backend.rect("fill", ring.x, ring.y, ring.w, ring.h, ring.h / 2)
        elseif over then
          ui.backend.set_color(t.color.hover)
          ui.backend.rect("fill", ring.x, ring.y, ring.w, ring.h, ring.h / 2)
        end
        if cell.iso == today_iso and not selected then
          ui.backend.set_color(t.alpha(t.color.info, 0.85))
          ui.backend.rect("line", ring.x + 0.5, ring.y + 0.5, ring.w - 1, ring.h - 1,
            ring.h / 2)
        end
        if cell.iso == cursor and not selected and usable then
          ui.backend.set_color(t.alpha(t.color.accent, 0.9))
          ui.backend.rect("line", ring.x + 1.5, ring.y + 1.5, ring.w - 3, ring.h - 3,
            ring.h / 2)
        end

        local ink = t.color.ink
        if not usable then
          ink = t.color.faint
        elseif selected then
          ink = t.color.accent_ink
        elseif cell.outside then
          ink = t.color.ink_dim
        end
        text.draw(ui.backend, tostring(cell.day), box.x,
          text.middle(box.y, box.h, font),
          { font = font, color = ink, align = "center", width = box.w })
        ui:zone({ id = day_id, rect = box, role = "gridcell", label = cell.iso,
          value = cell.iso, focus_target = id, disabled = not usable,
          cursor = usable and "hand" or nil })
      end
      ui:end_layer()
    end)
  end

  return value, changed
end

return datepicker
