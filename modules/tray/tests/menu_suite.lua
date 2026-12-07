-- modules.tray.helpers.menu: the Linux helper's commands and menu as data, and the copy of the
-- helper that a program inside a .love archive runs.
local Menu = require("modules.tray.helpers.menu")
local Protocol = require("modules.tray.protocol")
local Host = require("modules.tray.host")

return function(t)
  local function model_with(items)
    local model = Menu.model("notes")
    local out = Menu.command(model, Protocol.command("menu", { items = items }))
    return model, out
  end

  t.test("arguments", function()
    local a = Menu.parse_args({})
    t.eq(a.id, "ai-wright"); t.eq(a.probe, false)
    t.eq(Menu.parse_args({ "--id", "notes", "--probe" }).id, "notes")
    t.eq(Menu.parse_args({ "--id" }), nil)
    t.eq(Menu.parse_args({ "--other" }), nil)
  end)

  t.test("set, menu, show, hide and quit change the model and are confirmed", function()
    local model = Menu.model("notes")
    t.eq(model.title, "notes"); t.eq(model.icon, "application-x-executable")
    local out = Menu.command(model, Protocol.command("set", { icon = "mail", tooltip = "3 unread" }))
    t.eq(out.changed, "set"); t.eq(out.event.cmd, "set")
    t.eq(model.icon, "mail"); t.eq(model.tooltip, "3 unread"); t.eq(model.title, "notes")
    Menu.command(model, '{"cmd":"set","icon":5,"title":null}')
    t.eq(model.icon, "mail")
    local _, applied = model_with({ { id = "a" }, { separator = true } })
    t.eq(applied.changed, "menu"); t.eq(applied.event.items, 2)
    t.eq(Menu.command(model, '{"cmd":"menu","items":[]}').event.items, 0)
    t.eq(Menu.command(model, '{"cmd":"hide"}').changed, "visible"); t.eq(model.visible, false)
    t.eq(Menu.command(model, '{"cmd":"show"}').event.cmd, "show"); t.eq(model.visible, true)
    t.eq(Menu.command(model, '{"cmd":"quit"}').quit, true)
  end)

  t.test("bad lines and bad menus are error events and change nothing", function()
    local model = model_with({ { id = "keep" } })
    local cases = {
      { "nonsense", "bad command line" }, { "[1]", "bad command line" }, { "{}", "bad command line" },
      { '{"cmd":5}', "bad command line" }, { "{\"cmd\":\"set\",\"title\":\"\255\"}", "bad command line" },
      { '{"cmd":"explode"}', "unknown command: explode" },
      { '{"cmd":"menu"}', "menu failed: menu items must be a list" },
      { '{"cmd":"menu","items":{}}', "must be a list" },
      { '{"cmd":"menu","items":[1]}', "a menu item must be an object" },
      { '{"cmd":"menu","items":[null]}', "a menu item must be an object" },
      { '{"cmd":"menu","items":[{"label":"x"}]}', "a menu item needs an id" },
      { '{"cmd":"menu","items":[{"id":""}]}', "a menu item needs an id" },
      { '{"cmd":"set","title":"\\ud800"}', "set failed" },
      { '{"cmd":"menu","items":[{"id":"a\\u0000b"}]}', "menu failed" },
    }
    for _, case in ipairs(cases) do
      local out = Menu.command(model, case[1])
      t.eq(out.event.event, "error", case[1])
      t.contains(out.event.message, case[2])
      t.eq(out.changed, nil)
    end
    t.eq(#model.items, 1); t.eq(model.title, "notes")
  end)

  t.test("menu properties and clicks", function()
    local model = model_with({ { id = "open", label = "Open" }, { separator = true },
      { id = "mute", label = "Mute", checked = true }, { id = "off", enabled = false, checked = false } })
    t.eq(Menu.properties(model, 0)["children-display"][2], "submenu")
    t.eq(Menu.properties(model, 1).label[2], "Open"); t.eq(Menu.properties(model, 1)["toggle-type"], nil)
    t.eq(Menu.properties(model, 2).type[2], "separator")
    t.eq(Menu.properties(model, 3)["toggle-state"][2], 1)
    t.eq(Menu.properties(model, 4)["toggle-state"][2], 0); t.eq(Menu.properties(model, 4).enabled[2], false)
    t.eq(Menu.properties(model, 5), nil); t.eq(Menu.properties(model, -1), nil)
    local known, event = Menu.clicked(model, 1, "clicked")
    t.eq(known, true); t.eq(event.id, "open")
    for _, case in ipairs({ { 1, "hovered" }, { 2, "clicked" }, { 4, "clicked" } }) do
      known, event = Menu.clicked(model, case[1], case[2])
      t.eq(known, true); t.eq(event, nil)
    end
    t.eq(Menu.clicked(model, 0, "clicked"), false); t.eq(Menu.clicked(model, 9, "clicked"), false)
  end)

  t.test("the icon: a theme name, or a file as base name and theme path", function()
    local name, dir, path = Menu.icon("mail-unread")
    t.eq(name, "mail-unread"); t.eq(dir, ""); t.eq(path, nil)
    name, dir, path = Menu.icon("/a/b/note.icon.png")
    t.eq(name, "note.icon"); t.eq(dir, "/a/b"); t.eq(path, "/a/b/note.icon.png")
    name, dir = Menu.icon("/.hidden")
    t.eq(name, ".hidden"); t.eq(dir, "/")
  end)

  t.test("the platform's helper is the running LÖVE and the helper directory", function()
    if jit.os ~= "Linux" then t.skip("the Linux helper") end
    local argv = assert(Host.default_argv("linux"))
    t.eq(argv[1], love.filesystem.getExecutablePath())
    t.eq(argv[2], love.filesystem.getRealDirectory("main.lua") .. "/modules/tray/helpers/linux")
    t.eq(select(1, Host.default_argv("windows")), nil)
  end)

  t.test("inside a .love archive the helper is copied out whole, and the copy runs", function()
    if jit.os ~= "Linux" then t.skip("the Linux helper") end
    local fs = love.filesystem
    local real = fs.getRealDirectory
    local dir = assert(Host.private_dir())
    fs.getRealDirectory = function() return "/nonexistent/program.love" end   -- as inside an archive
    local ok, argv, why = pcall(Host.default_argv, "linux", dir)
    fs.getRealDirectory = real
    t.ok(ok, tostring(argv)); t.ok(argv, tostring(why))
    t.eq(argv[2], dir .. "/helper")
    -- The probe loads every module the helper has: one missing from HELPERS.files fails here.
    -- (With or without a tray on this machine, it answers.)
    local probe = Host.probe({ argv[1], argv[2], "--probe" }, dir)
    Host.remove_dir(dir)
    t.ok(probe.ok or tostring(probe.reason):match("bus") or tostring(probe.reason):match("Watcher")
      or tostring(probe.reason):match("library"), "the copy answered the probe: " .. tostring(probe.reason))
  end)
end
