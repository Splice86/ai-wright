-- The kiosk screen with no window, at touch density: Testkit.screen draws modules/program/ui.lua headless.
local Testkit = require("modules.core.dev.testkit")
local rect = require("modules.core.rect")
local theme = require("modules.core.theme")
local View = require("modules.program.ui")

local function open(program, width, height)
  local screen = Testkit.screen(function(ui, state) View.draw(ui, ui:root(), state) end,
    { program = program or { presses = 0 }, width = width, height = height })
  screen.ui.theme = theme.build({ backend = screen.backend, font = false, density = "touch" })
  return screen.frame()
end

return function(t)
  t.test("nothing on the screen can crash it, by mouse or by finger", function()
    for _, touch in ipairs({ false, true }) do
      local result = Testkit.exercise(open(), { touch = touch })
      t.ok(result.ok, result.message)
      t.eq(result.unnamed, 0, "a control without an id cannot be driven or tested")
    end
  end)

  t.test("a tap on the button counts, and the count says so", function()
    local screen = open()
    t.ok(screen.bot:check("#kiosk:count", { value = "Pressed 0 times" }))
    screen.bot:tap("#kiosk:button")
    t.eq(screen.program.presses, 1)
    screen.frame()
    t.ok(screen.bot:check("#kiosk:count", { value = "Pressed 1 time" }))
  end)

  t.test("the button is finger-sized and the admin corner is free, on a small and a large panel", function()
    for _, size in ipairs({ { 800, 480 }, { 1920, 1080 } }) do
      local screen = open(nil, size[1], size[2])
      local corner = rect.new(0, 0, View.CORNER, View.CORNER)
      for _, zone in ipairs(screen.ui.zones) do
        t.ok(not rect.overlaps(zone.rect, corner), zone.id .. " is in the admin corner at " .. size[1] .. "x" .. size[2])
      end
      local button = screen.ui:find_zone("kiosk:button").rect
      t.ok(button.w >= screen.ui.theme.target and button.h >= screen.ui.theme.target, "smaller than a finger")
    end
  end)
end
