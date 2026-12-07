-- modules.tray end to end with a fake helper (fake_helper.sh, which speaks the protocol and
-- shows nothing): the tray's own thread, the launcher, the protocol, and the helper's life.
-- Marks go to a run-local folder under TMPDIR, never the save directory.
local Tray = require("modules.tray")
local Host = require("modules.tray.host")

local FAKE_PATH = "modules/tray/tests/fake_helper.sh"

local function scratch()
  local base = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
  local dir = string.format("%s/ai-wright-traytest-%d-%d", base, os.time(), math.floor(love.timer.getTime() * 1e6) % 1e9)
  os.execute("mkdir -p '" .. dir .. "'")
  return dir
end

local function read(path)
  local file = io.open(path, "rb")
  if not file then return "" end
  local text = file:read("*a") or ""
  file:close()
  return text
end

-- Is `pid` a live process (not a zombie)?
local function alive(pid)
  local stat = io.open("/proc/" .. tostring(pid) .. "/stat", "rb")
  if not stat then return false end
  local line = stat:read("*a") or ""
  stat:close()
  return not line:match("^%d+ %b() Z")
end

-- Update until `want(events)` holds or `timeout` seconds pass; returns every event seen.
local function pump(tray, want, timeout)
  local got = {}
  local deadline = love.timer.getTime() + (timeout or 5)
  while true do
    for _, event in ipairs(tray:update()) do got[#got + 1] = event end
    if want(got) or love.timer.getTime() > deadline then return got end
    love.timer.sleep(0.01)
  end
end

local function find(events, kind, field, value)
  for _, event in ipairs(events) do
    if event.type == kind and (field == nil or event[field] == value) then return event end
  end
end

local function has(kind, field, value)
  return function(events) return find(events, kind, field, value) ~= nil end
end

return function(t)
  if jit and (jit.os == "Windows") then
    t.test("the tray helper's launcher is POSIX", function() t.skip("needs sh") end)
    return
  end
  local real = love.filesystem.getRealDirectory(FAKE_PATH)
  local FAKE = (real or ".") .. "/" .. FAKE_PATH
  local dir = scratch()
  local function fake(mode, mark) return { "sh", FAKE, mode, mark or "-" } end
  local logged = {}
  local function new(mode, mark, opts)
    opts = opts or {}
    opts.helper = fake(mode, mark)
    opts.grace = opts.grace or 0.5
    opts.log = function(event, fields) logged[#logged + 1] = { event = event, fields = fields } end
    return Tray.new(opts)
  end

  t.test("start: ready, then the icon, tooltip and menu are applied; an item chosen is an event", function()
    local mark = dir .. "/start.mark"
    local tray = new("normal", mark, { title = "Notes", tooltip = "hi", icon = "mail",
      menu = { { id = "open", label = "Open" }, { separator = true }, { id = "quit", label = "Quit" } } })
    t.eq(tray:status().state, "idle")
    t.ok(tray:start())
    t.eq(tray:status().state, "starting")
    local events = pump(tray, has("chosen", "id", "open"))
    local ready = find(events, "ready")
    t.ok(ready, "ready")
    t.eq(ready.backend, "fake"); t.ok(type(ready.pid) == "number")
    t.ok(find(events, "chosen", "id", "open"), "the fake chose open")
    local s = tray:status()
    t.eq(s.state, "ready"); t.eq(s.applied.set, 1); t.eq(s.applied.menu, 1); t.eq(s.menu, 3)
    t.contains(read(mark), '"cmd":"set","icon":"mail","title":"Notes","tooltip":"hi"')
    t.contains(read(mark), '{"enabled":true,"id":"open","label":"Open"},{"separator":true}')
    tray:shutdown()
  end)

  t.test("the icon clicked is an activated event", function()
    local tray = new("click")
    tray:start()
    local events = pump(tray, has("activated"))
    t.ok(find(events, "activated"), "activated")
    tray:shutdown()
  end)

  t.test("a menu update, hide and show reach the helper", function()
    local mark = dir .. "/update.mark"
    local tray = new("normal", mark, { menu = { { id = "a" } } })
    tray:start()
    pump(tray, has("ready"))
    tray:set_menu({ { id = "open", label = "Open now", checked = false }, { id = "b", enabled = false } })
    tray:hide()
    tray:show()
    tray:set({ tooltip = "2 new" })
    local events = pump(tray, function() return (tray:status().applied.show or 0) >= 1 and (tray:status().applied.set or 0) >= 2 end)
    t.ok(find(events, "chosen", "id", "open"), "the new menu arrived")
    local s = tray:status()
    t.eq(s.applied.menu, 2); t.eq(s.applied.hide, 1); t.eq(s.applied.show, 1); t.eq(s.applied.set, 2)
    t.eq(s.visible, true)
    t.contains(read(mark), '{"checked":false,"enabled":true,"id":"open","label":"Open now"}')
    t.contains(read(mark), '{"cmd":"hide"}')
    t.contains(read(mark), '{"cmd":"set","tooltip":"2 new"}')
    tray:shutdown()
  end)

  t.test("a helper that dies is reported, the program keeps going, and it can start again", function()
    local tray = new("die")
    tray:start()
    local events = pump(tray, has("exited"))
    local exited = find(events, "exited")
    t.ok(exited, "exited")
    t.eq(exited.expected, false); t.eq(exited.code, 3)
    t.contains(exited.reason, "code 3"); t.contains(exited.reason, "boom")
    local s = tray:status()
    t.eq(s.state, "dead"); t.contains(s.error, "boom")
    tray:set_menu({ { id = "x" } })              -- not sent, not raised
    tray:set({ tooltip = "still here" })
    t.eq(#tray:update(), 0)
    tray.helper = fake("normal")
    t.ok(tray:start(), "starts again")
    events = pump(tray, has("ready"))
    t.ok(find(events, "ready"), "ready again")
    tray:shutdown()
  end)

  t.test("a helper that cannot be run is reported as exited", function()
    local tray = Tray.new({ helper = { "/nonexistent/ai-wright-tray-helper" }, grace = 0.3, log = function() end })
    tray:start()
    local events = pump(tray, has("exited"))
    local exited = find(events, "exited")
    t.ok(exited, "exited"); t.eq(exited.code, 127); t.eq(tray:status().state, "dead")
    tray:shutdown()
  end)

  t.test("quitting the program tells the helper to quit and leaves no process", function()
    local mark = dir .. "/quit.mark"
    local tray = new("normal", mark)
    tray:start()
    local ready = find(pump(tray, has("ready")), "ready")
    t.ok(alive(ready.pid), "the helper runs")
    local events, ended = tray:shutdown()
    t.ok(ended, "the tray thread ended")
    local exited = find(events, "exited")
    t.ok(exited, "exited"); t.eq(exited.expected, true); t.eq(exited.code, 0)
    t.contains(read(mark), '{"cmd":"quit"}')
    t.ok(read(mark):match("quit\n$"), "the helper left because it was told to")
    t.ok(not alive(ready.pid), "no helper left")
    t.eq(tray:status().state, "stopped")
  end)

  t.test("a helper that ignores quit is killed after the grace period", function()
    local tray = new("stubborn", nil, { grace = 0.3 })
    tray:start()
    local ready = find(pump(tray, has("ready")), "ready")
    local started = love.timer.getTime()
    local events, ended = tray:shutdown()
    t.ok(ended, "the thread ended")
    t.ok(love.timer.getTime() - started < 2, "within the grace and the kill")
    t.ok(find(events, "exited"), "its exit was still seen")
    t.ok(not alive(ready.pid), "no helper left")
  end)

  t.test("stop keeps the thread: the helper can start again", function()
    local tray = new("normal")
    tray:start()
    pump(tray, has("ready"))
    tray:stop()
    local events = pump(tray, has("exited"))
    t.eq(find(events, "exited").expected, true)
    t.eq(tray:status().state, "stopped")
    tray:start()
    t.ok(find(pump(tray, has("ready")), "ready"), "ready again")
    tray:shutdown()
  end)

  t.test("lines that are not the protocol are logged and dropped; good ones still arrive", function()
    logged = {}
    local tray = new("garbage")
    tray:start()
    local events = pump(tray, has("activated"))
    t.ok(find(events, "activated"), "the good line after the bad ones")
    t.eq(tray:status().malformed, 4)
    local whys = {}
    for _, entry in ipairs(logged) do
      if entry.fields.event == "malformed" then whys[#whys + 1] = entry.fields.why end
    end
    t.eq(#whys, 4)
    t.contains(table.concat(whys, "|"), "not JSON")
    t.contains(table.concat(whys, "|"), "unknown event nonsense")
    tray:shutdown()
  end)

  t.test("available(): nil, then true or false with a reason", function()
    local yes = new("normal")
    t.eq(yes:available(), nil)
    pump(yes, function() return yes:available() ~= nil end)
    t.eq(yes:available(), true)
    t.eq(yes:status().reason, nil, "no reason when a tray can be shown")
    yes:shutdown()

    local no = new("unavailable")
    t.eq(no:available(), nil)
    pump(no, function() return no:available() ~= nil end)
    t.eq(no:available(), false)
    t.eq(no:status().reason, "no tray host (fake)")
    no:shutdown()

    local missing = Tray.new({ helper = { "/nonexistent/ai-wright-tray-helper" } })
    missing:available()
    pump(missing, function() return missing:available() ~= nil end)
    t.eq(missing:available(), false)
    t.contains(missing:status().reason, "was not found")
    missing:shutdown()

    local elsewhere = Tray.new({ platform = "windows" })
    t.eq(elsewhere:available(), false, "known at once: no helper for the platform")
    t.contains(elsewhere:status().reason, "no tray helper for windows")
    local ok, why = elsewhere:start()
    t.eq(ok, false); t.contains(why, "windows")
  end)

  t.test("host: closing stdin alone ends the helper (the program died)", function()
    local mark = dir .. "/eof.mark"
    local proc = assert(Host.spawn({ argv = fake("normal", mark) }))
    local deadline = love.timer.getTime() + 3
    while not proc.helper_pid and love.timer.getTime() < deadline do proc:poll() love.timer.sleep(0.01) end
    t.ok(proc.helper_pid, "ready")
    local pid = proc.helper_pid
    proc:stop(2, { quit = false })
    t.eq(proc.code, 0)
    t.eq(read(mark), "eof\n")
    t.ok(not alive(pid), "gone")
  end)

  t.test("host: writing to a helper that just died does not kill the program", function()
    local proc = assert(Host.spawn({ argv = fake("die") }))
    love.timer.sleep(0.3)                          -- it has exited; the launcher drains the pipe
    for _ = 1, 50 do proc:write(string.rep("x", 4000)) end
    proc:poll()
    t.eq(proc.code, 3)
    local ok, why = proc:write('{"cmd":"show"}')
    t.eq(ok, false); t.contains(why, "exited")
    local _, stderr = proc:stop(0.2)
    t.contains(stderr, "boom")
  end)

  t.test("host: the launcher quotes every word", function()
    local line = Host.launcher({ "helper", "it's $(rm -rf x)", "`id`" }, "/tmp/o", "/tmp/e")
    t.contains(line, [['it'\''s $(rm -rf x)']])
    t.contains(line, "'`id`'")
    t.contains(line, "exec cat >/dev/null")
  end)

  os.execute("rm -rf '" .. dir .. "'")
end
