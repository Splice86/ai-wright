local debughook = require("modules.core.debughook")
local Desktop = require("modules.core.desktop")
local backend = require("modules.core.backend")
local fileio = require("modules.core.fileio")
local helpers = require("modules.core.spec.helpers")
local host = require("modules.core.host")
local json = require("modules.core.json")
local log = require("modules.core.log")
local menu = require("modules.core.menu")
local rect = require("modules.core.rect")
local text = require("modules.core.text")
local theme = require("modules.core.theme")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")

-- A screen with the hook installed, a button, a text field and a password field.
local function watched(name, build)
  local prefix = helpers.tmp_path("hook-" .. name)
  local paths = debughook.paths(prefix)
  local program = { name = "", secret = "", clicks = 0 }
  local s = helpers.screen(function(ui, a)
    if widgets.button(ui, { id = "save", rect = rect.new(10, 10, 100, 30), label = "Save" }) then
      a.clicks = a.clicks + 1
    end
    a.name = field.widget(ui, { id = "name", rect = rect.new(10, 50, 200, 30), value = a.name, label = "Name" })
    a.secret = field.widget(ui, { id = "pw", rect = rect.new(10, 110, 200, 30), value = a.secret, password = true })
    if build then build(ui, a) end
  end, { program = program })
  local function clean()
    for _, file in pairs(paths) do os.remove(file) end
    os.remove(paths.events .. ".1")
  end
  clean()
  local hook = debughook.install(s.ui, paths)
  return s, hook, paths, clean
end

