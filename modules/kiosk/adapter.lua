-- modules/kiosk/adapter.lua -- the LÖVE edge of a kiosk: it wraps the program's callbacks so that idle, the cursor,
-- the admin exit and the quit lock apply to any program, without the program's own code changing.
--
--   -- main.lua, after the program's love.* callbacks are defined and BEFORE host.dev (so the dev panel still
--   -- sees its keys first in a development run):
--   local kiosk = require("modules.kiosk").install({
--     window = { display = 1 }, idle = { dim_after = 120, blank_after = 600 },
--     admin = { corner = "top_left", taps = 5, pin = "2468" }, backend = backend,
--   })
--   -- and, with the on-demand loop (modules/core/loop.lua), in needs_frame:  or kiosk:needs_frame(now)
--
-- What it does, each piece decided by a pure module:
--   * the window: full screen on the chosen display (`window.lua`), display sleep off while awake;
--   * idle (`idle.lua`): a black overlay at the dim level, then a black screen and no program draw; the input that
--     wakes it never reaches the program; display sleep is allowed again while blank (`sleep_when_blank`);
--     `brightness(level)` is called on each change for a panel with a backlight (`Adapter.sysfs_backlight`);
--   * the cursor (`cursor.lua`): hidden for fingers, shown for a real mouse;
--   * the lock: a quit event (Alt+F4, the window's close button, a program's Escape-to-quit, SIGTERM) is dropped
--     unless the admin gesture and PIN were used (`admin.lua`, `pin.lua`), or the supervisor is stopping (its
--     stop file exists), or `kiosk:allow_quit()` was called;
--   * a heartbeat file the supervisor watches (`tools/kiosk-run.sh --stale`).
--
-- In an automated run (`--drive`, `--shot`, `--test`, `--spec`) it changes nothing: those runs must end by
-- themselves. With `lock = "auto"` (the default) a development run (modules/core/dev present, not
-- `AI_WRIGHT_DEV=0` or `--no-dev`) is not locked either, so the agent can stop and restart it; a packaged build,
-- or one started by the generated unit (it sets AI_WRIGHT_DEV=0), is.
--
-- Everything LÖVE is reached through `opts.love` (default the global), so a suite runs it with a fake.
local Admin = require("modules.kiosk.admin")
local Cursor = require("modules.kiosk.cursor")
local Idle = require("modules.kiosk.idle")
local Window = require("modules.kiosk.window")

local Adapter = {}
Adapter.__index = Adapter

Adapter.AUTOMATED = { ["--drive"] = true, ["--shot"] = true, ["--test"] = true, ["--spec"] = true }
Adapter.HEARTBEAT_EVERY = 5

--- Is this run driven by a plan or a test (it must be left alone)?
function Adapter.automated(argv)
  for _, value in ipairs(argv or {}) do
    if Adapter.AUTOMATED[value] then return true end
  end
  return false
end

--- Is this a development run (the dev platform will be installed)? `exists(path)` says whether a file is there.
function Adapter.dev_run(argv, getenv, exists)
  if (getenv or os.getenv)("AI_WRIGHT_DEV") == "0" then return false end
  for _, value in ipairs(argv or {}) do
    if value == "--no-dev" or Adapter.AUTOMATED[value] then return false end
  end
  return exists ~= nil and exists("modules/core/dev/init.lua") or false
end

--- Why the previous run ended, from the supervisor's reason file (`AI_WRIGHT_KIOSK_REASON`), or nil.
--- { name, reason ("crash", "hang", "signal 9", "clean", ...), exit, ran, restarts, time, error = {...} }
function Adapter.last_exit(getenv, read)
  local path = (getenv or os.getenv)("AI_WRIGHT_KIOSK_REASON")
  if path == nil or path == "" then return nil end
  local text
  if read then text = read(path) else
    local handle = io.open(path, "rb")
    if not handle then return nil end
    text = handle:read("*a")
    handle:close()
  end
  local ok, doc = pcall(require("modules.core.json").decode, text or "")
  if ok and type(doc) == "table" then return doc end
  return nil
end

