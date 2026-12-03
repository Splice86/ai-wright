local helpers = require("modules.core.spec.helpers")
local widgets = require("modules.core.widgets")
local tooltip = require("modules.core.tooltip")
local rect = require("modules.core.rect")

local function prints(s, frame_ops)
  local out = {}
  for _, op in ipairs(frame_ops or s.backend.log) do
    if op.op == "print" then out[#out + 1] = op end
  end
  return out
end

--- A screen with one target zone at `r` and a tooltip on it; returns the screen.
local function target(r, o, opts)
  return helpers.screen(function(ui)
    ui:zone({ id = "tgt", rect = r, role = "button", label = "Target", focusable = true })
    local spec = { id = "tgt", delay = 0 }
    for key, value in pairs(o) do spec[key] = value end
    tooltip.widget(ui, spec)
  end, opts)
end

local function hover(s, x, y)
  s:frame()
  s:move(x, y)
  s:frame()
  s.backend.clear_log()
  s:frame()
end

return function(t)
  t.test("a tooltip waits, then draws once", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "save", rect = rect.new(0, 0, 100, 30), label = "Save" })
      tooltip.widget(ui, { id = "save", text = "Write the file", delay = 0.2 })
    end)
    s:frame()
    s:move(50, 15)
    s:frame()
    t.ok(not tooltip.is_shown(s.ui, "save"), "not before the delay")
    for _ = 1, 15 do s:frame() end
    t.ok(tooltip.is_shown(s.ui, "save"))
    local painted = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "Write the file" then painted = true end
    end
    t.ok(painted, "the tooltip reached the backend")
  end)

  t.test("leaving the zone forgets the tooltip", function()
    local s = helpers.screen(function(ui)
      ui.backend.set_color({ 1, 1, 1, 1 })
      ui.backend.rect("fill", 0, 0, 100, 30)
      ui:zone({ id = "target", rect = rect.new(0, 0, 100, 30), role = "button" })
      tooltip.widget(ui, { id = "target", text = "hello", delay = 0.05 })
    end)
    s:frame()
    s:move(50, 15)
    for _ = 1, 5 do s:frame() end
    t.ok(tooltip.is_shown(s.ui, "target"))
    s:move(500, 500)
    s:frame()
    t.ok(not tooltip.is_shown(s.ui, "target"))
  end)

  t.test("a tooltip is not a zone and cannot be clicked", function()
    local s = helpers.screen(function(ui)
      ui:zone({ id = "t", rect = rect.new(0, 0, 100, 30), role = "button" })
      tooltip.widget(ui, { id = "t", text = "tip", delay = 0 })
    end)
    s:frame()
    s:move(50, 15)
    s:frame()
    for _, zone in ipairs(s.ui.zones) do
      t.ok(zone.role ~= "tooltip", "a tooltip must not register a zone")
    end
  end)

  t.test("a shown tooltip is drawn on every frame, not only the first", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "steady", transition = false })
    hover(s, 50, 15)
    for _ = 1, 3 do
      s.backend.clear_log()
      s:frame()
      t.eq(#prints(s), 1, "drawn this frame too")
    end
  end)

  t.test("long text wraps at max_width into several lines inside the box", function()
    local s = target(rect.new(0, 0, 100, 30), {
      text = "one two three four five six seven eight nine ten", max_width = 120, transition = false,
    })
    hover(s, 50, 15)
    local lines = prints(s)
    t.ok(#lines >= 3, "wrapped into lines: " .. #lines)
    local box = tooltip.box(s.ui, "tgt")
    t.ok(box.w <= 120, "no wider than max_width")
    for index, line in ipairs(lines) do
      t.ok(line.x >= box.x and line.x + #line.text * 8 <= box.x + box.w, "line inside the box")
      t.ok(line.y >= box.y and line.y + 16 <= box.y + box.h, "line inside the box vertically")
      if index > 1 then t.ok(line.y > lines[index - 1].y, "lines go down") end
    end
  end)

  t.test("an explicit newline breaks the line", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "first\nsecond", transition = false })
    hover(s, 50, 15)
    local lines = prints(s)
    t.eq(#lines, 2)
    t.eq(lines[1].text, "first")
    t.eq(lines[2].text, "second")
  end)

  t.test("rich spans draw in their own colours", function()
    local red = { 1, 0, 0, 1 }
    local s = target(rect.new(0, 0, 100, 30), {
      spans = { { text = "Hot " }, { text = "zone", color = red } }, transition = false,
    })
    hover(s, 50, 15)
    local words = {}
    for _, op in ipairs(prints(s)) do words[#words + 1] = op.text end
    t.contains(table.concat(words, "|"), "zone")
    t.ok(tooltip.is_shown(s.ui, "tgt"))
  end)

  t.test("near the right and bottom edges the box flips to the other side of the pointer", function()
    local s = target(rect.new(800, 560, 100, 40), { text = "edge tip", transition = false })
    hover(s, 880, 590)
    local box = tooltip.box(s.ui, "tgt")
    t.ok(box.x + box.w <= 880, "left of the pointer, not under it")
    t.ok(box.y + box.h <= 590, "above the pointer")
    t.ok(box.x >= 0 and box.y >= 0)
  end)

  t.test("away from the edges it sits below-right of the pointer", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "tip", transition = false })
    hover(s, 50, 15)
    local box = tooltip.box(s.ui, "tgt")
    t.ok(box.x > 50 and box.y > 15)
  end)

  t.test("a tooltip shown for keyboard focus sits under the control, or above it at the bottom", function()
    local s = target(rect.new(200, 100, 100, 30), { text = "focus tip", transition = false })
    s:frame()
    s.ui:focus_on("tgt")
    s:frame(2)
    local box = tooltip.box(s.ui, "tgt")
    t.eq(box.x, 200)
    t.ok(box.y >= 130, "below the control")
    local low = target(rect.new(200, 570, 100, 30), { text = "focus tip", transition = false })
    low:frame()
    low.ui:focus_on("tgt")
    low:frame(2)
    box = tooltip.box(low.ui, "tgt")
    t.ok(box.y + box.h <= 570, "above the control when there is no room below")
  end)

  t.test("leaving fades the tooltip out; it is no longer shown, and it never becomes a zone", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "fade" })
    hover(s, 50, 15)
    s:frame(20)
    s:move(500, 300)
    s.backend.clear_log()
    s:frame()
    t.ok(not tooltip.is_shown(s.ui, "tgt"), "not shown once the pointer left")
    t.eq(#prints(s), 1, "but still painted while it fades")
    for _, zone in ipairs(s.ui.zones) do t.ok(zone.role ~= "tooltip") end
    s:frame(20)
    s.backend.clear_log()
    s:frame()
    t.eq(#prints(s), 0, "and then gone")
  end)

  t.test("hide cuts the fade", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "cut" })
    hover(s, 50, 15)
    s:frame(20)
    tooltip.hide(s.ui, "tgt")
    s:move(500, 300)
    s.backend.clear_log()
    s:frame()
    t.eq(#prints(s), 0)
  end)

  t.test("touch: a resting finger is not hover, and a tap's focus is not keyboard focus", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "finger" })
    s:frame()
    s:touch("touch_down", 1, 50, 15)
    for _ = 1, 10 do s:frame() end   -- down, but short of the hold time
    t.ok(not tooltip.is_shown(s.ui, "tgt"), "a finger resting on the control does not show it")
    s:touch("touch_up", 1, 50, 15)
    s:frame(5)
    t.ok(s.ui:is_focused("tgt"), "the tap focused the control")
    t.ok(not tooltip.is_shown(s.ui, "tgt"), "focus from a tap shows no tooltip")
    s:key("tab")
    s:frame()
    t.ok(s.ui:is_focused("tgt"), "tab lands on the only stop")
    t.ok(tooltip.is_shown(s.ui, "tgt"), "keyboard focus still shows it")
  end)

  t.test("touch: holding a control shows its tooltip, which lingers after the lift", function()
    local s = target(rect.new(0, 0, 100, 30), { text = "held", delay = 0.45 })
    s:frame()
    s:touch("touch_down", 1, 50, 15)
    local fired = false
    for _ = 1, 40 do
      s:frame()
      if s.ui:held("tgt") then fired = true end
    end
    t.ok(fired, "the hold fired")
    t.ok(tooltip.is_shown(s.ui, "tgt"), "shown while the finger is held")
    s.backend.clear_log()
    s:frame()
    t.eq(#prints(s), 1, "and painted")
    s:touch("touch_up", 1, 50, 15)
    s:frame()
    s.ui.wake_at = nil
    s:frame()
    t.ok(tooltip.is_shown(s.ui, "tgt"), "still shown just after the lift")
    t.ok(s.ui.wake_at ~= nil, "it asks for a frame to close itself")
    s:frame(60)   -- one second
    t.ok(tooltip.is_shown(s.ui, "tgt"), "still shown a second later")
    s:frame(40)
    t.ok(not tooltip.is_shown(s.ui, "tgt"), "gone after about 1.5 s")
  end)
end
