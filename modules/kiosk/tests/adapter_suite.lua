-- The LÖVE edge with a fake `love`: what the program's callbacks receive, what is drawn, the cursor, display sleep,
-- the quit lock and the admin exit end to end, the heartbeat. No window.
local Adapter = require("modules.kiosk.adapter")
local Kiosk = require("modules.kiosk")
local backend = require("modules.core.backend")

local W, H = 800, 480

-- A fake `love` with the program's callbacks recording what reached them.
local function fake()
  local L = { t = 0, got = {}, drawn = 0, ops = {}, queue = {}, cursor = nil, sleep = nil, modes = {} }
  L.timer = { getTime = function() return L.t end }
  local function op(name) return function(...) L.ops[#L.ops + 1] = { name, ... } end end
  L.graphics = { getDimensions = function() return W, H end, clear = op("clear"), push = op("push"), pop = op("pop"),
    origin = op("origin"), setColor = op("setColor"), rectangle = op("rectangle") }
  L.window = {
    getDisplayCount = function() return 2 end,
    getDisplayName = function(i) return ({ "eDP-1", "HDMI-A-1" })[i] end,
    getDesktopDimensions = function(i) if i == 2 then return 1920, 1080 end return 1280, 800 end,
    setMode = function(w, h, flags) L.modes[#L.modes + 1] = { w, h, flags }; return true end,
    setDisplaySleepEnabled = function(v) L.sleep = v end,
  }
  L.mouse = { setVisible = function(v) L.cursor = v end }
  L.event = {
    poll = function()
      local events = L.queue
      L.queue = {}
      local i = 0
      return function()
        i = i + 1
        local e = events[i]
        if e then return e[1], e[2] end
      end
    end,
    quit = function(code) L.queue[#L.queue + 1] = { "quit", code } end,
  }
  for _, name in ipairs({ "mousemoved", "mousepressed", "mousereleased", "wheelmoved", "keypressed", "keyreleased",
    "textinput", "touchpressed", "touchmoved", "touchreleased" }) do
    L[name] = function() L.got[#L.got + 1] = name end
  end
  L.draw = function() L.drawn = L.drawn + 1 end
  L.update = function() end
  return L
end

local function install(L, opts)
  opts = opts or {}
  local env = opts.env or {}
  local base = { love = L, argv = opts.argv or {}, getenv = function(name) return env[name] end,
    clock = function() return 12 * 3600 end, log = function() end, exists = function() return opts.dev == true end,
    backend = backend.stub({ width = W, height = H }),
    idle = { dim_after = 10, blank_after = 20, dim_alpha = 0.5 } }
  for key, value in pairs(opts) do if key ~= "env" and key ~= "dev" then base[key] = value end end
  return Adapter.install(base)
end

local function polled(L)
  local out = {}
  for name in L.event.poll() do out[#out + 1] = name end
  return out
end

local function count(list, value)
  local n = 0
  for _, v in ipairs(list) do if v == value then n = n + 1 end end
  return n
end

local function tap(L, id, x, y)
  L.touchpressed(id, x, y, 0, 0, 1)
  L.mousepressed(x, y, 1, true, 1)
  L.touchreleased(id, x, y, 0, 0, 1)
  L.mousereleased(x, y, 1, true, 1)
end

return function(t)
  t.test("an automated run is left alone", function()
    local L = fake()
    local original = L.mousepressed
    local kiosk = install(L, { argv = { "--drive", "plan.json" }, window = { display = 2 } })
    t.eq(kiosk.active, false)
    t.eq(L.mousepressed, original)
    t.eq(#L.modes, 0)
    t.eq(kiosk:may_quit(), true)
  end)

  t.test("the window fills the chosen display; display sleep is off while awake", function()
    local L = fake()
    install(L, { window = { display = "HDMI" } })
    t.eq(#L.modes, 1)
    t.eq(L.modes[1][1], 1920); t.eq(L.modes[1][3].display, 2); t.eq(L.modes[1][3].fullscreen, true)
    t.eq(L.sleep, false)
    t.eq(L.cursor, false, "touch-only until a mouse moves")
  end)

  t.test("dim draws the program and a black overlay; blank draws only black and allows display sleep", function()
    local L = fake()
    local kiosk = install(L, { window = false })
    L.t = 10
    t.eq(kiosk:needs_frame(10), true, "the transition asks for a frame")
    L.draw()
    t.eq(L.drawn, 1)
    local rect, color
    for _, o in ipairs(L.ops) do
      if o[1] == "rectangle" then rect = o end
      if o[1] == "setColor" then color = o end
    end
    t.eq(rect[5], W); t.eq(rect[6], H); t.eq(color[5], 0.5)
    t.eq(L.sleep, false)
    L.t = 20
    L.update(0.016)
    t.eq(kiosk:state(), "blank")
    t.eq(L.sleep, true)
    L.ops = {}
    L.draw()
    t.eq(L.drawn, 1, "the program is not drawn while blank")
    t.eq(L.ops[1][1], "clear")
    t.eq(kiosk:needs_frame(25), false, "nothing to redraw while blank")
  end)

  t.test("the touch that wakes the panel reaches no callback of the program, emulated mouse included", function()
    local L = fake()
    local kiosk = install(L, { window = false })
    L.t = 30; L.update(0)
    t.eq(kiosk:state(), "blank")
    L.touchpressed("f1", 400, 240, 0, 0, 1)
    L.mousepressed(400, 240, 1, true, 1)
    L.t = 30.6
    L.touchmoved("f1", 420, 240, 20, 0, 1)
    L.mousemoved(420, 240, 20, 0, true)
    L.touchreleased("f1", 420, 240, 0, 0, 1)
    L.mousereleased(420, 240, 1, true, 1)
    t.eq(#L.got, 0, "nothing of the waking touch")
    t.eq(kiosk:state(), "awake")
    t.eq(L.sleep, false)
    L.t = 31
    tap(L, "f2", 400, 240)
    t.eq(count(L.got, "touchpressed"), 1)
    t.eq(count(L.got, "mousepressed"), 1)
    t.eq(count(L.got, "mousereleased"), 1)
  end)

  t.test("a waking key types nothing", function()
    local L = fake()
    install(L, { window = false })
    L.t = 15; L.update(0)
    L.keypressed("a", "a", false); L.textinput("a"); L.keyreleased("a", "a")
    t.eq(#L.got, 0)
    L.t = 16
    L.keypressed("b", "b", false); L.textinput("b")
    t.eq(count(L.got, "keypressed"), 1); t.eq(count(L.got, "textinput"), 1)
  end)

  t.test("the cursor: shown for a real mouse, hidden for a finger and while blank", function()
    local L = fake()
    install(L, { window = false, idle = { dim_after = 10, blank_after = 20 } })
    L.mousemoved(10, 10, 20, 0, false)
    t.eq(L.cursor, true)
    L.t = 1
    L.touchpressed("f", 5, 5, 0, 0, 1)
    t.eq(L.cursor, false)
    L.mousemoved(30, 10, 20, 0, false)
    t.eq(L.cursor, true)
    L.t = 25; L.update(0)
    t.eq(L.cursor, false, "hidden on a black screen")
  end)

  t.test("a locked kiosk drops quit events (Alt+F4, the close button, Escape-to-quit, SIGTERM)", function()
    local L = fake()
    local kiosk = install(L, { window = false })
    t.eq(kiosk.locked, true)
    L.event.quit(0)
    L.queue[#L.queue + 1] = { "keypressed" }
    t.eq(table.concat(polled(L), ","), "keypressed", "the quit is dropped, other events pass")
    kiosk:allow_quit()
    L.event.quit(0)
    t.eq(polled(L)[1], "quit")
  end)

  t.test("lock auto: a development run is not locked; AI_WRIGHT_DEV=0 is", function()
    local L = fake()
    t.eq(install(L, { window = false, dev = true }).locked, false)
    t.eq(install(fake(), { window = false, dev = true, env = { AI_WRIGHT_DEV = "0" } }).locked, true)
    t.eq(install(fake(), { window = false, dev = true, argv = { "--no-dev" } }).locked, true)
    t.eq(install(fake(), { window = false, dev = true, lock = true }).locked, true)
  end)

  t.test("the supervisor's stop file lets the quit through", function()
    local path = os.tmpname()
    local L = fake()
    install(L, { window = false, env = { AI_WRIGHT_KIOSK_STOP = path .. ".absent" } })
    L.event.quit(0)
    t.eq(#polled(L), 0)
    L = fake()
    install(L, { window = false, env = { AI_WRIGHT_KIOSK_STOP = path } })
    L.event.quit(0)
    t.eq(polled(L)[1], "quit")
    os.remove(path)
  end)

  t.test("the admin exit: five corner taps open the PIN, a wrong PIN is refused, the right one quits 0", function()
    local L = fake()
    local kiosk = install(L, { window = false, admin = { corner = "top_left", taps = 5, pin = "2468" } })
    for i = 1, 5 do
      L.t = 1 + i * 0.3
      tap(L, "c" .. i, 10, 10)
    end
    t.eq(kiosk.admin:state(), "pin")
    t.eq(count(L.got, "touchpressed"), 4, "the tap that completes the gesture is not the program's")
    L.draw()
    t.eq(kiosk.pin_ui.focus, "kiosk:pin", "the field has focus, so the number pad is up")
    local got = #L.got
    for _, digit in ipairs({ "1", "1", "1", "1" }) do L.textinput(digit); L.draw() end
    L.keypressed("return", "return", false); L.draw()
    t.eq(kiosk.admin.message, "Wrong PIN.")
    t.eq(#L.got, got, "while the PIN entry is open the program gets nothing")
    L.event.quit(0)
    t.eq(#polled(L), 0, "still locked")
    for _, digit in ipairs({ "2", "4", "6", "8" }) do L.textinput(digit); L.draw() end
    L.keypressed("return", "return", false); L.draw()
    t.eq(kiosk.admin:state(), "unlocked")
    t.eq(kiosk.pin_entry, nil)
    t.eq(polled(L)[1], "quit", "the right PIN quits, and the quit goes through")
  end)

  t.test("Escape closes the PIN entry and the program gets input again", function()
    local L = fake()
    local kiosk = install(L, { window = false, admin = { pin = "1" } })
    for i = 1, 5 do L.t = i * 0.1; tap(L, "c" .. i, 5, 5) end
    L.draw()
    L.keypressed("escape", "escape", false); L.draw(); L.draw()
    t.eq(kiosk.admin:state(), "locked")
    t.eq(kiosk.pin_entry, nil)
    L.got = {}
    L.t = 2
    tap(L, "x", 400, 240)
    t.eq(count(L.got, "touchpressed"), 1)
  end)

  t.test("the heartbeat file is written every few seconds", function()
    local path = os.tmpname()
    os.remove(path)
    local L = fake()
    local kiosk = install(L, { window = false, env = { AI_WRIGHT_KIOSK_HEARTBEAT = path } })
    kiosk:tick(0)
    local handle = io.open(path, "rb")
    t.ok(handle, "written on the first tick")
    if handle then handle:close() end
    os.remove(path)
    kiosk:tick(1)
    t.eq(io.open(path, "rb"), nil, "not again within HEARTBEAT_EVERY")
    kiosk:tick(6)
    handle = io.open(path, "rb")
    t.ok(handle)
    if handle then handle:close() end
    os.remove(path)
  end)

  t.test("activity from an agent keeps it awake", function()
    local L = fake()
    local kiosk = install(L, { window = false })
    L.t = 15; L.update(0)
    t.eq(kiosk:state(), "dim")
    kiosk:activity(15)
    t.eq(kiosk:state(), "awake")
    t.eq(kiosk:snapshot().idle.state, "awake")
  end)

  t.test("brightness is called on each change", function()
    local L = fake()
    local levels = {}
    install(L, { window = false, brightness = function(level) levels[#levels + 1] = level end })
    L.t = 10; L.update(0)
    L.t = 20; L.update(0)
    L.t = 21; L.touchpressed("f", 1, 1, 0, 0, 1)
    t.eq(levels[1], 0.5); t.eq(levels[2], 0); t.eq(levels[3], 1)
  end)

  t.test("sysfs_backlight scales to max_brightness", function()
    local files = { ["/b/max_brightness"] = "200\n" }
    local fake_io = { open = function(path, mode)
      if mode:sub(1, 1) == "r" then
        local text = files[path]
        if not text then return nil end
        return { read = function() return text end, close = function() end }
      end
      return { write = function(_, value) files[path] = value end, close = function() end }
    end }
    local set = Adapter.sysfs_backlight("/b", fake_io)
    set(0.5); t.eq(files["/b/brightness"], "100")
    set(0.001); t.eq(files["/b/brightness"], "1", "dim is never off")
    set(0); t.eq(files["/b/brightness"], "0")
    t.eq(Adapter.sysfs_backlight("/none", fake_io), nil)
  end)

  t.test("last_exit reads the supervisor's reason file", function()
    local doc = Kiosk.last_exit(function() return "/r.json" end, function()
      return '{"reason":"crash","exit":70,"error":{"error":"boom"}}'
    end)
    t.eq(doc.reason, "crash"); t.eq(doc.error.error, "boom")
    t.eq(Kiosk.last_exit(function() return nil end), nil)
  end)

  t.test("the manifest lists every piece, and the entry point loads them", function()
    local manifest = require("modules.kiosk.manifest")
    t.eq(#manifest.modules, 10)
    t.eq(Kiosk.Idle, require("modules.kiosk.idle"))
    t.eq(Kiosk.Pin, require("modules.kiosk.pin"))
    t.eq(Kiosk.nothing, nil)
  end)
end
