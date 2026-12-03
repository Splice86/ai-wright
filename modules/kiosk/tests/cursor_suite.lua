-- The cursor on a touch panel, and which display the window fills.
local Cursor = require("modules.kiosk.cursor")
local Window = require("modules.kiosk.window")

local DISPLAYS = {
  { index = 1, name = "eDP-1", width = 1280, height = 800 },
  { index = 2, name = "HDMI-A-1", width = 1920, height = 1080 },
}

return function(t)
  t.test("auto starts hidden: a panel is touch-only until a mouse proves otherwise", function()
    local cursor = Cursor.new()
    t.eq(cursor:visible(), false)
  end)

  t.test("a real mouse that travels shows it; a touch hides it again", function()
    local cursor = Cursor.new({ show_after = 8 })
    local visible, changed = cursor:mouse(3, 0)
    t.eq(visible, false); t.eq(changed, false, "one small synthetic move is not a mouse")
    visible, changed = cursor:mouse(3, 4)
    t.eq(visible, true); t.eq(changed, true)
    visible, changed = cursor:mouse(50, 0)
    t.eq(changed, false)
    visible, changed = cursor:touch()
    t.eq(visible, false); t.eq(changed, true)
    t.eq(select(1, cursor:mouse(4, 0)), false, "the travel counts again from the touch")
  end)

  t.test("a real mouse click shows it at once", function()
    local cursor = Cursor.new()
    t.eq(select(1, cursor:click()), true)
  end)

  t.test("hide and show never change", function()
    local hide, show = Cursor.new({ mode = "hide" }), Cursor.new({ mode = "show" })
    hide:mouse(100, 100); hide:click()
    show:touch()
    t.eq(hide:visible(), false)
    t.eq(show:visible(), true)
    t.eq(pcall(Cursor.new, { mode = "blink" }), false)
  end)

  t.test("auto can start shown", function()
    t.eq(Cursor.new({ start = "shown" }):visible(), true)
  end)

  t.test("a display by index, desktop full screen by default", function()
    local plan = Window.plan({ display = 2 }, DISPLAYS)
    t.eq(plan.width, 1920); t.eq(plan.height, 1080)
    t.eq(plan.flags.display, 2)
    t.eq(plan.flags.fullscreen, true); t.eq(plan.flags.fullscreentype, "desktop")
    t.eq(plan.fallback, false)
  end)

  t.test("a display by name: exact, then a case-insensitive part of it", function()
    t.eq(Window.plan({ display = "HDMI-A-1" }, DISPLAYS).display.index, 2)
    t.eq(Window.plan({ display = "hdmi" }, DISPLAYS).display.index, 2)
    t.eq(Window.plan({ display = "edp" }, DISPLAYS).display.name, "eDP-1")
  end)

  t.test("a missing display falls back to 1 and says so", function()
    local plan = Window.plan({ display = "DP-9" }, DISPLAYS)
    t.eq(plan.display.index, 1)
    t.eq(plan.fallback, true)
    t.contains(plan.why, "DP-9")
    t.eq(Window.plan({ display = 5 }, DISPLAYS).fallback, true)
    t.eq(Window.plan({}, {}), nil, "no display at all is nil")
  end)

  t.test("exclusive and windowed, and extra flags", function()
    local plan = Window.plan({ fullscreen = "exclusive", flags = { msaa = 4 } }, DISPLAYS)
    t.eq(plan.flags.fullscreentype, "exclusive"); t.eq(plan.flags.msaa, 4)
    t.eq(Window.plan({ fullscreen = false }, DISPLAYS).flags.fullscreen, false)
  end)

  t.test("open reads the displays from the window module and calls setMode with the plan", function()
    local calls = {}
    local win = {
      getDisplayCount = function() return 2 end,
      getDisplayName = function(i) return DISPLAYS[i].name end,
      getDesktopDimensions = function(i) return DISPLAYS[i].width, DISPLAYS[i].height end,
      setMode = function(w, h, flags) calls[#calls + 1] = { w, h, flags }; return true end,
    }
    local ok, plan = Window.open({ display = "HDMI" }, win)
    t.eq(ok, true)
    t.eq(#calls, 1)
    t.eq(calls[1][1], 1920); t.eq(calls[1][3].display, 2)
    t.eq(plan.display.name, "HDMI-A-1")
  end)
end
