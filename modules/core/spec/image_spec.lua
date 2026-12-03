local helpers = require("modules.core.spec.helpers")
local image = require("modules.core.image")
local icons = require("modules.core.icons")
local rect = require("modules.core.rect")

return function(t)
  t.test("contain letterboxes and centres", function()
    local r = image.fit(rect.new(0, 0, 100, 50), 64, 64, "contain")
    t.near(r.w, 50)
    t.near(r.h, 50)
    t.near(r.x, 25)
    t.near(r.y, 0)
  end)

  t.test("cover fills and crops", function()
    local r = image.fit(rect.new(0, 0, 100, 50), 64, 64, "cover")
    t.near(r.w, 100)
    t.near(r.h, 100)
    t.near(r.y, -25)
  end)

  t.test("stretch ignores the aspect ratio", function()
    local r = image.fit(rect.new(0, 0, 100, 50), 64, 64, "stretch")
    t.eq(r.w, 100)
    t.eq(r.h, 50)
  end)

  t.test("a widget loads, fits and draws", function()
    local s = helpers.screen(function(ui)
      image.widget(ui, { id = "pic", rect = rect.new(0, 0, 100, 50), path = "logo.png" })
    end)
    s:frame()
    local drawn = nil
    for _, op in ipairs(s.backend.log) do
      if op.op == "image" then drawn = op end
    end
    t.ok(drawn ~= nil)
    t.near(drawn.w, 50)
    t.eq(s:zone("pic").role, "image")
  end)

  t.test("a missing image falls back to its placeholder", function()
    local s = helpers.screen(function(ui)
      image.widget(ui, { id = "avatar", rect = rect.new(0, 0, 64, 64),
        path = "missing.png", placeholder = "AB", tone = { 0.4, 0.9, 0.7, 1 },
        alt = "Ada Lovelace" })
    end, { images = false })
    s:frame()
    t.ok(s:zone("avatar") ~= nil)
    local label = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "print" and op.text == "AB" then label = true end
    end
    t.ok(label)
  end)

  t.test("every icon draws, and an unknown one says so", function()
    local s = helpers.screen(function(ui)
      local x = 0
      for _, name in ipairs(icons.names) do
        t.ok(icons.draw(ui, name, rect.new(x, 0, 24, 24), ui.theme.color.ink), name)
        x = x + 26
      end
      t.ok(not icons.draw(ui, "not-an-icon", rect.new(0, 0, 24, 24)))
    end)
    s:frame()
  end)

  t.test("a plus is two strokes, with nothing joining them", function()
    local s = helpers.screen(function(ui)
      icons.draw(ui, "plus", rect.new(0, 0, 100, 100), ui.theme.color.ink)
    end)
    s:frame()
    local lines = {}
    for _, op in ipairs(s.backend.log) do
      if op.op == "line" then lines[#lines + 1] = op end
    end
    t.eq(#lines, 2, "a plus is a horizontal and a vertical, not a polyline")
    local horizontal, vertical = false, false
    for _, line in ipairs(lines) do
      if line.y1 == line.y2 then horizontal = true end
      if line.x1 == line.x2 then vertical = true end
    end
    t.ok(horizontal, "one stroke is horizontal")
    t.ok(vertical, "one stroke is vertical")
  end)

  t.test("a close is two diagonals, with no rung joining them", function()
    local s = helpers.screen(function(ui)
      icons.draw(ui, "close", rect.new(0, 0, 100, 100), ui.theme.color.ink)
    end)
    s:frame()
    local lines = {}
    for _, op in ipairs(s.backend.log) do
      if op.op == "line" then lines[#lines + 1] = op end
    end
    t.eq(#lines, 2, "an X is two diagonals, not four strokes")
  end)

  t.test("an icon button is a button with an accessible name", function()
    local program = { clicks = 0 }
    local s = helpers.screen(function(ui, a)
      if icons.button(ui, { id = "add", rect = rect.new(0, 0, 32, 32), icon = "plus", label = "Add row" }) then
        a.clicks = a.clicks + 1
      end
    end, { program = program })
    s:frame()
    s:click("add")
    t.eq(program.clicks, 1)
    t.eq(s:zone("add").label, "Add row")
  end)
end
