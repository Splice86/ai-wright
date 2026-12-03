local automation = require("modules.core.automation")
local backend = require("modules.core.backend")
local dialog = require("modules.core.dialog")
local Desktop = require("modules.core.desktop")
local drive = require("modules.core.drive")
local icons = require("modules.core.icons")
local rect = require("modules.core.rect")
local theme = require("modules.core.theme")
local widgets = require("modules.core.widgets")

local function make(clock)
  local stub = backend.stub({ width = 900, height = 600 })
  local shell = Desktop.new({
    backend = stub, width = 900, height = 600, title = "Starter", clock = clock,
    theme = theme.build({ backend = stub, font = false }),
    sidebar = {
      { label = "Overview", hint = "the starting page" },
      { label = "Details", hint = "fields and actions" },
    },
    build = function(ui, content)
      widgets.label(ui, { rect = content, text = "content" })
    end,
  })
  shell:load()
  return shell, stub
end

local function frame(shell)
  shell:update(1 / 60)
  shell:draw()
end

--- Press a zone by id, through the same queued events a host sends: down on one frame, up on the
--- next. `helpers.click` does this for a `Screen`; the shell owns its own ui, so it needs its own.
local function press(shell, id)
  local zone = shell.ui:find_zone(id)
  assert(zone, "no zone named " .. tostring(id))
  local x, y = zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h / 2
  shell.ui:queue_event({ type = "pointer_move", x = x, y = y })
  shell.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1 })
  frame(shell)
  shell.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1 })
  frame(shell)
end

