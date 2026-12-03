-- The date picker: the calendar arithmetic (pure, no UI) and the control over it.
--
-- The arithmetic is asserted on known dates, not on os.time, so the suite answers the same on
-- every machine and in every time zone. The control is driven the way a person drives it:
-- queue an event, draw a frame, look at what came back.

local helpers = require("modules.core.spec.helpers")
local datepicker = require("modules.core.datepicker")
local rect = require("modules.core.rect")

local function make(program)
  return helpers.screen(function(ui, a)
    a.value, a.changed = datepicker.widget(ui, {
      id = "due", rect = rect.new(10, 10, 220, 30), value = a.value, label = "Due date",
      min = a.min, max = a.max, today = a.today or "2026-10-19",
    })
  end, { program = program })
end

-- `find_zone` falls back to the previous frame on purpose, so "this is gone from the
-- screen" has to be asked of the frame that was just drawn.
local function in_frame(s, id)
  for _, zone in ipairs(s.ui.zones) do
    if zone.id == id then return zone end
  end
  return nil
end

local function printed(s, want)
  for _, op in ipairs(s.backend.log) do
    if op.op == "print" and op.text == want then return true end
  end
  return false
end

return function(t)
  -- -- pure arithmetic ----------------------------------------------------

  t.test("parse and format round trip", function()
    local y, m, d = datepicker.parse("2026-10-21")
    t.eq(y, 2026)
    t.eq(m, 10)
    t.eq(d, 21)
    t.eq(datepicker.format(y, m, d), "2026-10-21")
    t.eq(datepicker.format(2027, 1, 5), "2027-01-05")
  end)

  t.test("parse rejects strings that are not dates", function()
    t.eq(datepicker.parse("2026-13-01"), nil, "month 13")
    t.eq(datepicker.parse("2026-02-30"), nil, "the 30th of February")
    t.eq(datepicker.parse("2026-10-21T09:00"), nil, "an instant, not a date")
    t.eq(datepicker.parse(""), nil, "empty")
    t.eq(datepicker.parse(nil), nil, "nil")
  end)

  t.test("days_in_month knows about leap years", function()
    t.eq(datepicker.days_in_month(2024, 2), 29)
    t.eq(datepicker.days_in_month(2023, 2), 28)
    t.eq(datepicker.days_in_month(2000, 2), 29, "a century that is a leap year")
    t.eq(datepicker.days_in_month(1900, 2), 28, "a century that is not")
    t.eq(datepicker.days_in_month(2026, 10), 31)
    t.eq(datepicker.days_in_month(2026, 9), 30)
  end)

  t.test("weekday is Monday-based", function()
    t.eq(datepicker.weekday(2026, 10, 19), 1, "2026-10-19 is a Monday")
    t.eq(datepicker.weekday(2026, 10, 21), 3, "so the 21st is a Wednesday")
    t.eq(datepicker.weekday(2024, 1, 1), 1, "2024-01-01 is a Monday")
    t.eq(datepicker.weekday(2024, 2, 29), 4, "leap day 2024 is a Thursday")
    t.eq(datepicker.weekday(2026, 10, 18), 7, "the Sunday before it")
  end)

  t.test("add_months carries the year both ways", function()
    local y, m = datepicker.add_months(2026, 12, 1)
    t.eq(y, 2027)
    t.eq(m, 1)
    y, m = datepicker.add_months(2026, 1, -1)
    t.eq(y, 2025)
    t.eq(m, 12)
    y, m = datepicker.add_months(2026, 10, 14)
    t.eq(y, 2027)
    t.eq(m, 12)
    y, m = datepicker.add_months(2026, 10, 0)
    t.eq(y, 2026)
    t.eq(m, 10)
  end)

  t.test("compare orders dates, empty last", function()
    t.eq(datepicker.compare("2026-10-19", "2026-10-19"), 0)
    t.eq(datepicker.compare("2026-10-19", "2026-10-20"), -1)
    t.eq(datepicker.compare("2027-01-01", "2026-12-31"), 1)
    t.eq(datepicker.compare(nil, "2026-10-19"), -1)
    t.eq(datepicker.compare("2026-10-19", nil), 1)
    t.eq(datepicker.compare(nil, nil), 0)
  end)

  -- -- the control --------------------------------------------------------

  t.test("the closed control shows the ISO value and its caption", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    t.ok(printed(s, "2026-10-19"))
    t.ok(printed(s, "Due date"))
    t.eq(program.value, "2026-10-19")
    t.eq(program.changed, false)
    t.ok(s.ui:find_zone("due").focusable)
  end)

  t.test("an empty control shows the placeholder", function()
    local program = { value = nil }
    local s = make(program)
    s:frame()
    t.ok(printed(s, "Choose a date"))
  end)

  t.test("clicking the control opens a calendar in a capturing layer", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    t.ok(not s.ui:layer_open("datepicker:due"))
    s:click("due")
    t.ok(s.ui:layer_open("datepicker:due"))
    t.ok(s.ui.layers[#s.ui.layers].capture, "the popup captures the pointer")
    t.ok(s:zone("due:day:2026-10-21") ~= nil)
    t.ok(s:zone("due:prev") ~= nil)
    t.ok(s:zone("due:next") ~= nil)
    s:frame()
    t.ok(s.ui:layer_open("datepicker:due"), "the popup survives a frame of its own")
  end)

  t.test("clicking a day returns the ISO value and closes", function()
    local program = { value = nil }
    local s = make(program)
    s:frame()
    s:click("due")
    s:click("due:day:2026-10-21")
    t.eq(program.value, "2026-10-21")
    t.eq(program.changed, true)
    t.ok(not s.ui:layer_open("datepicker:due"))
  end)

  t.test("clicking the day that is already the value changes nothing", function()
    local program = { value = "2026-10-21" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:click("due:day:2026-10-21")
    t.eq(program.value, "2026-10-21")
    t.eq(program.changed, false)
  end)

  t.test("the month stepper pages the calendar", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:click("due:next")
    t.ok(in_frame(s, "due:day:2026-11-19") ~= nil, "November is on screen")
    t.ok(in_frame(s, "due:day:2026-10-19") == nil, "October is not")
    s:click("due:prev")
    t.ok(in_frame(s, "due:day:2026-10-19") ~= nil, "and back")
    t.eq(program.value, "2026-10-19", "paging never commits a value")
  end)

  t.test("the six-week grid spills into the neighbouring months", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    s:click("due")
    -- October 2026 starts on a Thursday, so the first row is September 28..30.
    t.ok(s:zone("due:day:2026-09-28") ~= nil)
    t.eq(s:zone("due:day:2026-09-28").role, "gridcell")
  end)

  t.test("arrows and enter pick a day and cross the month boundary", function()
    local program = { value = "2026-10-30" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:key("right")
    s:key("right")
    s:key("enter")
    t.eq(program.value, "2026-11-01")
    t.eq(program.changed, true)
    t.ok(not s.ui:layer_open("datepicker:due"))
  end)

  t.test("keyboard opens on today when there is no value", function()
    local program = { value = nil, today = "2026-10-19" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:key("down")
    s:key("enter")
    t.eq(program.value, "2026-10-26")
  end)

  t.test("pageup and pagedown change the month on the keyboard", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:key("pagedown")
    t.ok(in_frame(s, "due:day:2026-11-19") ~= nil)
    s:key("pageup")
    t.ok(in_frame(s, "due:day:2026-10-19") ~= nil)
    t.eq(program.value, "2026-10-19")
  end)

  t.test("paging clamps the highlighted day to the shorter month", function()
    local program = { value = "2026-10-31" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:key("pagedown")
    t.ok(in_frame(s, "due:day:2026-11-30") ~= nil, "the cursor moved to the 30th")
    s:key("enter")
    t.eq(program.value, "2026-11-30")
  end)

  t.test("min and max disable the days outside them", function()
    local program = { value = nil, min = "2026-10-10", max = "2026-10-20", today = "2026-10-15" }
    local s = make(program)
    s:frame()
    s:click("due")
    t.eq(s:zone("due:day:2026-10-05").disabled, true)
    t.eq(s:zone("due:day:2026-10-25").disabled, true)
    t.eq(s:zone("due:day:2026-10-10").disabled, false)
    t.eq(s:zone("due:day:2026-10-20").disabled, false)
    s:click("due:day:2026-10-05")
    t.eq(program.value, nil, "a disabled day does nothing")
    t.eq(program.changed, false)
    t.ok(s.ui:layer_open("datepicker:due"), "and does not dismiss the popup")
    s:click("due:day:2026-10-20")
    t.eq(program.value, "2026-10-20")
  end)

  t.test("enter on a day outside the range is refused", function()
    local program = { value = "2026-10-20", max = "2026-10-20" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:key("down")
    s:key("enter")
    t.eq(program.value, "2026-10-20", "the cursor walked onto the 27th and entered nothing")
    t.ok(s.ui:layer_open("datepicker:due"))
  end)

  t.test("escape closes without changing the value", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:key("esc")
    t.eq(program.value, "2026-10-19")
    t.eq(program.changed, false)
    t.ok(not s.ui:layer_open("datepicker:due"))
    t.eq(s.ui.focus, "due", "focus comes back to the control")
  end)

  t.test("a click outside closes without changing the value", function()
    local program = { value = "2026-10-19" }
    local s = make(program)
    s:frame()
    s:click("due")
    s:click_at(600, 400)
    t.eq(program.value, "2026-10-19")
    t.ok(not s.ui:layer_open("datepicker:due"))
  end)

  t.test("today decides which month an empty control opens on", function()
    local program = { value = nil, today = "2027-03-04" }
    local s = make(program)
    s:frame()
    s:click("due")
    t.ok(in_frame(s, "due:day:2027-03-04") ~= nil, "March 2027, from today")
    t.ok(in_frame(s, "due:day:2026-10-19") == nil, "not the default today")
    -- The same control with a date already in it opens on that date's month instead.
    local other = { value = "2026-10-19", today = "2027-03-04" }
    local s2 = make(other)
    s2:frame()
    s2:click("due")
    t.ok(s2:zone("due:day:2026-10-19") ~= nil, "the value wins over today")
  end)

  t.test("a disabled control never opens", function()
    local s = helpers.screen(function(ui, a)
      a.value, a.changed = datepicker.widget(ui, {
        id = "due", rect = rect.new(10, 10, 220, 30), value = a.value,
        today = "2026-10-19", enabled = false,
      })
    end, { program = { value = "2026-10-19" } })
    s:frame()
    s:click("due")
    t.ok(not s.ui:layer_open("datepicker:due"))
    t.eq(s.ui:find_zone("due").focusable, false)
  end)

  t.test("the popup is painted above the content that follows the control", function()
    local program = { value = "2026-10-19" }
    local s = helpers.screen(function(ui, a)
      a.value, a.changed = datepicker.widget(ui, {
        id = "due", rect = rect.new(10, 10, 220, 30), value = a.value, today = a.today,
      })
      ui.backend.set_color({ 0.2, 0.2, 0.2, 1 })
      ui.backend.rect("fill", 0, 60, 600, 500)
    end, { program = program })
    s:frame()
    s:click("due")
    local body, after = false, false
    for _, op in ipairs(s.backend.log) do
      if op.op == "rect" and op.mode == "fill" and op.y == 60 then body = true end
      if body and op.op == "print" and op.text == "October 2026" then after = true end
    end
    t.ok(after, "the calendar header is painted after the body")
  end)
end
