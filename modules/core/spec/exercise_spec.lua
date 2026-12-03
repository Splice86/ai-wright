-- Testkit.exercise's own checks, each on a tiny screen built to trip it (and one that does not).
local Testkit = require("modules.core.dev.testkit")
local widgets = require("modules.core.widgets")
local rect = require("modules.core.rect")

local function ids(list)
  local out = {}
  for _, item in ipairs(list) do out[#out + 1] = tostring(item.id) end
  table.sort(out)
  return table.concat(out, ",")
end

return function(t)
  t.test("a press that changes nothing is reported dead; one that changes the program is not", function()
    local screen = Testkit.screen(function(ui, program)
      widgets.button(ui, { id = "noop", rect = rect.new(10, 10, 100, 30), label = "Nothing" })
      if widgets.button(ui, { id = "count", rect = rect.new(10, 50, 100, 30), label = "Count" }) then
        program.count = (program.count or 0) + 1
      end
      program.on = widgets.checkbox(ui, { id = "on", rect = rect.new(10, 90, 100, 30), label = "On", value = program.on })
    end, { program = {} })
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.eq(ids(result.dead), "noop")
    t.eq(result.dead[1].label, "Nothing")
  end)

  t.test("dead = fail turns a dead control into a failure that names it", function()
    local screen = Testkit.screen(function(ui)
      widgets.button(ui, { id = "noop", rect = rect.new(10, 10, 100, 30), label = "Nothing" })
    end)
    local result = Testkit.exercise(screen, { dead = "fail" })
    t.ok(not result.ok, "a dead button passed")
    t.contains(result.message, "#noop")
    t.contains(result.message, "changed nothing")
    local skipped = Testkit.exercise(Testkit.screen(function(ui)
      widgets.button(ui, { id = "noop", rect = rect.new(10, 10, 100, 30), label = "Nothing" })
    end), { dead = "fail", skip = function(node) return node.id == "noop" end })
    t.ok(skipped.ok, skipped.message)
  end)

  t.test("a press that only changes a label, or opens a layer, is alive", function()
    local screen = Testkit.screen(function(ui, program)
      if widgets.button(ui, { id = "rename", rect = rect.new(10, 10, 100, 30), label = program.label or "A" }) then
        program.label = (program.label == "B") and "A" or "B"
      end
    end, { program = {} })
    t.eq(#Testkit.exercise(screen).dead, 0)

    -- A radio's choice is its `selected`, which the semantic tree carries: choosing one is a change.
    local radios = Testkit.screen(function(ui)
      local choice = ui:state("choice")
      choice.value = widgets.radio(ui, { id = "pick", rect = rect.new(10, 10, 200, 80), value = choice.value or 1,
        options = { { value = 1, label = "One" }, { value = 2, label = "Two" } } })
    end)
    local picked = Testkit.exercise(radios)
    t.eq(#picked.dead, 0, "dead: " .. ids(picked.dead))

    local open = false
    local layered = Testkit.screen(function(ui)
      if widgets.button(ui, { id = "open", rect = rect.new(10, 10, 100, 30), label = "Open" }) then open = true end
      if open then
        ui:begin_layer({ id = "pop", rect = rect.new(10, 50, 200, 100), capture = true,
          dismiss = function() open = false end })
        if widgets.button(ui, { id = "pop:close", rect = rect.new(20, 60, 90, 30), label = "Close", closes = true }) then
          open = false
        end
        ui:end_layer()
      end
    end)
    local result = Testkit.exercise(layered)
    t.ok(result.ok, result.message)
    t.eq(#result.dead, 0, "dead: " .. ids(result.dead))
  end)

  t.test("Tab from no focus reaches every focusable control; what it misses is listed", function()
    local function three(ui)
      for index = 1, 3 do
        widgets.button(ui, { id = "b" .. index, rect = rect.new(10, index * 40, 100, 30), label = "B" .. index })
      end
    end
    local all = Testkit.exercise(Testkit.screen(three))
    t.ok(all.ok, all.message)
    t.eq(#all.unreachable, 0, "unreachable: " .. ids(all.unreachable))
    local short = Testkit.exercise(Testkit.screen(three), { tab_limit = 1 })
    t.eq(ids(short.unreachable), "b2,b3")
  end)

  local function dialog_screen(opts)
    local state = { open = false }
    return Testkit.screen(function(ui)
      if widgets.button(ui, { id = "under", rect = rect.new(10, 10, 100, 30), label = "Open" }) then state.open = true end
      if state.open then
        ui:begin_layer({ id = "box", rect = rect.new(10, 50, 300, 100), capture = true,
          dismiss = opts.dismiss and function() state.open = false end or nil })
        widgets.button(ui, { id = "box:a", rect = rect.new(20, 60, 90, 30), label = "A" })
        widgets.button(ui, { id = "box:b", rect = rect.new(120, 60, 90, 30), label = "B" })
        ui:end_layer()
        -- A bug to find: focus is pulled back to the control under the dialog.
        if opts.steal and ui.focus == "box:b" then ui:focus_on("under") end
      end
    end)
  end

  t.test("Escape must close an open dialog; Tab must stay inside it", function()
    local fine = Testkit.exercise(dialog_screen({ dismiss = true }))
    t.ok(fine.ok, fine.message)

    local stuck = Testkit.exercise(dialog_screen({}))
    t.ok(not stuck.ok, "a dialog Escape cannot close passed")
    t.contains(stuck.message, "key escape")
    t.contains(stuck.message, "#box")
    t.contains(stuck.message, "still open")
    local skipped = Testkit.exercise(dialog_screen({}), { skip = function(node) return node.id ~= "under" end })
    t.ok(skipped.ok, "a layer whose controls are all skipped need not close: " .. tostring(skipped.message))

    local behind = Testkit.exercise(dialog_screen({ dismiss = true, steal = true }))
    t.ok(not behind.ok, "focus behind the dialog passed")
    t.contains(behind.message, "#under")
    t.contains(behind.message, "behind the open layer box")
  end)

  t.test("Tab inside a popup deferred to the end of the frame stays in the popup, not the panel at its depth", function()
    local screen = Testkit.screen(function(ui)
      ui:begin_layer({ id = "panel", rect = rect.new(0, 0, 400, 300), capture = false })
      widgets.button(ui, { id = "panel:a", rect = rect.new(10, 10, 100, 30), label = "A" })
      ui:end_layer()
      ui:defer(function()
        ui:begin_layer({ id = "pop", rect = rect.new(200, 100, 150, 100), capture = true, dismiss = function() end })
        widgets.button(ui, { id = "pop:x", rect = rect.new(210, 110, 100, 30), label = "X" })
        ui:end_layer()
      end)
    end)
    screen.frame(2)
    t.eq(table.concat(screen.ui:focus_order(), ","), "pop:x")
  end)

  local function kinds(result)
    local out = {}
    for _, fault in ipairs(result.layout) do out[#out + 1] = fault.kind .. ":" .. tostring(fault.id) end
    table.sort(out)
    return table.concat(out, ",")
  end

  t.test("layout: partial overlap, outside the window or the layer, too small and cut short are reported", function()
    local screen = Testkit.screen(function(ui)
      widgets.button(ui, { id = "a", rect = rect.new(10, 10, 100, 30), label = "A" })
      widgets.button(ui, { id = "b", rect = rect.new(60, 20, 100, 30), label = "B" })         -- covers part of a
      widgets.button(ui, { id = "edge", rect = rect.new(900, 10, 100, 30), label = "Edge" })  -- past 960
      widgets.button(ui, { id = "tiny", rect = rect.new(10, 100, 16, 16), label = "" })
      widgets.button(ui, { id = "long", rect = rect.new(10, 150, 60, 30), label = "A label far too long" })
      ui:begin_layer({ id = "pop", rect = rect.new(300, 300, 100, 100), capture = false })
      widgets.button(ui, { id = "spill", rect = rect.new(350, 300, 100, 30), label = "Spill" })
      ui:end_layer()
    end)
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.eq(kinds(result), "outside:edge,outside:spill,overlap:a,small:tiny,truncated:long")
    for _, fault in ipairs(result.layout) do
      if fault.kind == "overlap" then t.eq(fault.other, "b") end
      if fault.kind == "outside" and fault.id == "spill" then t.contains(fault.message, "outside its layer pop") end
    end
    t.ok(screen.bot:find("#long").truncated, "the semantic tree says the label is cut short")
    t.eq(screen.bot:find("#a").truncated, nil)
  end)

  t.test("layout: a control inside another (a tab in its strip, a row in its list) is a part, not an overlap", function()
    local screen = Testkit.screen(function(ui)
      local state = ui:state("tabs")
      state.index = widgets.tabs(ui, { id = "strip", rect = rect.new(10, 10, 300, 30), index = state.index,
        items = { "One", "Two", "Three" } })
      local box = rect.new(10, 60, 300, 120)
      ui:zone({ id = "box", rect = box, role = "list", focusable = true, label = "box" })
      widgets.button(ui, { id = "box:item", rect = rect.new(20, 70, 100, 30), label = "Item" })
      -- Side by side, sharing an edge, is not an overlap either.
      widgets.button(ui, { id = "left", rect = rect.new(10, 200, 100, 30), label = "L" })
      widgets.button(ui, { id = "right", rect = rect.new(110, 200, 100, 30), label = "R" })
    end)
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.eq(kinds(result), "")
  end)

  t.test("layout = fail fails on the first fault and names the control", function()
    local screen = Testkit.screen(function(ui)
      widgets.button(ui, { id = "long", rect = rect.new(10, 10, 60, 30), label = "A label far too long" })
    end)
    local result = Testkit.exercise(screen, { layout = "fail" })
    t.ok(not result.ok, "a cut-short label passed")
    t.contains(result.message, "#long")
    t.contains(result.message, "cut short")
  end)

  t.test("the touch density raises the minimum target to a finger's", function()
    local theme = require("modules.core.theme")
    local stub = require("modules.core.backend").stub({})
    t.eq(theme.build({ backend = stub, font = false }).min_target, 24)
    t.eq(theme.build({ backend = stub, font = false, scale = 2 }).min_target, 48)
    t.eq(theme.build({ backend = stub, font = false, density = "touch" }).min_target, 44)
  end)

  t.test("every widget that ellipsizes its label marks the zone truncated, and only then", function()
    local list = require("modules.core.list")
    local tabbar = require("modules.core.tabbar")
    local long = "A label much too long to fit"
    local function draw(ui, w)
      widgets.button(ui, { id = "button", rect = rect.new(0, 0, w, 30), label = long })
      widgets.checkbox(ui, { id = "check", rect = rect.new(0, 40, w, 30), label = long })
      widgets.toggle(ui, { id = "switch", rect = rect.new(0, 80, w, 30), label = long })
      widgets.radio(ui, { id = "radio", rect = rect.new(0, 120, w, 30), value = 1, options = { { value = 1, label = long } } })
      widgets.tabs(ui, { id = "tabs", rect = rect.new(0, 160, w, 30), items = { long } })
      list.widget(ui, { id = "rows", rect = rect.new(0, 200, w, 60), items = { long }, row_height = 20 })
      tabbar.widget(ui, { id = "docs", rect = rect.new(0, 270, w, 30), tabs = { { id = "one", label = long } }, index = 1 })
    end
    local wanted = { "button", "check", "switch", "radio:1", "tabs:1", "rows:1" }
    local narrow = Testkit.screen(function(ui) draw(ui, 80) end)
    narrow.frame(2)
    local wide = Testkit.screen(function(ui) draw(ui, 600) end)
    wide.frame(2)
    for _, id in ipairs(wanted) do
      t.ok(narrow.bot:find("#" .. id).truncated, id .. " is cut short at 80 px but does not say so")
      t.eq(wide.bot:find("#" .. id).truncated, nil, id .. " fits at 600 px")
    end
    local function tab_of(screen)
      for _, node in ipairs(screen.bot:nodes()) do
        if node.role == "tab" and node.id ~= "tabs:1" then return node end
      end
    end
    t.ok(tab_of(narrow).truncated, "a tab bar's tab is cut short at 80 px but does not say so")
    t.eq(tab_of(wide).truncated, nil)
  end)

  t.test("every registered shortcut is pressed, a failing one is named, and skip_shortcut leaves one alone", function()
    local function make(action)
      return Testkit.screen(function(ui, program)
        if not program.registered then
          program.registered = true
          ui:shortcut("mod+k", function() action(program) end)
        end
        widgets.button(ui, { id = "b", rect = rect.new(10, 10, 100, 30), label = "B" })
      end, { program = {} })
    end
    local screen = make(function(program) program.k = (program.k or 0) + 1 end)
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.eq(result.shortcuts, 2, "once a pass")
    t.eq(screen.program.k, 2)

    local broken = Testkit.exercise(make(function() error("boom") end))
    t.ok(not broken.ok, "a shortcut that raises passed")
    t.contains(broken.message, "#shortcut:mod+k")
    t.contains(broken.message, "boom")

    local left = Testkit.exercise(make(function() error("boom") end), { skip_shortcut = function(binding) return binding == "mod+k" end })
    t.ok(left.ok, left.message)
    t.eq(left.shortcuts, 0)
    local by_node = Testkit.exercise(make(function() error("boom") end), { skip = function(node) return node.role == "shortcut" end })
    t.ok(by_node.ok, by_node.message)
  end)

  t.test("a zone that offers a context menu is right-clicked, and its menu is pressed through", function()
    local menu = require("modules.core.menu")
    local screen = Testkit.screen(function(ui, program)
      local area = rect.new(10, 10, 300, 200)
      ui:zone({ id = "canvas", rect = area, role = "canvas", label = "canvas" })
      if ui:right_clicked("canvas") then
        program.opened = (program.opened or 0) + 1
        menu.open_context(ui, "canvas", 50, 50, {
          { label = "Clear", action = function() program.cleared = true end },
        })
      end
      menu.context(ui, "canvas")
    end, { program = {} })
    screen.frame(1)
    t.ok(screen.bot:find("#canvas").context_menu, "asking right_clicked declares a context menu")
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.ok((screen.program.opened or 0) >= 1, "the canvas was never right-clicked")
    t.ok(screen.program.cleared, "the context menu's item was never pressed")

    local broken = Testkit.exercise(Testkit.screen(function(ui)
      ui:zone({ id = "canvas", rect = rect.new(10, 10, 300, 200), role = "canvas", label = "canvas", context_menu = true })
      if ui:clicked("canvas", 2) then error("no menu here") end
    end))
    t.ok(not broken.ok, "a context click that raises passed")
    t.contains(broken.message, "context on canvas")
    t.contains(broken.message, "no menu here")
  end)

  t.test("a draggable zone is dragged a short way, and a drag that raises names the control", function()
    local function make(on_drag)
      return Testkit.screen(function(ui, program)
        ui:zone({ id = "handle", rect = rect.new(100, 100, 40, 40), role = "button", label = "Handle",
          draggable = true, focusable = true })
        if ui:is_dragging("handle") then
          local dx, dy = ui:drag_delta()
          if dx ~= 0 or dy ~= 0 then on_drag(program, dx, dy) end
        end
      end, { program = {} })
    end
    local screen = make(function(program, dx, dy) program.moved = { dx, dy } end)
    local result = Testkit.exercise(screen)
    t.ok(result.ok, result.message)
    t.ok(screen.program.moved, "the handle was never dragged")
    t.ok(screen.program.moved[1] > 0 and screen.program.moved[1] <= screen.ui.theme.space.xl, "a short way right")

    -- A drag that only moves the thing dragged (a divider, a window) is not dead: for a drag,
    -- where a control is counts as a change.
    local divider = Testkit.exercise(Testkit.screen(function(ui)
      local state = ui:state("divider")
      state.x = state.x or 100
      ui:zone({ id = "divider", rect = rect.new(state.x, 0, 8, 200), role = "separator", label = "Divider",
        draggable = true, focusable = true })
      if ui:is_dragging("divider") then state.x = state.x + (ui:drag_delta()) end
    end))
    t.ok(divider.ok, divider.message)
    t.eq(#divider.dead, 0, "dead: " .. ids(divider.dead))

    local broken = Testkit.exercise(make(function() error("dropped it") end))
    t.ok(not broken.ok)
    t.contains(broken.message, "drag on button")
    t.contains(broken.message, "#handle")
  end)

  t.test("variants: a small window, scale 2 and every palette, each a fresh screen, the first failure named", function()
    local seen = {}
    local report = Testkit.variants(function(variant)
      seen[#seen + 1] = variant
      return Testkit.screen(function(ui)
        -- Fine everywhere but in a narrow window, where this button is broken.
        if widgets.button(ui, { id = "go", rect = rect.new(10, 10, 100, 30), label = "Go" }) and ui:root().w < 700 then
          error("too narrow")
        end
      end, { width = variant.width, height = variant.height, scale = variant.scale, palette = variant.palette })
    end, { width = 800, height = 500, exercise = { rounds = 1 } })
    local names = {}
    for _, variant in ipairs(report.variants) do names[#names + 1] = variant.name end
    local ids = {}
    for id in pairs(require("modules.core.theme").palettes) do ids[#ids + 1] = id end
    table.sort(ids)
    t.eq(table.concat(names, ","), "small,scale 2,palette " .. table.concat(ids, ",palette "))
    t.eq(#seen, 2 + #ids, "a fresh screen for each")
    t.eq(seen[1].width, 640)
    t.eq(seen[2].width, 1600, "scale 2 is the same layout on a display twice as dense")
    t.eq(seen[2].scale, 2)
    t.eq(seen[4].palette, ids[2])
    t.ok(not report.ok, "the narrow failure passed")
    t.contains(report.message, "[small]")
    t.contains(report.message, "too narrow")
    t.ok(not report.variants[1].result.ok)
    for index = 2, #seen do t.ok(report.variants[index].result.ok, report.variants[index].name) end
  end)
end