--- A `brightness(level)` function for a Linux backlight: `dir` is `/sys/class/backlight/<name>`. Writes
--- `level * max_brightness` (at least 1 unless the level is 0). The file must be writable by the kiosk user
--- (a udev rule: docs/KIOSK.md). Returns nil and why when it is not there.
function Adapter.sysfs_backlight(dir, io_lib)
  io_lib = io_lib or io
  local handle = io_lib.open(dir .. "/max_brightness", "rb")
  if not handle then return nil, "no backlight at " .. dir end
  local max = tonumber(handle:read("*a")) or 255
  handle:close()
  return function(level)
    local value = math.floor(level * max + 0.5)
    if level > 0 then value = math.max(1, value) end
    local out = io_lib.open(dir .. "/brightness", "wb")
    if not out then return false end
    out:write(tostring(value))
    out:close()
    return true
  end
end

-- Input events for the PIN entry's Ui, from the backend when it builds them (the LÖVE one does), else plain.
local EVENTS = {
  pointer = function(b, kind, x, y, button)
    if b.pointer_event then return b.pointer_event(kind, x, y, button) end
    return { type = kind, x = x, y = y, button = button, mods = {} }
  end,
  touch = function(b, kind, id, x, y)
    if b.touch_event then return b.touch_event(kind, id, x, y) end
    return { type = kind, id = id, x = x, y = y, touch = true }
  end,
  key = function(b, key, isrepeat)
    if b.key_event then return b.key_event(key, isrepeat) end
    return { type = "key", key = key, mods = {}, is_repeat = isrepeat == true }
  end,
  text = function(b, content)
    if b.text_event then return b.text_event(content) end
    return { type = "text", text = content }
  end,
}

local INPUT = { "mousemoved", "mousepressed", "mousereleased", "wheelmoved", "keypressed", "keyreleased",
  "textinput", "touchpressed", "touchmoved", "touchreleased" }

--- Install. opts:
---   window      Window.plan options ({ display = 1 | "HDMI-A-1", fullscreen = "desktop" }), or false: leave it
---   idle        Idle options (dim_after, blank_after, dim_alpha, wake_guard, schedule), or false: never dim
---   cursor      "auto" | "hide" | "show" (default "auto")
---   admin       Admin options ({ corner, size, taps, within, pin, attempts, lockout }), or false: no exit at all
---   lock        "auto" (default) | true | false: drop quit events
---   on_unlock   function(kiosk): what a right PIN does (default: quit with exit code 0)
---   brightness  function(level 0..1) or nil; sleep_when_blank (default true)
---   backend     the ai-wright backend for the PIN entry (default modules.core.backend.love)
---   active      force on (true) or off (false); default: off in an automated run
---   love, argv, getenv, now, clock, log, exists   replaceable (a suite passes fakes)
function Adapter.install(opts)
  opts = opts or {}
  local L = opts.love or love
  local self = setmetatable({}, Adapter)
  self.love = L
  self.argv = opts.argv or arg or {}
  self.getenv = opts.getenv or os.getenv
  self.now = opts.now or function() return L.timer.getTime() end
  self.clock = opts.clock or function() return Idle.clock_of(os.date("*t")) end
  self.log = opts.log or function(event, fields) require("modules.core.log").info(event, fields) end
  local exists = opts.exists or function(path)
    return L.filesystem ~= nil and L.filesystem.getInfo ~= nil and L.filesystem.getInfo(path) ~= nil
  end
  self.active = opts.active
  if self.active == nil then self.active = not Adapter.automated(self.argv) end
  self.options = opts
  if not self.active then return self end

  local lock = opts.lock
  if lock == nil or lock == "auto" then lock = not Adapter.dev_run(self.argv, self.getenv, exists) end
  self.locked = lock and true or false
  local start = self.now()
  if opts.idle ~= false then
    local idle_opts = { now = start }
    for key, value in pairs(opts.idle or {}) do idle_opts[key] = value end
    self.idle = Idle.new(idle_opts)
  end
  self.cursor = Cursor.new({ mode = opts.cursor or "auto" })
  self.admin = opts.admin and Admin.new(opts.admin) or nil
  self.heartbeat = self.getenv("AI_WRIGHT_KIOSK_HEARTBEAT")
  if self.heartbeat == "" then self.heartbeat = nil end
  self.stop_file = self.getenv("AI_WRIGHT_KIOSK_STOP")
  self.beat_at = -math.huge
  self.pin_entry = nil
  self.state_name = "awake"

  if opts.window ~= false and L.window and L.window.setMode then
    local ok, plan = Window.open(opts.window or {}, L.window)
    self.window_plan = type(plan) == "table" and plan or nil
    self.log("kiosk_window", { ok = ok, display = self.window_plan and self.window_plan.display.name,
      why = type(plan) == "table" and plan.why or plan })
  end
  if L.window and L.window.setDisplaySleepEnabled then L.window.setDisplaySleepEnabled(false) end
  self:apply_cursor()
  self:wrap()
  self.log("kiosk", { event = "installed", locked = self.locked, idle = self.idle ~= nil, admin = self.admin ~= nil })
  return self
