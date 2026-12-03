-- Continuous redraw is an opt-in. These specs hold both halves of that sentence: nothing asks, nothing
-- draws; something asks, it draws exactly as long as it keeps asking.
local backend = require("modules.core.backend")
local Desktop = require("modules.core.desktop")
local helpers = require("modules.core.spec.helpers")
local log = require("modules.core.log")
local theme = require("modules.core.theme")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

local function make_desktop(opts)
  local stub = backend.stub({ width = 900, height = 600 })
  local shell = Desktop.new({
    backend = stub, width = 900, height = 600, title = "T", continuous = opts and opts.continuous,
    theme = theme.build({ backend = stub, font = false }),
    sidebar = { { label = "One" } },
    build = function(ui, content) widgets.label(ui, { rect = content, text = "content" }) end,
  })
  shell:load()
  return shell
end

return function(t)
  t.test("an idle window asks for nothing: no frame is wanted, and no one is awake", function()
    local s = helpers.screen(function(ui)
      widgets.button(ui, { id = "ok", rect = rect.new(0, 0, 80, 30), label = "OK" })
    end)
    s:frame(5)
    t.eq(s.ui:needs_frame(), false, "nothing asked, so nothing is due")
    t.eq(#s.ui:awake_reasons(), 0)
  end)

  t.test("a continuous element keeps frames coming for as long as it asks, and no longer", function()
    local program = { animating = true }
    local s = helpers.screen(function(ui, a)
      if a.animating then ui:continuous("spinner") end
    end, { program = program })
    s:frame()
    t.eq(s.ui:needs_frame(), true, "asked: the loop must draw again")
    s:frame(3)
    t.eq(s.ui:needs_frame(), true, "still asking, every frame")
    t.eq(s.ui:awake_reasons()[1], "spinner")
    program.animating = false
    s:frame()
    t.eq(s.ui:needs_frame(), false, "stopped asking: it went back to sleep by itself")
    t.eq(#s.ui:awake_reasons(), 0)
  end)

  t.test("an element that is no longer drawn stops asking with no one turning it off", function()
    local program = { page = 1 }
    local s = helpers.screen(function(ui, a)
      if a.page == 1 then ui:continuous("video") end
    end, { program = program })
    s:frame(2)
    t.eq(s.ui:needs_frame(), true)
    program.page = 2
    s:frame()
    t.eq(s.ui:needs_frame(), false)
  end)

  t.test("a paced element is due after its interval, not on every wake", function()
    local now = 0
    local s = helpers.screen(function(ui) ui:continuous("video", 30) end, { clock = function() return now end })
    s:frame()
    t.eq(s.ui:needs_frame(now), false, "not yet: 30 fps is a frame every 33ms")
    t.eq(s.ui:needs_frame(now + 0.020), false)
    t.eq(s.ui:needs_frame(now + 0.040), true, "due")
    t.eq(s.ui:awake_reasons()[1], "video")
  end)

  t.test("the reasons are sorted, and a reason is required", function()
    local s = helpers.screen(function(ui)
      ui:continuous("b")
      ui:continuous("a", 60)
    end)
    s:frame()
    t.eq(table.concat(s.ui:awake_reasons(), ","), "a,b")
    local ok, why = pcall(s.ui.continuous, s.ui)
    t.eq(ok, false)
    t.contains(why, "needs a reason")
  end)

  t.test("starting and stopping are logged once each, not on every frame", function()
    local lines = {}
    log.configure({ level = "debug", write = function(line) lines[#lines + 1] = line end, stderr = false })
    local program = { on = true }
    local s = helpers.screen(function(ui, a) if a.on then ui:continuous("canvas") end end, { program = program })
    s:frame(10)
    program.on = false
    s:frame(3)
    log.configure({})
    local starts, stops = 0, 0
    for _, line in ipairs(lines) do
      if line:find('"event":"redraw"', 1, true) and line:find('"state":"on"', 1, true) then starts = starts + 1 end
      if line:find('"event":"redraw"', 1, true) and line:find('"state":"off"', 1, true) then stops = stops + 1 end
    end
    t.eq(starts, 1, "ten frames, one 'on'")
    t.eq(stops, 1)
  end)

  t.test("the accessibility snapshot says why a window is awake, and omits it when idle", function()
    local last = nil
    local program = { on = true }
    local s = helpers.screen(function(ui, a) if a.on then ui:continuous("canvas") end end, { program = program })
    local a11y = require("modules.core.a11y")
    local bridge = a11y.install(s.ui, { publish = function(_, _, extra) last = extra end })
    s:frame()
    t.eq(last.awake[1], "canvas")
    program.on = false
    s:frame()
    t.eq(last, nil, "idle: no awake field at all")
    bridge.close()
  end)

  t.test("a Desktop is idle by default, and continuous only when asked", function()
    local idle = make_desktop()
    for _ = 1, 6 do idle:update(1 / 60) idle:draw() end
    t.eq(idle:needs_frame(idle.ui:now()), false, "the default: an idle program does no drawing")

    local live = make_desktop({ continuous = true })
    for _ = 1, 6 do live:update(1 / 60) live:draw() end
    t.eq(live:needs_frame(live.ui:now()), true)
    t.eq(live.ui:awake_reasons()[1], "desktop")

    live:set_continuous(false)
    for _ = 1, 3 do live:update(1 / 60) live:draw() end
    t.eq(live:needs_frame(live.ui:now()), false, "and it can be turned off again")
  end)
end
