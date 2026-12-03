-- Pointer routing between the UI and the world under it: `ui:wants_pointer`,
-- `ui:unclaimed_pointer`, press/release ownership, and right/middle button tracking.

local helpers = require("modules.core.spec.helpers")
local rect = require("modules.core.rect")
local automation = require("modules.core.automation")

-- A HUD: a button at the top left, a scroll area beside it, the world everywhere else.
local function hud(ui, program)
  ui:zone({ id = "btn", rect = rect.new(10, 10, 100, 30), role = "button", label = "Go" })
  ui:zone({ id = "pane", rect = rect.new(200, 10, 100, 100), scrollable = true })
  if program.backdrop then ui:zone({ id = "hud", rect = rect.new(400, 400, 200, 100) }) end
  if program.modal then
    ui:begin_layer({ id = "dlg", rect = rect.new(300, 300, 100, 100), capture = true,
      dismiss = function() program.dismissed = (program.dismissed or 0) + 1; program.modal = false end })
    ui:zone({ id = "ok", rect = rect.new(310, 310, 40, 20), role = "button" })
    ui:end_layer()
  end
  program.seen = program.seen or {}
  for _, event in ipairs(ui:unclaimed_pointer()) do program.seen[#program.seen + 1] = event end
end

local function kinds(list)
  local out = {}
  for _, event in ipairs(list) do out[#out + 1] = event.type .. ":" .. tostring(event.button) end
  return table.concat(out, ",")
end

return function(t)
  t.test("wants_pointer is true over a zone and false over the world", function()
    local s = helpers.screen(hud):frame()
    local wants, id = s.ui:wants_pointer(20, 20)
    t.ok(wants, "over the button")
    t.eq(id, "btn")
    t.ok(not s.ui:wants_pointer(600, 300), "empty space is the world")
  end)

  t.test("wants_pointer answers from the frame on screen, inside a frame too", function()
    local s = helpers.screen(function(ui, program)
      program.inside = ui:wants_pointer(20, 20)
      hud(ui, program)
    end):frame(2)
    t.ok(s.program.inside, "the first zone drawn this frame is not yet the question")
    -- Between frames the zones just drawn are what is on screen.
    t.ok(s.ui:wants_pointer(20, 20))
  end)

  t.test("a capturing layer wants the whole pointer", function()
    local s = helpers.screen(hud, { program = { modal = true } }):frame()
    t.ok(s.ui:wants_pointer(700, 500), "outside the dialog is still the dialog's")
    local wants, id = s.ui:wants_pointer(320, 315)
    t.ok(wants)
    t.eq(id, "ok")
  end)

  t.test("a decorative backdrop blocks only when it registers a zone", function()
    local s = helpers.screen(hud):frame()
    t.ok(not s.ui:wants_pointer(450, 450), "a panel without a zone lets the click through")
    s.program.backdrop = true
    s:frame()
    t.ok(s.ui:wants_pointer(450, 450), "a backdrop zone blocks")
  end)

  t.test("a world press and release are passed on, a UI one is not", function()
    local s = helpers.screen(hud):frame()
    s:click_at(600, 300)
    t.eq(kinds(s.program.seen), "pointer_down:1,pointer_up:1")
    t.eq(s.program.seen[1].x, 600)
    t.eq(s.program.seen[1].clicks, 1)
    s.program.seen = {}
    s:click("btn")
    t.eq(#s.program.seen, 0, "the button took both")
  end)

  t.test("a press the UI took also takes its release, wherever it lands", function()
    local s = helpers.screen(hud):frame()
    local x, y = s:center("btn")
    s:move(x, y):down(x, y):frame()
    s:move(600, 300):up(600, 300):frame()
    t.eq(#s.program.seen, 0, "the release over the world belongs to the button's press")
  end)

  t.test("a world press keeps its release when it ends over the UI", function()
    local s = helpers.screen(hud):frame()
    s:move(600, 300):down(600, 300):frame()
    local x, y = s:center("btn")
    s:move(x, y):up(x, y):frame()
    t.eq(kinds(s.program.seen), "pointer_down:1,pointer_up:1")
    t.ok(not s.ui:clicked("btn"), "and the button is not clicked by it")
  end)

  t.test("a click that dismisses a layer is not passed to the world", function()
    local s = helpers.screen(hud, { program = { modal = true } }):frame()
    s:click_at(700, 500)
    t.eq(s.program.dismissed, 1)
    t.eq(#s.program.seen, 0, "neither the press nor its release")
    s:click_at(700, 500)
    t.eq(kinds(s.program.seen), "pointer_down:1,pointer_up:1", "with the layer gone it is the world's")
  end)

  t.test("right and middle presses route the same way", function()
    local s = helpers.screen(hud):frame()
    s:click_at(600, 300, 2)
    s:click_at(600, 300, 3)
    t.eq(kinds(s.program.seen), "pointer_down:2,pointer_up:2,pointer_down:3,pointer_up:3")
    s.program.seen = {}
    s:click("btn", { button = 2 })
    t.eq(#s.program.seen, 0)
  end)

  t.test("the wheel over any zone is the UI's, over the world it is passed on", function()
    local s = helpers.screen(hud):frame()
    s:move(20, 20):wheel(-1)
    t.eq(#s.program.seen, 0, "a non-scrollable zone still blocks the wheel")
    s:move(600, 300):wheel(-2)
    t.eq(kinds(s.program.seen), "wheel:nil")
    t.eq(s.program.seen[1].dy, -2)
  end)

  t.test("unclaimed events last one frame", function()
    local s = helpers.screen(hud):frame()
    s:move(600, 300):down(600, 300):frame()
    t.eq(#s.ui:unclaimed_pointer(), 1)
    s:frame()
    t.eq(#s.ui:unclaimed_pointer(), 0)
  end)

  t.test("focus loss cancels a held world press", function()
    local s = helpers.screen(hud):frame()
    s:move(600, 300):down(600, 300):frame()
    s.ui:queue_event({ type = "focus_lost" })
    s:frame()
    t.eq(kinds(s.program.seen), "pointer_down:1,pointer_cancel:1")
  end)

  t.test("a touch that pans over the world still ends with a release", function()
    local s = helpers.screen(hud):frame()
    s:touch("touch_down", 1, 600, 300):frame()
    s:touch("touch_move", 1, 650, 300):frame()
    s:touch("touch_up", 1, 650, 300):frame()
    t.eq(kinds(s.program.seen), "pointer_down:1,pointer_up:1")
  end)

  t.test("clicked and released take a button; right_clicked is unchanged", function()
    local s = helpers.screen(function(ui, program)
      hud(ui, program)
      if ui:right_clicked("btn") then program.rc = (program.rc or 0) + 1 end
      if ui:clicked("btn", 2) then program.r = (program.r or 0) + 1 end
      if ui:released("btn", 3) then program.m = (program.m or 0) + 1 end
      if ui:clicked("btn") then program.l = (program.l or 0) + 1 end
    end):frame()
    s:click("btn", { button = 2, hold = true })
    t.eq(s.program.rc, 1, "right_clicked fires on the press")
    t.eq(s.program.r, nil, "clicked(id, 2) waits for the release")
    local x, y = s:center("btn")
    s:up(x, y, 2):frame()
    t.eq(s.program.r, 1)
    s:click("btn", { button = 3 })
    t.eq(s.program.m, 1)
    t.eq(s.program.l, nil, "no other button is a left click")
    s:click("btn")
    t.eq(s.program.l, 1)
  end)

  t.test("a right press released off its zone is not a click", function()
    local s = helpers.screen(function(ui, program)
      hud(ui, program)
      if ui:clicked("btn", 2) then program.r = true end
    end):frame()
    local x, y = s:center("btn")
    s:move(x, y):down(x, y, 2):frame()
    s:move(600, 300):up(600, 300, 2):frame()
    t.eq(s.program.r, nil)
    t.eq(#s.program.seen, 0, "and the release is still the UI's")
  end)

  t.test("middle drag on any zone reports its delta while held", function()
    local s = helpers.screen(function(ui, program)
      hud(ui, program)
      program.active = ui:is_active("pane", 3)
      program.dragging = ui:is_dragging("pane", 3)
      program.dx, program.dy = ui:drag_delta(3)
      program.left_dx = ui:drag_delta()
    end):frame()
    s:move(220, 30):down(220, 30, 3):frame()
    t.ok(s.program.active)
    s:move(250, 20):frame()
    t.eq(s.program.dx, 30)
    t.eq(s.program.dy, -10)
    t.ok(s.program.dragging)
    t.eq(s.program.left_dx, 0, "the left button's drag is separate")
    s:up(250, 20, 3):frame()
    t.ok(not s.program.active)
    t.eq(s.program.dx, 0)
  end)

  t.test("a right release does not end a left drag", function()
    local s = helpers.screen(function(ui, program)
      ui:zone({ id = "handle", rect = rect.new(0, 0, 50, 50), draggable = true })
      program.dragging = ui:is_dragging("handle")
    end):frame()
    s:move(10, 10):down(10, 10):frame()
    s:down(10, 10, 2):up(10, 10, 2):frame()
    t.ok(s.program.dragging)
  end)

  t.test("the bot can right-click a point and middle-drag", function()
    local program = {}
    local s = helpers.screen(hud, { program = program })
    local bot = automation.new({ ui = s.ui, build = function(ui) hud(ui, program) end })
    bot:click_at(600, 300, { button = 2 })
    t.eq(kinds(program.seen), "pointer_down:2,pointer_up:2")
    program.seen = {}
    bot:drag({ x = 600, y = 300 }, { x = 640, y = 330 }, { button = 3 })
    t.eq(kinds(program.seen), "pointer_down:3,pointer_up:3")
    t.eq(program.seen[2].x, 640)
  end)
end
