-- The dashboard screen with no window: Testkit.screen draws modules/program/ui.lua on the headless backend.
local Testkit = require("modules.core.dev.testkit")
local Charts = require("modules.charts")
local Feed = require("modules.program.feed")
local View = require("modules.program.ui")

local function series(samples)
  local s = Charts.Series.new({ name = "reading", capacity = 600 })
  for i = 1, samples do s:push(i * Feed.EVERY, Feed.value(i * Feed.EVERY)) end
  return s
end

local function open(program)
  return Testkit.screen(function(ui, state) View.draw(ui, ui:root(), state) end, { program = program }).frame()
end

return function(t)
  t.test("nothing on the screen can crash it, empty or full", function()
    for _, samples in ipairs({ 0, 1, 120 }) do
      local result = Testkit.exercise(open({ series = series(samples) }))
      t.ok(result.ok, result.message)
      t.eq(result.unnamed, 0, "a control without an id cannot be driven or tested")
    end
  end)

  t.test("the chart reads out the newest sample of the series", function()
    local screen = open({ series = series(120) })
    local node = screen.bot:find("#dashboard:chart")
    t.ok(node, "the chart has an id")
    t.contains(node.value, "last " .. string.format("%.1f", Feed.value(120)))
  end)

  t.test("the placeholder feed is a pure function of time, within its range", function()
    t.eq(Feed.value(42), Feed.value(42))
    for time = 0, 600, 7 do
      local v = Feed.value(time)
      t.ok(v >= 17 and v <= 23, "out of range at " .. time .. ": " .. v)
    end
  end)
end
