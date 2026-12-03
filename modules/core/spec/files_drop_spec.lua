-- Files dropped on the window from outside (LÖVE's filedropped / directorydropped).
local helpers = require("modules.core.spec.helpers")
local automation = require("modules.core.automation")
local Desktop = require("modules.core.desktop")
local rect = require("modules.core.rect")

local DROP = rect.new(10, 10, 200, 100)

local function build(ui, program)
  ui:zone({ id = "inbox", rect = DROP, role = "group", label = "Drop files", accepts_files = true })
  ui:zone({ id = "plain", rect = rect.new(300, 10, 100, 100), role = "group", label = "Plain" })
  program.got = ui:files_dropped("inbox") or program.got
  if #ui:unclaimed_files() > 0 then program.unclaimed = ui:unclaimed_files() end
  if program.modal then
    ui:begin_layer({ id = "modal", rect = ui:root(), modal = true })
    ui:zone({ id = "modal:body", rect = rect.new(0, 0, 900, 600) })
    ui:end_layer()
  end
end

local function drop(s, path, directory, x, y)
  s.ui:queue_event({ type = "file_drop", path = path, directory = directory, x = x or 50, y = y or 50 })
end

return function(t)
  t.test("a file dropped on an accepting zone is that zone's, this frame only", function()
    local s = helpers.screen(build)
    s:frame()
    drop(s, "/home/me/a.png", false)
    s:frame()
    t.eq(#s.program.got, 1)
    t.eq(s.program.got[1].path, "/home/me/a.png")
    t.eq(s.program.got[1].directory, false)
    s:frame()
    t.eq(s.ui:files_dropped("inbox"), nil, "gone the next frame")
  end)

  t.test("two files in one frame arrive as one list, in order", function()
    local s = helpers.screen(build)
    s:frame()
    drop(s, "/a.txt", false)
    drop(s, "/b.txt", false)
    s:frame()
    t.eq(#s.program.got, 2)
    t.eq(s.program.got[1].path, "/a.txt")
    t.eq(s.program.got[2].path, "/b.txt")
  end)

  t.test("a directory says so", function()
    local s = helpers.screen(build)
    s:frame()
    drop(s, "/home/me/photos", true)
    s:frame()
    t.eq(s.program.got[1].path, "/home/me/photos")
    t.eq(s.program.got[1].directory, true)
  end)

  t.test("a drop under a modal layer is refused, and is not the world's either", function()
    local s = helpers.screen(build, { program = { modal = true } })
    s:frame()
    drop(s, "/a.txt", false)
    s:frame()
    t.eq(s.program.got, nil)
    t.eq(s.program.unclaimed, nil)
  end)

  t.test("a drop where no zone accepts files is unclaimed, with its point", function()
    local s = helpers.screen(build)
    s:frame()
    drop(s, "/x.txt", false, 350, 50)   -- over a zone that does not accept files
    drop(s, "/y.txt", false, 600, 400)  -- over nothing
    s:frame()
    t.eq(s.program.got, nil)
    t.eq(#s.program.unclaimed, 2)
    t.eq(s.program.unclaimed[1].path, "/x.txt")
    t.eq(s.program.unclaimed[2].x, 600)
  end)

  t.test("semantics name a drop target", function()
    local s = helpers.screen(build)
    s:frame(2)
    local found = automation.find_in(s.ui:semantics(), { accepts_files = true })
    t.eq(found and found.id, "inbox")
  end)

  t.test("the bot drops files and a directory on a zone, as the agent", function()
    local program = {}
    local s = helpers.screen(build, { program = program })
    local sources = {}
    local queue = s.ui.queue_event
    s.ui.queue_event = function(ui, event)
      sources[#sources + 1] = event.source
      return queue(ui, event)
    end
    local bot = automation.new({ ui = s.ui, build = function(ui) build(ui, program) end })
    bot:drop_files({ accepts_files = true }, { "/a.txt", { path = "/dir", directory = true } })
    t.eq(#program.got, 2)
    t.eq(program.got[1].path, "/a.txt")
    t.eq(program.got[2].directory, true)
    t.eq(sources[1], "agent")
    t.eq(bot.trace[#bot.trace].action, "drop_files")
  end)

  t.test("the desktop host turns a LÖVE File into its OS path, at the pointer", function()
    local s = helpers.screen(build)
    local backend = { mouse_position = function() return 40, 40 end }
    local shell = setmetatable({ ui = s.ui, backend = backend }, { __index = Desktop })
    local handlers = shell:handlers()
    local file = { getFilename = function() return "/home/me/song.ogg" end }
    s:frame()
    handlers.filedropped(file)
    handlers.directorydropped("/home/me/music")
    s:frame()
    t.eq(s.program.got[1].path, "/home/me/song.ogg")
    t.eq(type(s.program.got[1].path), "string")
    t.eq(s.program.got[2].path, "/home/me/music")
    t.eq(s.program.got[2].directory, true)
  end)
end
