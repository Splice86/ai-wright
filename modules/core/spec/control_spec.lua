local helpers = require("modules.core.spec.helpers")
local Control = require("modules.core.control")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

local function build(ui, program)
  if widgets.button(ui, { id = "go", label = "Go", rect = rect.new(20, 20, 100, 30) }) then
    program.clicked = true
  end
end

return function(t)
  t.test("locked mode drops human events and accepts agent events", function()
    local program = {}
    local screen = helpers.screen(build, { program = program })
    local control = Control.new({ ui = screen.ui, mode = "locked" }):install()
    screen:frame()
    screen:click("go")
    t.eq(program.clicked, nil, "the human click was blocked")
    t.ok(control.blocked > 0)

    local x, y = screen:center("go")
    screen.ui:queue_event({ type = "pointer_move", x = x, y = y, source = "agent" })
    screen.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1, source = "agent" })
    screen:frame()
    screen.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1, source = "agent" })
    screen:frame()
    t.eq(program.clicked, true, "the agent click was accepted")
  end)

  t.test("warn mode allows human input and reports the warning", function()
    local program = {}
    local screen = helpers.screen(build, { program = program })
    local control = Control.new({ ui = screen.ui, mode = "warn" }):install()
    screen:frame()
    screen:click("go")
    t.eq(program.clicked, true)
    t.ok(control.warned > 0)
  end)

  t.test("mode changes notify the host and gameinput", function()
    local changed = nil
    local enabled = nil
    local gameinput = { set_enabled = function(_, on) enabled = on end }
    local screen = helpers.screen(build)
    local control = Control.new({ ui = screen.ui, gameinput = gameinput,
      on_change = function(mode) changed = mode end }):install()
    t.eq(enabled, false)
    control:unlock()
    t.eq(changed, "off")
    t.eq(enabled, true)
  end)
end
