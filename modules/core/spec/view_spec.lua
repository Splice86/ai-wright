-- A view must report and exit. It must never wait.
local view = require("modules.core.view")

return function(t)
  t.test("the report names the failure, the remedy, and why it matters", function()
    local text = view.report("main.lua:12: attempt to index a nil value")
    t.eq(text:find("view failed:", 1, true) ~= nil, true)
    t.eq(text:find("main.lua:12", 1, true) ~= nil, true)
    t.eq(text:find("remedy:", 1, true) ~= nil, true)
    t.eq(text:find("hangs", 1, true) ~= nil, true)
  end)

  t.test("a nil message still produces a sentence", function()
    t.eq(view.report(nil):find("unknown failure", 1, true) ~= nil, true)
  end)

  t.test("install replaces love.errorhandler with one of ours", function()
    -- The default opens a window and waits for a keypress. Ours prints to stderr and exits 70.
    local before = love.errorhandler
    local installed = view.install()
    t.eq(type(installed), "function")
    t.eq(love.errorhandler ~= before, true)
  end)

  t.test("option reads the value after a flag; the last one wins; a flag with no value is nil", function()
    t.eq(view.option({ "--page", "3" }, "--page"), "3")
    t.eq(view.option({ "--page", "3", "--page", "5" }, "--page"), "5")
    t.eq(view.option({ "--page" }, "--page"), nil)
    t.eq(view.option({ "--other", "x" }, "--page"), nil)
    t.eq(view.option(nil, "--page"), nil)
  end)

  t.test("args answers the flags every view shares", function()
    local args = view.args({ "--shot", "/tmp/a.png", "--drive", "p.json", "--connect", "/tmp/s",
      "--size", "640x480", "--snapshot", "s.json" })
    t.eq(args.shot, "/tmp/a.png")
    t.eq(args.drive, "p.json")
    t.eq(args.socket, "/tmp/s")
    t.eq(args.snapshot, "s.json")
    t.eq(args.size[1], 640)
    t.eq(args.size[2], 480)
    local bare = view.args({}, { snapshot = "d.json" })
    t.eq(bare.snapshot, "d.json", "the caller's default")
    t.eq(bare.shot, nil)
    t.eq(view.args({ "--size", "big" }).size, nil, "a malformed size is ignored, not guessed")
  end)

  t.test("escape does not quit the view unless it asks to: dialogs close on it first", function()
    local saved = { keypressed = love.keypressed, quit = love.event.quit }
    local quits, queued = 0, {}
    love.event.quit = function() quits = quits + 1 end
    local fake_ui = {
      queue_event = function(_, event) queued[#queued + 1] = event end,
      mouse_blocked = function() return false end,
      pointer = { x = 0, y = 0 },
    }
    local fake_backend = { pointer_event = function() return {} end }

    view.bind_input(function() return fake_ui end, fake_backend, {})
    love.keypressed("escape", "escape", false)
    t.eq(quits, 0, "the default leaves Escape to the toolkit")
    t.eq(#queued, 1, "and the event reaches the Ui, which closes the top dialog")

    view.bind_input(function() return fake_ui end, fake_backend, { escape_quits = true })
    love.keypressed("escape", "escape", false)
    t.eq(quits, 1, "a view that wants Escape to quit can say so")

    love.keypressed = saved.keypressed
    love.event.quit = saved.quit
  end)
end