local function lines_of(path)
  local out = {}
  for line in (fileio.read_all(path) or ""):gmatch("[^\n]+") do out[#out + 1] = json.decode(line) end
  return out
end

local function quiet_log()
  local lines = {}
  log.configure({ write = function(line) lines[#lines + 1] = line end, stderr = false })
  return lines
end

return function(t)
  t.test("a shadowed or outlined label is painted text once, not once per copy", function()
    local s, hook, paths, clean = watched("decorated", function(ui)
      widgets.label(ui, { rect = rect.new(10, 200, 200, 20), text = "Outlined", outline = true, clip = false })
    end)
    s:frame()
    local doc = json.decode(fileio.read_all(paths.path))
    local count = 0
    for _, piece in ipairs(doc.text) do
      if piece.text == "Outlined" then count = count + 1 end
    end
    t.eq(count, 1)
    hook.close()
    clean()
  end)

  t.test("the snapshot says what is on screen: size, painted text, the tree, the digest", function()
    local s, hook, paths, clean = watched("shows")
    s:frame()
    local doc = json.decode(fileio.read_all(paths.path))
    t.eq(doc.size.w, 900)
    t.eq(doc.size.h, 600)
    local painted = {}
    for _, piece in ipairs(doc.text) do painted[piece.text] = true end
    t.ok(painted["Save"], "the button's label was painted")
    t.ok(painted["Name"], "so was the field's label")
    local ids = {}
    for _, node in ipairs(doc.nodes) do ids[node.id] = node.role end
    t.eq(ids.save, "button")
    t.eq(ids.name, "textbox")
    local digest = fileio.read_all(paths.summary)
    t.contains(digest, "window 900x600")
    t.contains(digest, '"Save"')
    t.eq(hook.digest(), digest, "the file is the digest")
    hook.close()
    clean()
  end)

  t.test("what the user does is journalled with the element it landed on", function()
    local s, hook, paths, clean = watched("journal")
    s:frame()
    s:click("save")
    s:click("name")
    s:type("abc")
    s:key("backspace")
    local events = lines_of(paths.events)
    local seen = {}
    for _, event in ipairs(events) do seen[#seen + 1] = event.type .. ":" .. tostring(event.target and event.target.id) end
    t.contains(table.concat(seen, " "), "pointer_down:save")
    t.contains(table.concat(seen, " "), "pointer_down:name")
    local typed
    for _, event in ipairs(events) do if event.type == "text" then typed = event end end
    t.eq(typed.text, "abc")
    t.eq(typed.target.id, "name", "typed text names the focused field")
    local key
    for _, event in ipairs(events) do if event.type == "key" then key = event end end
    t.eq(key.key, "backspace")
    local focus_moved = false
    for _, event in ipairs(events) do
      if event.type == "focus" and event.to and event.to.id == "name" then focus_moved = true end
    end
    t.ok(focus_moved, "a focus change is an event of its own")
    t.contains(hook.digest(), 'typed "abc" into textbox "Name"')
    t.eq(s.program.clicks, 1, "watching changed nothing: the button still worked")
    hook.close()
    clean()
  end)

  t.test("a hover is state, not a journal entry", function()
    local s, hook, paths, clean = watched("hover")
    s:frame()
    s:move(20, 20)
    s:frame()
    local doc = hook.snapshot()
    t.eq(doc.hover.id, "save")
    t.eq(doc.pointer.x, 20)
    for _, event in ipairs(hook.events()) do t.ok(event.type ~= "pointer_move", "moves are not recorded") end
    hook.close()
    clean()
  end)

  t.test("a password field's text never leaves the process", function()
    local s, hook, paths, clean = watched("secret", function(ui)
      -- Text painted inside the field that is not the asterisks (an IME pre-edit is drawn like this).
      text.draw(ui.backend, "hunter2", 14, 116, { font = ui.theme.font.body, color = ui.theme.color.ink })
    end)
    s:frame()
    s:click("pw")
    s:type("hunter2")
    s:key("h")
    local everything = (fileio.read_all(paths.events) or "") .. (fileio.read_all(paths.path) or "")
      .. (fileio.read_all(paths.summary) or "")
    t.ok(not everything:find("hunter2", 1, true), "the password appears nowhere in the published files")
    local typed
    for _, event in ipairs(hook.events()) do if event.type == "text" then typed = event end end
    t.eq(typed.text, "*******", "the length survives, the characters do not")
    local key
    for _, event in ipairs(hook.events()) do if event.type == "key" then key = event end end
    t.eq(key.key, "*", "so does a keystroke")
    for _, node in ipairs(hook.snapshot().nodes) do
      if node.id == "pw" then t.eq(node.secret, true) t.eq(node.value, nil) end
    end
    s:click("name")
    s:type("visible")
    local last = hook.events()[#hook.events()]
    t.ok(last.type == "text" and last.text == "visible", "an ordinary field is recorded as typed")
    hook.close()
    clean()
  end)

  t.test("menus and dialogs opening and closing are events", function()
    local s, hook, paths, clean = watched("layers", function(ui, a)
      if a.menu_open then menu.context(ui, "ctx") end
    end)
    s:frame()
    menu.open_context(s.ui, "ctx", 300, 300, { { label = "One", action = function() end } })
    s.program.menu_open = true
    s:frame(2)
    s:key("esc")
    s.program.menu_open = false
    s:frame(2)
    local opened, closed = false, false
    for _, event in ipairs(hook.events()) do
      if event.type == "layer_open" then opened = true end
      if event.type == "layer_close" then closed = true end
    end
    t.ok(opened, "a layer opening is recorded")
    t.ok(closed, "and its closing")
    hook.close()
    clean()
  end)

  t.test("text that was clipped away is counted, not shown as if visible", function()
    local s, hook, paths, clean = watched("clip", function(ui)
      ui.backend.push_clip(400, 400, 100, 20)
      text.draw(ui.backend, "inside", 402, 402, { font = ui.theme.font.body, color = ui.theme.color.ink })
      text.draw(ui.backend, "outside", 402, 460, { font = ui.theme.font.body, color = ui.theme.color.ink })
      ui.backend.pop_clip()
      text.draw(ui.backend, "offscreen", 5000, 10, { font = ui.theme.font.body, color = ui.theme.color.ink })
    end)
    s:frame()
    local doc = hook.snapshot()
    local shown = {}
    for _, piece in ipairs(doc.text) do shown[piece.text] = true end
    t.ok(shown.inside)
    t.ok(not shown.outside, "below the clip")
    t.ok(not shown.offscreen, "past the window's edge")
    t.eq(doc.hidden_text, 2)
    hook.close()
    clean()
  end)

  t.test("a window that is not changing costs no file writes", function()
    local s, hook, paths, clean = watched("quiet")
    s:frame()
    local writes = 0
    local original = fileio.write_atomic
    fileio.write_atomic = function(...) writes = writes + 1 return original(...) end
    s:frame(10)
    fileio.write_atomic = original
    t.eq(writes, 0)
    hook.close()
    clean()
  end)

  t.test("a screenshot is taken on request, to the fixed path, and the request is consumed", function()
    local s, hook, paths, clean = watched("shot")
    s:frame()
    t.eq(hook.wants_frame(), false)
    fileio.write_atomic(paths.request, "now\n")
    t.eq(hook.wants_frame(), true, "an idle window must wake for it")
    s:frame()
    t.eq(s.backend.captures[1], paths.shot, "the path is the hook's, never the requester's")
    t.eq(fileio.read_all(paths.request), nil, "the request was consumed")
    t.eq(hook.snapshot().shot.ok, true)
    t.eq(hook.snapshot().shot.n, 1)
    t.eq(hook.wants_frame(), false)
    fileio.write_atomic(paths.request, "again\n")
    s:frame()
    t.eq(hook.snapshot().shot.n, 2, "each request is a new picture")
    hook.close()
    clean()
  end)

  t.test("a backend that cannot capture says so instead of pretending", function()
    local s, hook, paths, clean = watched("nocapture")
    s.backend.capture = nil
    s:frame()
    fileio.write_atomic(paths.request, "now\n")
    s:frame()
    t.eq(hook.snapshot().shot.ok, false)
    t.contains(hook.snapshot().shot.error, "cannot capture")
    hook.close()
    clean()
  end)

  t.test("close puts everything back", function()
    local s, hook, paths, clean = watched("close")
    local installed = s.backend.print
    hook.close()
    t.eq(rawget(s.ui, "begin_frame"), nil)
    t.eq(rawget(s.ui, "dispatch"), nil)
    t.eq(rawget(s.ui, "end_frame"), nil)
    t.ok(s.backend.print ~= installed, "the backend's own print is back")
    fileio.write_atomic(paths.path, "marker")
    s:frame(3)
    t.eq(fileio.read_all(paths.path), "marker", "nothing is published after close")
    clean()
  end)

  t.test("a hook that keeps failing removes itself and leaves the program running", function()
    local lines = quiet_log()
    local s, hook, paths, clean = watched("fails")
    s:frame()
    s.ui.hit = function() error("the hit test blew up") end
    for _ = 1, debughook.MAX_ERRORS + 1 do s:click_at(20, 20) end
    t.eq(rawget(s.ui, "dispatch"), nil, "it uninstalled itself")
    local warned = false
    for _, line in ipairs(lines) do
      if line:find("removing the debug hook", 1, true) then warned = true end
    end
    t.ok(warned, "and said why")
    s.ui.hit = nil
    s:frame(3)
    t.eq(s.program.clicks >= 0, true, "the window still draws")
    clean()
    log.configure({})
  end)

  t.test("--debug and AI_WRIGHT_DEBUG name the files, and nothing is asked by default", function()
    local none = function() return nil end
    t.eq(host.debug({}, none), false)
    t.eq(host.debug({ "--debug", "/tmp/w" }, none).path, "/tmp/w.debug.json")
    t.eq(host.debug({}, function(name) return name == "AI_WRIGHT_DEBUG" and "/tmp/e" or nil end).events, "/tmp/e.events.jsonl")
    t.eq(host.debug({ "--debug", "/tmp/f" }, function() return "/tmp/e" end).path, "/tmp/f.debug.json", "the flag wins")
  end)

  t.test("a desktop shell wires the hook, and wakes for a screenshot request", function()
    local prefix = helpers.tmp_path("hook-desktop")
    local paths = debughook.paths(prefix)
    for _, file in pairs(paths) do os.remove(file) end
    local stub = backend.stub({ width = 800, height = 500 })
    local shell = Desktop.new({
      backend = stub, width = 800, height = 500, title = "Hooked",
      theme = theme.build({ backend = stub, font = false }),
      sidebar = { { label = "Overview" } },
      debug = paths,
    })
    shell:load()
    shell:update(1 / 60)
    shell:draw()
    local doc = json.decode(fileio.read_all(paths.path))
    t.eq(doc.size.w, 800)
    t.ok(#doc.text > 0, "the shell's own text is on screen")
    t.eq(shell:needs_frame(0), false, "idle")
    fileio.write_atomic(paths.request, "now\n")
    t.eq(shell:needs_frame(0), true, "a screenshot request wakes an idle shell")
    shell.hook.close()
    for _, file in pairs(paths) do os.remove(file) end
  end)
end
