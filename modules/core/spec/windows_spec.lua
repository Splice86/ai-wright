local helpers = require("modules.core.spec.helpers")
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")
local windows = require("modules.core.windows")

return function(t)
  t.test("floating windows drag, resize, raise and close", function()
    local set = windows.new({ rect = rect.new(0, 0, 800, 600) })
    set:add({
      id = "one", title = "One", rect = rect.new(20, 20, 300, 200),
      build = function(ui, content)
        widgets.label(ui, { rect = content, text = "first" })
      end,
    })
    set:add({
      id = "two", title = "Two", rect = rect.new(200, 100, 300, 200),
      build = function(ui, content)
        widgets.label(ui, { rect = content, text = "second" })
      end,
    })
    local s = helpers.screen(function(ui) set:draw(ui) end)
    s:frame()
    t.ok(s:zone("one:frame"), "a window registers a frame")
    t.ok(s:zone("one:title"), "a window registers a title bar")
    t.eq(set:top(), "two", "the last added window is on top")

    s:click("one:title")
    t.eq(set:top(), "one", "clicking a title raises that window")

    local before_x = set:get("one").rect.x
    local title = s:zone("one:title").rect
    local x, y = rect.center(title)
    s:move(x, y):down(x, y):frame()
    s:move(x + 70, y + 30):frame()
    s:up(x + 70, y + 30):frame()
    t.ok(set:get("one").rect.x > before_x, "dragging the title moves the window")

    local before_w = set:get("one").rect.w
    local grip = s:zone("one:resize").rect
    local gx, gy = rect.center(grip)
    s:move(gx, gy):down(gx, gy):frame()
    s:move(gx + 50, gy + 40):frame()
    s:up(gx + 50, gy + 40):frame()
    t.ok(set:get("one").rect.w > before_w, "dragging the grip resizes the window")

    t.eq(s:zone("one:close").closes, true, "the close button says it closes, so an exerciser holds it to that")
    s:click("one:close")
    s:frame(2)
    t.ok(not s:zone("one:frame"), "closing removes the window")
    t.eq(set:top(), "two")
  end)

  t.test("pressing a control inside a window behind raises that window", function()
    for _, multiline in ipairs({ false, true }) do
      local set = windows.new({ rect = rect.new(0, 0, 800, 600) })
      local value = ""
      set:add({
        id = "back", title = "Back", rect = rect.new(20, 20, 300, 200),
        build = function(ui, content)
          value = field.widget(ui, { id = "back:text", multiline = multiline, value = value,
            rect = rect.new(content.x + 10, content.y + 10, 260, multiline and 80 or 30) }) or value
        end,
      })
      set:add({ id = "front", title = "Front", rect = rect.new(180, 30, 300, 200) })
      local s = helpers.screen(function(ui) set:draw(ui) end)
      s:frame(2)
      t.eq(set:top(), "front")

      -- Where the two overlap, the press is the front window's.
      s:move(250, 70):down(250, 70):frame()
      s:up(250, 70):frame()
      t.eq(set:top(), "front", "a press on the front window leaves it on top")
      t.ok(s.ui.focus ~= "back:text", "and does not reach the field behind it")

      -- The part of the field that shows beside the front window.
      local zone = s:zone("back:text").rect
      local x, y = zone.x + 10, zone.y + 10
      s:move(x, y):down(x, y):frame()
      t.eq(set:top(), "back", "pressing the field raises its window")
      s:up(x, y):frame(2)
      t.eq(s.ui.focus, "back:text", "and the field still takes focus")
    end
  end)

  t.test("a button in a window behind raises it and still gets its click", function()
    local set = windows.new({ rect = rect.new(0, 0, 800, 600) })
    local clicks = 0
    set:add({ id = "low", title = "Low", rect = rect.new(20, 20, 300, 200),
      build = function(ui, content)
        if widgets.button(ui, { id = "low:go", label = "Go", rect = rect.new(content.x + 10, content.y + 10, 100, 30) }) then
          clicks = clicks + 1
        end
      end })
    set:add({ id = "mid", title = "Mid", rect = rect.new(150, 20, 300, 200) })
    set:add({ id = "high", title = "High", rect = rect.new(400, 20, 300, 200) })
    local s = helpers.screen(function(ui) set:draw(ui) end)
    s:frame(2)
    s:click("low:go")
    s:frame(2)
    t.eq(set:top(), "low")
    t.eq(clicks, 1, "one press, one click")
    t.eq(table.concat(set.order, ","), "mid,high,low", "the others keep their order")
  end)

  t.test("the close button is a target at every scale", function()
    for _, scale in ipairs({ 1, 2 }) do
      local set = windows.new({ rect = rect.new(0, 0, 800 * scale, 600 * scale) })
      set:add({ id = "one", title = "One", rect = rect.new(20, 20, 300 * scale, 200 * scale) })
      local s = helpers.screen(function(ui) set:draw(ui) end, { scale = scale, width = 900 * scale, height = 600 * scale })
      s:frame()
      local close = s:zone("one:close").rect
      t.ok(close.w >= s.ui.theme.min_target and close.h >= s.ui.theme.min_target,
        "scale " .. scale .. ": " .. close.w .. "x" .. close.h)
    end
  end)
end