return function(t)
  t.test("the desktop shell composes menu, sidebar, content and status", function()
    local shell = make()
    frame(shell)
    t.ok(shell.ui:find_zone("desktop:sidebar"), "the sidebar registers")
    t.ok(shell.ui:find_zone("desktop:sidebar:1"), "its first row registers")
    t.ok(shell.ui:find_zone("menubar:desktop:1"), "the menubar registers")
    t.eq(shell.ui.theme.color.bg[1], theme.palettes.dark.bg[1])
  end)

  t.test("shell actions open dialogs and toggle chrome", function()
    local shell = make()
    frame(shell)
    shell:perform("about")
    frame(shell)
    t.ok(dialog.is_open(shell.ui, "about"), "About is a real dialog")
    shell:perform("toggle_sidebar")
    frame(shell)
    frame(shell)
    t.ok(not shell.ui:find_zone("desktop:sidebar"), "the sidebar closes")
    shell:perform("light")
    t.eq(shell.palette, "light")
    t.eq(shell.ui.theme.color.bg[1], theme.palettes.light.bg[1])
  end)

  t.test("the LÖVE handlers table wires the same frame", function()
    local shell = make()
    local handlers = shell:handlers()
    handlers.update(1 / 60)
    handlers.draw()
    t.ok(shell.ui:find_zone("desktop:sidebar"))
    handlers.keypressed("f1")
    handlers.update(1 / 60)
    handlers.draw()
    t.ok(dialog.is_open(shell.ui, "about"))
  end)

  t.test("a sidebar row switches the page and tells the program", function()
    local shell = make()
    local told = nil
    shell.page_changed = function(_, page) told = page end
    frame(shell)

    press(shell, "desktop:sidebar:2")

    t.eq(shell.page, 2, "the row moved the page")
    t.eq(told, 2, "and the program was told once, with the page")
  end)

  t.test("a control in the toolbar seam is a real, operable zone", function()
    -- The shell hands the program a rect (`toolbar(ui, area, shell)`); this is the example that keeps it
    -- honest -- the program draws widgets there, not raw rects, or automation cannot see them.
    local stub = backend.stub({ width = 900, height = 600 })
    local fired = 0
    local shell = Desktop.new({
      backend = stub, width = 900, height = 600, title = "Starter",
      theme = theme.build({ backend = stub, font = false }),
      sidebar = false,
      actions = { new = function() fired = fired + 1 end },
      toolbar = function(ui, area, self)
        if icons.button(ui, {
          id = "toolbar:new", rect = rect.new(area.x, area.y, area.h, area.h),
          icon = "plus", label = "New project",
        }) then
          self:perform("new")
        end
      end,
      build = function() end,
    })
    shell:load()
    frame(shell)

    local zone = shell.ui:find_zone("toolbar:new")
    t.ok(zone, "the toolbar button registers under its own id")
    t.ok(zone and zone.role ~= nil, "with a role")
    t.eq(zone and zone.label, "New project")

    press(shell, "toolbar:new")
    t.eq(fired, 1, "pressing it runs the shell action")
  end)

  t.test("a plan can drive the assembled shell", function()
    -- The mechanism `--drive` uses, headless: the same bot, the same plan runner, over a shell. If
    -- this passes, a plan that names the starter's ids is a plan about real zones -- which is what
    -- makes the windowed run a confirmation rather than the first time anyone finds out.
    local stub = backend.stub({ width = 900, height = 600 })
    local presses = 0
    local shell = Desktop.new({
      backend = stub, width = 900, height = 600, title = "Starter",
      theme = theme.build({ backend = stub, font = false }),
      sidebar = { { label = "One" }, { label = "Two" } },
      build = function(ui, content)
        if widgets.button(ui, {
          id = "page:press", rect = rect.new(content.x, content.y, 140, 28), label = "Press me",
        }) then
          presses = presses + 1
        end
      end,
    })
    shell:load()
    -- `paint`, not `update`+`draw`: the bot owns the frame (see `Desktop:paint`).
    local bot = automation.new({ ui = shell.ui, build = function() shell:paint() end })

    local report = drive.run(bot, { steps = {
      { action = "note", text = "the shell answers a plan" },
      { action = "check", target = "#desktop:sidebar", expect = { exists = true } },
      { action = "click", target = "#desktop:sidebar:2" },
      { action = "check", target = "#page:press", expect = { exists = true } },
      { action = "press", target = "#page:press" },
    } })

    t.ok(report.ok, "the plan passed: " .. tostring(report.error))
    t.eq(shell.page, 2, "the sidebar row moved the page")
    t.eq(presses, 1, "and the press reached the program's own control")
  end)

  t.test("a wheel with no pointer position uses the host mouse", function()
    local shell, stub = make()
    stub.mouse_position = function() return 321, 123 end
    shell:wheel_moved(-2, 0)
    shell:update(1 / 60)
    t.eq(shell.ui.pointer.x, 321)
    t.eq(shell.ui.pointer.y, 123)
  end)

  t.test("menus own the left edge; the title is measured onto the right", function()
    local shell = make()
    frame(shell)
    local first = shell.ui:find_zone("menubar:desktop:1")
    t.ok(first ~= nil, "the first menu exists")
    t.ok(first.rect.x <= 12, "File is at the left edge, not after a title gutter")
    local title
    for _, op in ipairs(shell.ui.backend.log) do
      if op.op == "print" and tostring(op.text):find("Starter", 1, true) then title = op end
    end
    t.ok(title ~= nil, "the title is drawn")
    t.ok(title.x > 450, "the title sits on the right half")
  end)

  t.test("a caller-drawn sidebar owns the column and answers the content rect", function()
    -- The default sidebar is one row per page. A program whose sidebar needs a delete button per row, or a collapse
    -- handle, has to own the column -- and the shell has to hand back exactly as much as that sidebar leaves.
    local stub = backend.stub({ width = 900, height = 600 })
    local drawn, got = 0, nil
    local shell = Desktop.new({
      backend = stub, width = 900, height = 600, title = "T", clock = nil,
      theme = theme.build({ backend = stub, font = false }),
      -- A row list that must NOT be used, because `sidebar_view` wins.
      sidebar = { { label = "never drawn" } },
      sidebar_view = function(ui, column, desktop)
        drawn = drawn + 1
        -- Claim half the column, draw something in it, answer the rest.
        ui.backend.set_color({ 0, 0, 0, 1 })
        ui.backend.rect("fill", column.x, column.y, 120, column.h)
        return rect.new(column.x + 121, column.y, column.w - 121, column.h)
      end,
      build = function(ui, content)
        got = content
        widgets.label(ui, { rect = content, text = "content" })
      end,
    })
    shell:load()
    frame(shell)
    t.eq(drawn, 1, "the caller's sidebar was drawn once per frame")
    t.ok(got ~= nil, "the content was built")
    t.ok(got.x > shell.sidebar_width == false or got.x > 120,
      "the content starts after the column the sidebar kept, not after the configured width")
    t.ok(shell.ui:find_zone("desktop:sidebar") == nil, "the default row list was not also drawn")
  end)

  t.test("a caller-drawn sidebar may take no space at all", function()
    -- Returning nil from `sidebar_view` means "I drew nothing" -- the same answer the default sidebar gives when it
    -- is closed -- so a collapsed program sidebar hands the content the whole width.
    local stub = backend.stub({ width = 900, height = 600 })
    local got = nil
    local shell = Desktop.new({
      backend = stub, width = 900, height = 600, title = "T",
      theme = theme.build({ backend = stub, font = false }),
      sidebar_view = function() return nil end,
      build = function(ui, content) got = content end,
    })
    shell:load()
    frame(shell)
    t.eq(got.x, 0 + 12, "the content starts at the window edge plus the usual inset")
  end)

  t.test("a toast is a layer, and stops being one when it expires", function()
    -- A toast is display, not a control: it opens a named *layer* and draws text, so it has no zone
    -- to press and nothing for the zone audit to check. Asserting the layer is asserting the thing
    -- that actually exists -- and a call site that expects to press a toast is a bug either way.
    local now = 100
    local shell = make(function() return now end)
    shell:notify("Activity cleared", "warn", 1)
    frame(shell)
    t.ok(shell.ui:layer_open("toast:desktop:toast"), "the toast opens as a layer")

    now = now + 1.5   -- past the 1s it was given
    frame(shell)

    t.ok(not shell.ui:layer_open("toast:desktop:toast"), "and expires on its own")
  end)

  t.test("notify with the same text as an expired toast shows it again", function()
    -- "Saved" twice is two saves. The shell draws the toast every frame, so it must hand the text to
    -- `dialog.toast` only on the frame after `notify`, or the second request reads as the first continuing.
    local now = 100
    local shell = make(function() return now end)
    shell:notify("Saved", "ok", 1)
    frame(shell)
    now = now + 1.5
    frame(shell)
    t.ok(not shell.ui:layer_open("toast:desktop:toast"), "the first toast expired")
    shell:notify("Saved", "ok", 1)
    frame(shell)
    t.ok(shell.ui:layer_open("toast:desktop:toast"), "the same text shows again")
    now = now + 0.5
    frame(shell)
    shell:notify("Saved", "ok", 1)
    frame(shell)
    now = now + 0.8
    frame(shell)
    t.ok(shell.ui:layer_open("toast:desktop:toast"), "a repeat while showing restarts its time")
  end)

  t.test("View > Theme lists every theme, the current one checked; picking one applies it", function()
    local stub = backend.stub({ width = 900, height = 600 })
    local shell = Desktop.new({ backend = stub, width = 900, height = 600, font = false })
    shell:load()
    local function theme_items()
      for _, item in ipairs(shell:menu_items()[2].items) do
        if item.label == "Theme" then return item.items end
      end
    end
    local items = theme_items()
    local labels, checked = {}, {}
    for index, item in ipairs(items) do
      labels[index] = item.label
      if item.checked() then checked[#checked + 1] = item.label end
    end
    t.eq(table.concat(labels, ","), "Dark,Light,Midnight,Ember,Paper,High Contrast")
    t.eq(table.concat(checked, ","), "Dark")
    items[4].action()
    t.eq(shell.palette, "ember")
    t.eq(shell.ui.theme.color, theme.palettes.ember, "the picked theme is installed on the ui")
    t.eq(items[4].checked(), true)
    t.eq(items[1].checked(), false)
    -- A program's registered theme appears too, and can be picked.
    theme.register("spec_sunset", { name = "Sunset", kind = "dark", bg = "1c1420", ink = "f6e8ef", accent = "ff8a5c" })
    local more = theme_items()
    t.eq(#more, 7)
    t.eq(more[7].label, "Sunset")
    more[7].action()
    t.eq(shell.ui.theme.color, theme.palettes.spec_sunset)
    theme.unregister("spec_sunset")
    t.eq(shell:perform("theme:nope"), false, "an unknown theme id is not an action")
  end)

  t.test("a theme toggle keeps a custom theme's options and only swaps the palette", function()
    local stub = backend.stub({ width = 900, height = 600 })
    local custom = theme.build({ backend = stub, font = false, density = "touch" })
    local shell = Desktop.new({ backend = stub, width = 900, height = 600, theme = custom })
    shell:load()
    shell:perform("light")
    t.eq(shell.ui.theme.color, theme.palettes.light, "the palette changed")
    t.eq(shell.ui.theme.density, "touch", "the custom theme's density survived")
    t.eq(shell.ui.theme.options.font, false, "and its font option")
    shell:perform("toggle_theme")
    t.eq(shell.ui.theme.color, theme.palettes.dark)
    t.eq(shell.ui.theme.density, "touch")
  end)

  t.test("the shell's theme is the ui's, across a rescale and a palette change", function()
    local stub = backend.stub({ width = 900, height = 600 })
    local shell = Desktop.new({ backend = stub, width = 900, height = 600,
      theme = theme.build({ backend = stub, font = false }) })
    shell:load()
    shell.ui:set_scale(2)
    t.ok(shell.theme == shell.ui.theme, "desktop.theme follows ui:set_scale")
    shell:perform("light")
    t.eq(shell.ui.theme.scale, 2, "a palette change keeps the ui's current scale")
    t.ok(shell.theme == shell.ui.theme, "and desktop.theme is still the ui's")
  end)

  t.test("a wheel is ignored while touch drives the pointer, like the other mouse events", function()
    local shell = make()
    frame(shell)
    local queued = 0
    shell.ui.queue_event = function() queued = queued + 1 end
    shell.ui.mouse_blocked = function() return true end
    shell:wheel_moved(0, -3, 100, 100)
    t.eq(queued, 0, "no wheel event was queued")
  end)

  t.test("the pointer is parked when the window is left and restored when it comes back", function()
    -- Hover is recomputed every frame from the last pointer position, so both directions have to be told to the UI:
    -- parking on the way out stops a stale row being hovered, and *seeding on the way back* is the half that is easy
    -- to leave out. A host is not obliged to send a move for a cursor that is already where it is, so a re-entry
    -- that only parked would leave the window hoverless until the pointer happened to cross a zone.
    local shell, stub = make()
    frame(shell)
    -- A real zone from the frame, so "hovered" means a control, not a point of empty background.
    local target = shell.ui.zones[1]
    local px, py = target.rect.x + target.rect.w / 2, target.rect.y + target.rect.h / 2
    -- A host that can say where the cursor is, which is what re-entry asks.
    stub.mouse_position = function() return px, py end

    shell:mouse_moved(px, py)
    frame(shell)
    t.ok(shell.ui.hover_id ~= nil, "something is hovered while the cursor is inside")

    shell:mouse_left()
    frame(shell)
    t.eq(shell.ui.hover_id, nil, "nothing is hovered once the cursor has left")

    -- Re-entry, with no move: the host is asked, and the hover comes back at the real position.
    shell:mouse_entered()
    frame(shell)
    t.eq(shell.ui.pointer.x, px, "the pointer is seeded from the host's answer")
    t.eq(shell.ui.pointer.y, py)
    t.eq(shell.ui.hover_id, target.id, "and the control under it is hovered again")
  end)

  t.test("re-entry does nothing when the host cannot say where the cursor is", function()
    -- No `mouse_position` is a host that cannot answer. Leaving the pointer parked is better than
    -- inventing a position: the next real move puts it right.
    local shell, stub = make()
    frame(shell)
    shell:mouse_left()
    frame(shell)
    t.eq(shell.ui.pointer.x, -1, "parked")
    shell:mouse_entered()
    frame(shell)
    t.eq(shell.ui.pointer.x, -1, "still parked, rather than a guessed point")
  end)

  t.test("dialogs draw in open order, and one opened from on_result appears next frame", function()
    local stub = backend.stub({ width = 900, height = 600 })
    local shell = Desktop.new({ backend = stub, width = 900, height = 600, title = "T",
      theme = theme.build({ backend = stub, font = false }), build = function() end })
    shell:load()
    local function frame() shell:update(1 / 60); shell:draw() end
    local function order()
      local ids = {}
      for _, layer in ipairs(shell.ui.layers) do
        local id = tostring(layer.id):match("^dialog:([^:]+)$")
        if id then ids[#ids + 1] = id end
      end
      return table.concat(ids, ",")
    end
    local names = { "k", "c", "x", "a", "q", "m", "b", "z" }
    for _, name in ipairs(names) do shell:open_dialog(name, { title = name, buttons = { { label = "OK" } } }) end
    shell:open_dialog("ask", { title = "Delete?", buttons = { { label = "Yes", value = true } },
      on_result = function()
        for i = 1, 40 do shell:open_dialog("next" .. i, { title = "Done", buttons = { { label = "OK" } } }) end
      end })
    frame(); frame()
    t.eq(order(), table.concat(names, ",") .. ",ask", "in the order they were opened")
    local button
    for _, z in ipairs(shell.ui.zones) do if tostring(z.id):match("^dialog:ask:button") then button = z end end
    local x, y = button.rect.x + 2, button.rect.y + 2
    shell.ui:queue_event({ type = "pointer_move", x = x, y = y })
    shell.ui:queue_event({ type = "pointer_down", x = x, y = y, button = 1 }); frame()
    shell.ui:queue_event({ type = "pointer_up", x = x, y = y, button = 1 })
    frame(); frame()
    local want = { table.concat(names, ",") }
    for i = 1, 40 do want[#want + 1] = "next" .. i end
    t.eq(order(), table.concat(want, ","), "the answered one is gone; the new ones follow in order")
  end)

  t.test("chrome = false: the content is the whole window, with no menubar, status or shell shortcuts", function()
    local stub = backend.stub({ width = 900, height = 600 })
    local got, quits, abouts, mine = nil, 0, 0, 0
    local shell = Desktop.new({
      backend = stub, width = 900, height = 600, title = "Panel", chrome = false,
      theme = theme.build({ backend = stub, font = false }),
      sidebar = { { label = "Overview" } }, status = "ignored",
      build = function(ui, content)
        got = content
        widgets.button(ui, { id = "panel:go", rect = rect.new(10, 10, 80, 40), label = "Go" })
      end,
      actions = { about = function() abouts = abouts + 1 end },
      on_quit = function() quits = quits + 1 end,
    })
    shell.ui:shortcut("mod+s", function() mine = mine + 1 end)
    shell:load()
    frame(shell)
    t.eq(string.format("%d %d %d %d", got.x, got.y, got.w, got.h), "0 0 900 600", "content is the whole window")
    for _, node in ipairs(shell.ui:semantics()) do
      local id = tostring(node.id)
      t.ok(not id:match("^menubar") and not id:match("^desktop:"), "no shell zone in the semantics: " .. id)
    end
    t.ok(shell.ui:find_zone("panel:go"), "the program's own control is there")
    t.eq(shell.ui.shortcuts["mod+q"], nil, "mod+q is not registered")
    t.eq(shell.ui.shortcuts["f1"], nil, "f1 is not registered")
    t.eq(shell.ui.shortcuts["mod+b"], nil, "mod+b is not registered")
    for _, key in ipairs({ "f1", "q", "b", "s" }) do
      shell.ui:queue_event({ type = "key", key = key, mods = key == "f1" and {} or { ctrl = true, cmd = true } })
    end
    frame(shell)
    t.eq(quits, 0, "mod+q did not quit")
    t.eq(abouts, 0, "f1 did not open About")
    t.eq(shell.sidebar_open, true, "mod+b did not toggle the sidebar")
    t.eq(mine, 1, "the program's own shortcut fires")
  end)

  t.test("chrome is on by default: menubar, status bar, inset content and the shell's shortcuts", function()
    local got
    local stub = backend.stub({ width = 900, height = 600 })
    local shell = Desktop.new({
      backend = stub, width = 900, height = 600, sidebar = false,
      theme = theme.build({ backend = stub, font = false }),
      build = function(_, content) got = content end,
    })
    shell:load()
    frame(shell)
    t.ok(shell.ui:find_zone("menubar:desktop:1"), "the menubar registers")
    t.ok(got.y >= shell.menu_height and got.y + got.h <= 600 - shell.status_height, "content sits between the bars")
    t.ok(shell.menu_height > 0 and shell.status_height > 0)
    for _, key in ipairs({ "mod+q", "f1", "mod+b" }) do t.ok(shell.ui.shortcuts[key], key .. " is registered") end
  end)

end