end

function Adapter:size()
  local g = self.love.graphics
  if g and g.getDimensions then return g.getDimensions() end
  return 800, 480
end

function Adapter:apply_cursor()
  local mouse = self.love.mouse
  if not (mouse and mouse.setVisible) then return end
  local visible = self.cursor:visible() and self.state_name ~= "blank"
  if visible ~= self.cursor_shown then
    self.cursor_shown = visible
    mouse.setVisible(visible)
  end
end

--- The idle state changed: apply its effects once.
function Adapter:apply_state(state)
  self.state_name = state
  local L = self.love
  if self.options.brightness then
    local level = state == "blank" and 0 or (1 - (self.idle and self.idle:overlay() or 0))
    pcall(self.options.brightness, level)
  end
  if L.window and L.window.setDisplaySleepEnabled then
    L.window.setDisplaySleepEnabled(state == "blank" and self.options.sleep_when_blank ~= false)
  end
  self:apply_cursor()
  self.log("kiosk", { event = state })
end

--- Advance idle, the PIN timeout and the heartbeat. Returns true when the screen must be redrawn.
function Adapter:tick(now)
  if not self.active then return false end
  now = now or self.now()
  local redraw = false
  if self.idle then
    local state, changed = self.idle:update(now, self.clock())
    if changed then self:apply_state(state); redraw = true end
  end
  if self.admin and self.admin:update(now) then self.pin_entry = nil; redraw = true end
  if self.heartbeat and now - self.beat_at >= Adapter.HEARTBEAT_EVERY then
    self.beat_at = now
    local handle = io.open(self.heartbeat, "wb")
    if handle then handle:write(tostring(os.time()), "\n"); handle:close() end
  end
  return redraw
end

--- For an on-demand loop: true when a transition is due or the PIN entry is open.
function Adapter:needs_frame(now)
  if not self.active then return false end
  if self:tick(now) then return true end
  if self.pin_entry and self.pin_ui then return self.pin_ui:needs_frame(now) end
  return false
end

function Adapter:state() return self.idle and self.idle:state() or "awake" end

--- Keep the screen awake (an agent acting, a doorbell event the panel should show).
function Adapter:activity(now)
  if not (self.active and self.idle) then return end
  local was = self.idle:state()
  self.idle:activity(now or self.now())
  if was ~= "awake" then self:apply_state("awake") end
end

