-- The screen, tested with no window. Testkit.screen draws modules/program/ui.lua on the headless
-- backend and returns a bot, so this runs on a worker thread beside the rules suite.
-- What it proves: the controls exist, can be named, and change the state they should.
-- What it cannot prove: how the frame looks. That is what a screenshot is for.
local Testkit = require("modules.core.dev.testkit")
local View = require("modules.program.ui")

local function open(program)
  local screen = Testkit.screen(function(ui, state) View.draw(ui, ui:root(), state) end, {
    program = program or { value = 3, flag = true, name = "commander", row = 1 },
  })
  return screen.frame()
end

return function(t)
  t.test("nothing on the screen can crash it: every action on every control", function()
    local result = Testkit.exercise(open())
    t.ok(result.ok, result.message)
    t.eq(result.unnamed, 0, "a control without an id cannot be driven or tested")
  end)

  t.test("every control can be found by id", function()
    local screen = open()
    for _, id in ipairs({ "#dev:minus", "#dev:plus", "#dev:toggle", "#dev:theme", "#dev:name", "#dev:rows" }) do
      t.ok(screen.bot:find(id), "missing " .. id)
    end
  end)

  t.test("plus and minus go through the rules and stop at the limits", function()
    local screen = open({ value = 9, flag = true, name = "", row = 1 })
    screen.bot:click("#dev:plus")
    t.eq(screen.program.value, 10)
    screen.bot:click("#dev:plus")
    t.eq(screen.program.value, 10, "clamped at the top")
    screen.bot:click("#dev:minus")
    t.eq(screen.program.value, 9)
  end)

  t.test("the flag button says what the flag is", function()
    local screen = open()
    t.ok(screen.bot:check("#dev:toggle", { label = "FLAG ON" }))
    screen.bot:click("#dev:toggle")
    t.eq(screen.program.flag, false)
    screen.frame()
    t.ok(screen.bot:check("#dev:toggle", { label = "FLAG OFF" }))
  end)

  t.test("typing lands in the name field and in the state", function()
    local screen = open({ value = 3, flag = true, name = "", row = 1 })
    screen.bot:click("#dev:name")
    screen.bot:type("Ada")
    t.eq(screen.program.name, "Ada")
    t.ok(screen.bot:check("#dev:name", { value = "Ada" }))
  end)
end
