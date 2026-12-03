local helpers = require("modules.core.spec.helpers")
local filedialog = require("modules.core.filedialog")
local rect = require("modules.core.rect")

local function make(program)
  local s = helpers.screen(function(ui, a)
    local result = filedialog.draw(ui, "open")
    if result then a.result = result end
  end, { program = program })
  s.backend.list_directory = function(path)
    if path == "/root" then
      return { path = "/root", dirs = { "docs", "zed" }, files = { "b.lua", "a.txt", "c.md" } }
    end
    if path == "/root/docs" then
      return { path = "/root/docs", dirs = {}, files = { "x.lua" } }
    end
    return nil
  end
  return s
end

return function(t)
  t.test("the file list is framed", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root", mode = "open" })
    s:frame()
    local zone = s:zone("fd:open:list")
    t.ok(zone ~= nil)
    local framed = false
    for _, op in ipairs(s.backend.log) do
      if op.op == "rect" and op.mode == "line"
        and math.abs(op.x - (zone.rect.x + 0.5)) < 0.01
        and math.abs(op.y - (zone.rect.y + 0.5)) < 0.01
        and math.abs(op.w - (zone.rect.w - 1)) < 0.01
        and math.abs(op.h - (zone.rect.h - 1)) < 0.01 then
        framed = true
      end
    end
    t.ok(framed, "the list has a border")
  end)

  t.test("opening lists folders and the filtered files", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", {
      path = "/root", mode = "open",
      filter = function(name) return name:match("%.lua$") ~= nil end,
    })
    s:frame()
    t.ok(s:zone("fd:open:list:1") ~= nil)
    for index = 1, 3 do
      local zone = s:zone("fd:open:list:" .. index)
      t.ok(zone ~= nil, "row " .. index)
    end
    t.ok(s:zone("fd:open:list:4") == nil, "a.txt is filtered out")
    -- docs, zed, b.lua (a.txt and c.md are filtered out)
    t.eq(s.ui:state("filedialog:open").path, "/root")
    t.eq(s.ui:state("filedialog:open").entries[3].name, "b.lua")
  end)

  t.test("choosing a file returns its absolute path", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", {
      path = "/root", mode = "open",
      filter = function(name) return name:match("%.lua$") ~= nil end,
    })
    s:frame()
    s:click("fd:open:list:3")
    s:click("fd:open:ok")
    t.ok(program.result ~= nil)
    t.eq(program.result.cancelled, false)
    t.eq(program.result.path, "/root/b.lua")
  end)

  t.test("a double click enters a folder", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root", mode = "open" })
    s:frame()
    s:click("fd:open:list:1")
    s:click("fd:open:list:1")
    t.eq(s.ui:state("filedialog:open").path, "/root/docs")
    t.ok(s:zone("fd:open:list:1") ~= nil)
    t.eq(s.ui:state("filedialog:open").entries[1].name, "x.lua")
  end)

  t.test("a single click after navigating does not drill again", function()
    local program = {}
    local s = make(program)
    s.backend.list_directory = function(path)
      if path == "/root" then return { path = "/root", dirs = { "a", "b" }, files = {} } end
      if path == "/root/a" then return { path = "/root/a", dirs = { "x", "y" }, files = {} } end
      if path == "/root/a/x" then return { path = "/root/a/x", dirs = {}, files = {} } end
      return nil
    end
    filedialog.open(s.ui, "open", { path = "/root", mode = "open" })
    s:frame()
    s:click("fd:open:list:1")
    s:click("fd:open:list:1")
    t.eq(s.ui:state("filedialog:open").path, "/root/a")
    s:click("fd:open:list:1")
    t.eq(s.ui:state("filedialog:open").path, "/root/a",
      "the click after navigation must select, not enter x")
  end)

  t.test("the up button goes to the parent", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root/docs", mode = "open" })
    s:frame()
    s:click("fd:open:up")
    t.eq(s.ui:state("filedialog:open").path, "/root")
  end)

  t.test("save mode types a name and returns it", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root", mode = "save" })
    s:frame()
    s:click("fd:open:name")
    s:type("new.lua")
    s:click("fd:open:ok")
    t.ok(program.result ~= nil)
    t.eq(program.result.path, "/root/new.lua")
  end)

  t.test("directory mode returns the folder", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root/docs", mode = "directory" })
    s:frame()
    s:click("fd:open:ok")
    t.eq(program.result.path, "/root/docs")
  end)

  t.test("cancel and escape both cancel", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root", mode = "open" })
    s:frame()
    t.eq(s:zone("fd:open:cancel").closes, true, "Cancel says it closes, so an exerciser holds it to that")
    s:click("fd:open:cancel")
    t.eq(program.result.cancelled, true)

    program.result = nil
    filedialog.open(s.ui, "open", { path = "/root", mode = "open" })
    s:frame()
    s:key("esc")
    t.eq(program.result.cancelled, true)
  end)

  t.test("a native dialog is used when asked, and falls back otherwise", function()
    local program = {}
    local s = make(program)
    s.backend.native_file_dialog = function(opts)
      return opts.mode == "save" and "/tmp/native.txt" or "/tmp/native.lua"
    end
    filedialog.open(s.ui, "open", { path = "/root", mode = "open", native = true })
    s:frame()
    t.eq(program.result.cancelled, false)
    t.eq(program.result.path, "/tmp/native.lua")
    t.ok(not filedialog.is_open(s.ui, "open"))
    s.backend.native_file_dialog = function() return nil end
    filedialog.open(s.ui, "open", { path = "/root", mode = "open", native = true })
    s:frame()
    t.eq(program.result.cancelled, true)
  end)

  t.test("a folder the host cannot read says so", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/nope", mode = "open" })
    s:frame()
    t.eq(s.ui:state("filedialog:open").error, "Cannot read /nope")
  end)

  t.test("an action row gets the folder and can refresh the listing", function()
    local program = {}
    local dirs = { "docs" }
    local s = helpers.screen(function(ui, a)
      local result = filedialog.draw(ui, "open")
      if result then a.result = result end
    end, { program = program })
    s.backend.list_directory = function(path)
      if path ~= "/root" then return nil end
      local copy = {}
      for index, name in ipairs(dirs) do copy[index] = name end
      return { path = "/root", dirs = copy, files = {} }
    end
    filedialog.open(s.ui, "open", {
      path = "/root", mode = "directory",
      actions = { { id = "new", label = "New folder", run = function(ctx)
        program.seen = ctx
        dirs[#dirs + 1] = "fresh"
        filedialog.refresh(s.ui, "open")
      end } },
    })
    s:frame()
    s:click("fd:open:action:new")
    t.eq(program.seen.path, "/root")
    t.eq(s.ui:state("filedialog:open").entries[2].name, "fresh")
  end)

  t.test("the OK button can be hidden, leaving cancel and the actions", function()
    local program = {}
    local s = make(program)
    filedialog.open(s.ui, "open", { path = "/root", mode = "directory", ok = false })
    s:frame()
    t.ok(s:zone("fd:open:ok") == nil, "no OK button is drawn")
    t.ok(s:zone("fd:open:cancel") ~= nil, "Cancel remains")
    s:click("fd:open:cancel")
    t.eq(program.result.cancelled, true)
  end)

  t.test("entering a folder starts the new list at the top", function()
    local program = {}
    local s = helpers.screen(function(ui, a)
      local result = filedialog.draw(ui, "open")
      if result then a.result = result end
    end, { program = program })
    s.backend.list_directory = function(path)
      local dirs = {}
      for i = 1, 40 do dirs[i] = string.format("folder-%02d", i) end
      return { path = path, dirs = dirs, files = {} }
    end
    filedialog.open(s.ui, "open", { path = "/root", mode = "directory" })
    s:frame()

    local function offset()
      local st = s.ui:state("fd:open:list")
      return st and st.scroll and st.scroll.offset or 0
    end

    -- Scroll away from the top and let the smooth scroll settle.
    local list = s:zone("fd:open:list")
    s:move(list.rect.x + list.rect.w / 2, list.rect.y + list.rect.h / 2)
    s:wheel(-200)
    s:frame(60)
    t.ok(offset() > 0, "the list is scrolled away from the top")

    -- Enter the last visible folder: a fully-visible row does not move when selected, so the
    -- double-click lands on the row it was aimed at. Zero-padded names sort in order, so the
    -- 40th row is folder-40.
    local last = nil
    for i = 1, 40 do if s:zone("fd:open:list:" .. i) then last = i end end
    t.ok(last ~= nil and last > 1, "a scrolled list shows a row past the first")
    s:click("fd:open:list:" .. last)
    s:click("fd:open:list:" .. last)
    t.eq(s.ui:state("filedialog:open").path, "/root/folder-40")
    t.eq(offset(), 0, "the folder you enter starts at the top")
  end)

  t.test("the parent folder button and the rows are targets at scale 2", function()
    local s = helpers.screen(function(ui) filedialog.draw(ui, "open") end, { scale = 2, width = 1800, height = 1200 })
    s.backend.list_directory = function(path) return { path = path, dirs = { "docs" }, files = { "a.lua" } } end
    filedialog.open(s.ui, "open", { path = "/root", mode = "open" })
    s:frame(2)
    local minimum = s.ui.theme.min_target
    for _, id in ipairs({ "fd:open:up", "fd:open:list:1", "fd:open:list:2" }) do
      local r = s:zone(id).rect
      t.ok(r.w >= minimum and r.h >= minimum, id .. " is " .. r.w .. "x" .. r.h)
    end
  end)
end