--- Let the next quit through (the program's own "exit" in a maintenance screen).
function Adapter:allow_quit() self.allowed = true end

function Adapter:may_quit()
  if not self.active or not self.locked or self.allowed then return true end
  if self.admin and self.admin:may_quit() then return true end
  if self.stop_file and self.stop_file ~= "" then
    local handle = io.open(self.stop_file, "rb")
    if handle then handle:close(); return true end
  end
  return false
end

function Adapter:snapshot()
  local now = self.now()
  return { active = self.active, locked = self.locked, idle = self.idle and self.idle:snapshot(now) or nil,
    cursor = self.cursor and self.cursor:visible(), admin = self.admin and self.admin:state() or nil,
    pin_open = self.pin_entry ~= nil, display = self.window_plan and self.window_plan.display or nil }
end

-- -- the PIN entry: its own Ui surface, drawn over the program ----------------------------------------------------

function Adapter:open_pin()
  if not self.pin_ui then
    local Ui = require("modules.core")
    local backend = self.options.backend or require("modules.core.backend.love")
    local width, height = self:size()
    self.pin_ui = Ui.new({ backend = backend, density = "touch", width = width, height = height })
    self.pin_backend = backend
  end
  self.pin_entry = { value = "", first = true }
  self.pin_ui:invalidate()
  self.log("kiosk", { event = "admin_gesture" })
end

function Adapter:pin_event(event)
  if self.pin_ui then self.pin_ui:queue_event(event) end
end

function Adapter:draw_pin()
  local ui, entry = self.pin_ui, self.pin_entry
  local width, height = self:size()
  if ui.width ~= width or ui.height ~= height then ui:queue_event({ type = "resize", width = width, height = height }) end
  local now = self.now()
  ui:begin_frame(self.pin_last and (now - self.pin_last) or 0)
  self.pin_last = now
  local Pin = require("modules.kiosk.pin")
  local action, value = Pin.draw(ui, { value = entry.value, message = self.admin.message, first = entry.first })
  ui:end_frame()
  entry.first = false
  if value ~= entry.value then entry.value = value; self.admin:touched(now) end
  if action == "cancel" then
    self.admin:cancel()
    self.pin_entry = nil
    self.log("kiosk", { event = "admin_cancel" })
  elseif action == "submit" then
    local ok, why = self.admin:submit(entry.value, now)
    entry.value = ""
    self.log("kiosk", { event = ok and "admin_unlock" or "admin_refused", why = why })
    if ok then
      self.pin_entry = nil
      self:unlocked()
    end
  end
end

function Adapter:unlocked()
  if self.options.on_unlock then return self.options.on_unlock(self) end
  self.love.event.quit(0)
end

-- -- the wrapping -------------------------------------------------------------------------------------------

--- Decide one input event. Returns true when the program gets it.
---   kind   "press" | "move" | "release" | "wheel" | "text"
---   source "mouse" | a touch id | "key:<key>"
---   x, y   for presses (the admin corner)
---   finger true for a touch event or a mouse event LÖVE emulated from one
---   counts true for the one event of a press that the admin gesture counts (a touch, or a real mouse button)
function Adapter:gate(kind, source, x, y, finger, counts)
  local now = self.now()
  if finger then self.cursor:touch() end
  if self.pin_entry then
    if self.idle then self.idle:activity(now) end
    self:apply_cursor()
    return false
  end
  local before = self.idle and self.idle:state() or "awake"
  local pass = true
  if self.idle then pass = self.idle:input(kind, source, now, self.clock()) end
  if before ~= "awake" then self:apply_state("awake") end
  if pass and kind == "press" and counts and self.admin and x then
    local width, height = self:size()
    local result = self.admin:tap(x, y, width, height, now)
    if result == "pin" then
      self:open_pin()
      if self.idle then self.idle.held[source] = true end   -- the rest of this press is not the program's
      pass = false
    elseif result == "unlocked" then
      pass = false
      self:unlocked()
    end
  end
  self:apply_cursor()
  return pass
end

function Adapter:wrap()
  local L = self.love
  local kiosk = self
  local previous = {}
  for _, name in ipairs(INPUT) do previous[name] = L[name] end
  previous.update, previous.draw, previous.resize = L.update, L.draw, L.resize

  local function call(name, ...)
    if previous[name] then return previous[name](...) end
  end

  function L.mousemoved(x, y, dx, dy, istouch)
    if not istouch then
      kiosk.cursor:mouse(dx, dy)
    end
    if kiosk.pin_entry then
      if not istouch and not kiosk.pin_ui:mouse_blocked() then
        kiosk:pin_event(EVENTS.pointer(kiosk.pin_backend, "pointer_move", x, y))
      end
    end
    if kiosk:gate("move", "mouse", x, y, istouch) then call("mousemoved", x, y, dx, dy, istouch) end
  end
  function L.mousepressed(x, y, button, istouch, presses)
    if not istouch then kiosk.cursor:click() end
    if kiosk.pin_entry and not istouch and not kiosk.pin_ui:mouse_blocked() then
      kiosk:pin_event(EVENTS.pointer(kiosk.pin_backend, "pointer_down", x, y, button))
    end
    if kiosk:gate("press", "mouse", x, y, istouch, not istouch) then call("mousepressed", x, y, button, istouch, presses) end
  end
  function L.mousereleased(x, y, button, istouch, presses)
    if kiosk.pin_entry and not istouch and not kiosk.pin_ui:mouse_blocked() then
      kiosk:pin_event(EVENTS.pointer(kiosk.pin_backend, "pointer_up", x, y, button))
    end
    if kiosk:gate("release", "mouse", x, y, istouch) then call("mousereleased", x, y, button, istouch, presses) end
  end
  function L.wheelmoved(dx, dy)
    if kiosk:gate("wheel", "wheel") then call("wheelmoved", dx, dy) end
  end
  function L.touchpressed(id, x, y, dx, dy, pressure)
    if kiosk.pin_entry then kiosk:pin_event(EVENTS.touch(kiosk.pin_backend, "touch_down", id, x, y)) end
    if kiosk:gate("press", id, x, y, true, true) then call("touchpressed", id, x, y, dx, dy, pressure) end
  end
  function L.touchmoved(id, x, y, dx, dy, pressure)
    if kiosk.pin_entry then kiosk:pin_event(EVENTS.touch(kiosk.pin_backend, "touch_move", id, x, y)) end
    if kiosk:gate("move", id, x, y, true) then call("touchmoved", id, x, y, dx, dy, pressure) end
  end
  function L.touchreleased(id, x, y, dx, dy, pressure)
    if kiosk.pin_entry then kiosk:pin_event(EVENTS.touch(kiosk.pin_backend, "touch_up", id, x, y)) end
    if kiosk:gate("release", id, x, y, true) then call("touchreleased", id, x, y, dx, dy, pressure) end
  end
  function L.keypressed(key, scancode, isrepeat)
    if kiosk.pin_entry then kiosk:pin_event(EVENTS.key(kiosk.pin_backend, key, isrepeat)) end
    if kiosk:gate(isrepeat and "move" or "press", "key:" .. tostring(key)) then call("keypressed", key, scancode, isrepeat) end
  end
  function L.keyreleased(key, scancode)
    if kiosk:gate("release", "key:" .. tostring(key)) then call("keyreleased", key, scancode) end
  end
  function L.textinput(content)
    if kiosk.pin_entry then kiosk:pin_event(EVENTS.text(kiosk.pin_backend, content)) end
    if kiosk:gate("text", nil) then call("textinput", content) end
  end
  function L.update(dt)
    kiosk:tick()
    return call("update", dt)
  end
  function L.draw()
    local g = L.graphics
    if kiosk:state() == "blank" and not kiosk.pin_entry then
      g.clear(0, 0, 0, 1)                    -- nothing of the program is drawn, only black
      return
    end
    call("draw")
    local alpha = kiosk.idle and kiosk.idle:overlay() or 0
    if alpha > 0 then
      local width, height = kiosk:size()
      g.push("all")
      g.origin()
      g.setColor(0, 0, 0, alpha)
      g.rectangle("fill", 0, 0, width, height)
      g.pop()
    end
    if kiosk.pin_entry then kiosk:draw_pin() end
  end
  function L.resize(w, h)
    if kiosk.pin_ui then kiosk.pin_ui:queue_event({ type = "resize", width = w, height = h }) end
    return call("resize", w, h)
  end

  -- The lock: drop quit events at the queue, so it holds under LÖVE's own love.run and under
  -- modules/core/loop.lua alike (the latter returns on "quit" without asking love.quit).
  if L.event and L.event.poll then
    local poll = L.event.poll
    L.event.poll = function()
      local next_event = poll()
      return function()
        while true do
          local name, a, b, c, d, e, f = next_event()
          if name ~= "quit" or kiosk:may_quit() then return name, a, b, c, d, e, f end
          kiosk.log("kiosk", { event = "quit_blocked" })
        end
      end
    end
  end
end

return Adapter
