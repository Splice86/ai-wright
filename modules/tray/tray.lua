-- tray.tray: a system-tray icon with a menu, from the main thread, without blocking it.
--
--   local Tray = require("modules.tray")
--   local tray = Tray.new({ id = "notes", title = "Notes", icon = "accessories-text-editor",
--     menu = { { id = "open", label = "Open" }, { separator = true }, { id = "quit", label = "Quit" } } })
--   tray:start()
--   -- every frame:
--   for _, event in ipairs(tray:update()) do
--     if event.type == "chosen" then commands:dispatch("tray_" .. event.id)
--     elseif event.type == "activated" then commands:dispatch("show_window")
--     elseif event.type == "exited" and not event.expected then shell:notify(event.reason, "warn") end
--   end
--   tray:set_menu(items); tray:set({ tooltip = "3 unread" }); tray:hide(); tray:show()
--   -- on quit:
--   tray:shutdown()
--
-- SDL and LÖVE have no tray icon, so a small helper process shows it (modules/tray/helpers/,
-- one per platform; Linux only so far) and the two talk in JSON lines (modules/tray/protocol.lua,
-- docs/TRAY.md). The helper runs on the tray's own thread (modules/tray/worker.lua): this
-- file only sends requests and collects replies, so nothing here waits on the helper.
--
-- `update()` returns the helper's events as plain tables, in order:
--   { type = "ready", backend, pid }         the icon is shown
--   { type = "activated" }                   the icon was clicked
--   { type = "chosen", id }                  a menu item was chosen
--   { type = "error", message, fatal }       the helper reported a failure
--   { type = "exited", code, reason, expected }   the helper is gone. expected: after shutdown/stop
-- They are facts from outside the simulation: turn them into commands (THREADING.md, rule 3).
-- A dead helper is reported, never raised: the program keeps running, `status()` says why, and
-- `start()` may be called again. A line that is not the protocol is logged and dropped.
--
-- The tray keeps the desired icon, tooltip, title, menu and visibility, and sends them all
-- to each helper it starts, so a call before `start` or between helpers is not lost.
--
-- Boundaries: an adapter over love.thread. It draws nothing and owns no program state.
local Protocol = require("modules.tray.protocol")

local Tray = {}
Tray.__index = Tray

local WORKER = "modules/tray/worker.lua"

local function worker_source()
  if love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(WORKER) then return WORKER end
  local file = io.open(WORKER, "rb")
  if not file then return nil end
  local code = file:read("*a")
  file:close()
  return code
end

--- The platform name for `jit.os`: "linux" (also the BSDs) | "macos" | "windows".
function Tray.platform(os_name)
  os_name = tostring(os_name or (jit and jit.os) or ""):lower()
  if os_name == "windows" then return "windows" end
  if os_name == "osx" or os_name == "macos" then return "macos" end
  return "linux"
end

--- opts.id (the program's id for the tray host, default "ai-wright"), opts.title, opts.tooltip,
--- opts.icon (an icon-theme name or an absolute image path), opts.menu (items, see
--- `Protocol.menu`), opts.visible (default true), opts.helper (the helper's argv, for a
--- fake in tests or a helper of your own; default the platform's), opts.platform,
--- opts.grace (seconds a helper gets to quit before it is killed, default 1),
--- opts.log (function(event, fields); default modules.core.log.warn).
--- Starts nothing: `available()` probes, `start()` shows the icon.
function Tray.new(opts)
  opts = opts or {}
  local platform = opts.platform or Tray.platform()
  assert(opts.helper == nil or (type(opts.helper) == "table" and #opts.helper > 0),
    "Tray.new: opts.helper must be an argv list")
  local self = setmetatable({
    id = opts.id or "ai-wright",
    platform = platform,
    helper = opts.helper,
    grace = opts.grace or 1,
    log = opts.log or function(event, fields) require("modules.core.log").warn(event, fields) end,
    desired = { title = opts.title, tooltip = opts.tooltip, icon = opts.icon,
      menu = Protocol.menu(opts.menu or {}), visible = opts.visible ~= false },
    state = "idle",          -- idle | starting | ready | dead | stopped
    known = nil,             -- available: true | false | nil while not known
    probing = false,
    backend = nil, pid = nil, error = nil, reason = nil, code = nil,
    applied = {}, malformed = 0, sent = 0, unsent = 0,
    stopping = false,
  }, Tray)
  if not self.helper and platform ~= "linux" then
    self.known = false
    self.reason = "no tray helper for " .. platform .. " yet (docs/TRAY.md)"
  end
  return self
end

-- Start the tray's own thread, once. Returns true, or false and why.
function Tray:_thread()
  if self.thread then return true end
  if not (love and love.thread and love.thread.newThread) then return false, "love.thread is needed" end
  local source = worker_source()
  if not source then return false, "the tray worker " .. WORKER .. " is missing" end
  self.requests, self.replies = love.thread.newChannel(), love.thread.newChannel()
  self.thread = love.thread.newThread(source)
  self.thread:start(self.requests, self.replies, package.path)
  return true
end

function Tray:_send(command, fields)
  if self.state ~= "starting" and self.state ~= "ready" then return end
  self.sent = self.sent + 1
  self.requests:push({ op = "send", line = Protocol.command(command, fields) })
end

--- Whether a tray can be shown here: true | false, or nil while that is not known. The first
--- call starts a probe on the tray's thread (the helper with `--probe`); `update` collects it.
--- `status().reason` says why not.
function Tray:available()
  if self.known == nil and not self.probing then
    local ok, why = self:_thread()
    if not ok then
      self.known, self.reason = false, why
    else
      self.probing = true
      self.requests:push({ op = "probe", helper = self.helper, platform = self.platform })
    end
  end
  return self.known
end

--- Start the helper and send it the icon, tooltip, title, menu and visibility. Returns true,
--- or false and why (no helper for this platform, no thread). A helper that cannot show a
--- tray starts and then exits: `update` reports it as an `exited` event.
function Tray:start()
  if self.state == "starting" or self.state == "ready" then return true end
  if self.known == false and not self.helper and self.platform ~= "linux" then return false, self.reason end
  local ok, why = self:_thread()
  if not ok then
    self.state, self.error = "dead", why
    return false, why
  end
  self.state, self.error, self.code, self.backend, self.pid = "starting", nil, nil, nil, nil
  self.stopping = false
  self.requests:push({ op = "start", helper = self.helper, platform = self.platform, id = self.id,
    grace = self.grace })
  local d = self.desired
  self:_send("set", { icon = d.icon, tooltip = d.tooltip, title = d.title })
  self:_send("menu", { items = d.menu })
  if not d.visible then self:_send("hide") end
  return true
end

--- Change any of `icon`, `tooltip`, `title` ({ icon = ..., tooltip = ... }).
function Tray:set(fields)
  assert(type(fields) == "table", "tray:set needs a table of icon, tooltip, title")
  local changed = {}
  for _, key in ipairs({ "icon", "tooltip", "title" }) do
    if fields[key] ~= nil then
      assert(type(fields[key]) == "string", "tray:set: " .. key .. " must be a string")
      self.desired[key], changed[key] = fields[key], fields[key]
    end
  end
  self:_send("set", changed)
end

--- Replace the menu: a list of { id, label, enabled, checked } and { separator = true }.
--- A chosen item comes back from `update` as { type = "chosen", id }. Checked items are
--- not toggled by the helper: the program owns the value and sends the menu again.
function Tray:set_menu(items)
  self.desired.menu = Protocol.menu(items)
  self:_send("menu", { items = self.desired.menu })
end

--- Show the icon (after `hide`).
function Tray:show()
  self.desired.visible = true
  self:_send("show")
end

--- Take the icon out of the tray; the helper keeps running and `show` brings it back.
function Tray:hide()
  self.desired.visible = false
  self:_send("hide")
end

local function exited_reason(event)
  local stderr = type(event.stderr) == "string" and event.stderr:gsub("%s+$", "") or ""
  local last = stderr:match("([^\n]+)$")
  if event.code == 0 then return "the tray helper exited" end
  return "the tray helper exited with code " .. tostring(event.code) .. (last and (": " .. last) or "")
end

--- Collect what the helper said. Call once per frame. Returns a list of events (see the
--- header); empty when nothing happened.
function Tray:update()
  local events = {}
  if not self.replies then return events end
  local running = self.thread:isRunning()
  while true do
    local reply = self.replies:pop()
    if not reply then break end
    if reply.kind == "probe" then
      self.probing, self.known = false, reply.ok == true
      self.reason = nil
      if not reply.ok then self.reason = reply.reason end
      if reply.ok then self.probe_backend = reply.backend end
    elseif reply.kind == "failed" then
      self.state, self.error = "dead", reply.error
      events[#events + 1] = { type = "exited", reason = reply.error, expected = false }
      self.log("tray", { event = "failed", error = reply.error })
    elseif reply.kind == "unsent" then
      self.unsent = self.unsent + 1
    elseif reply.kind == "malformed" then
      self.malformed = self.malformed + 1
      self.log("tray", { event = "malformed", why = reply.why, line = reply.line })
    elseif reply.kind == "stopped" then
      if self.state ~= "dead" then self.state = "stopped" end
    elseif reply.kind == "event" then
      local e = reply.event
      if e.event == "ready" then
        self.state, self.backend, self.pid = "ready", e.backend, e.pid
        events[#events + 1] = { type = "ready", backend = e.backend, pid = e.pid }
      elseif e.event == "activated" then
        events[#events + 1] = { type = "activated" }
      elseif e.event == "chosen" then
        events[#events + 1] = { type = "chosen", id = e.id }
      elseif e.event == "applied" then
        local cmd = tostring(e.cmd)
        self.applied[cmd] = (self.applied[cmd] or 0) + 1
      elseif e.event == "error" then
        self.error = e.message
        events[#events + 1] = { type = "error", message = e.message, fatal = e.fatal == true }
        self.log("tray", { event = "helper_error", message = e.message })
      elseif e.event == "exited" then
        local expected = self.stopping
        self.code = e.code
        self.state = expected and "stopped" or "dead"
        local reason = exited_reason(e)
        if not expected then self.error = self.error or reason end
        events[#events + 1] = { type = "exited", code = e.code, reason = reason, expected = expected }
        if not expected then self.log("tray", { event = "exited", code = e.code, reason = reason }) end
      end
    end
  end
  if not running and not self.stopping and (self.state == "starting" or self.state == "ready") then
    local why = "the tray thread stopped: " .. tostring(self.thread:getError() or "it ended")
    self.state, self.error = "dead", why
    events[#events + 1] = { type = "exited", reason = why, expected = false }
  end
  if not running and self.probing then
    self.probing, self.known, self.reason = false, false, "the tray thread stopped"
  end
  return events
end

--- The tray as data, for an agent or a status line: state ("idle" | "starting" | "ready" |
--- "dead" | "stopped"), available, reason, backend, pid, error, code, applied (count per
--- command the helper confirmed), sent, unsent, malformed, visible, menu (item count).
function Tray:status()
  return {
    state = self.state, available = self.known, reason = self.reason, backend = self.backend,
    pid = self.pid, error = self.error, code = self.code, sent = self.sent, unsent = self.unsent,
    malformed = self.malformed, visible = self.desired.visible, menu = #self.desired.menu,
    applied = { set = self.applied.set, menu = self.applied.menu, show = self.applied.show, hide = self.applied.hide },
  }
end

--- Stop the helper (it is told to quit, then killed after `opts.grace`), keeping the thread
--- for a later `start`. Its `exited` event comes from `update` with expected = true.
function Tray:stop()
  if not self.thread or (self.state ~= "starting" and self.state ~= "ready") then return end
  self.stopping = true
  self.requests:push({ op = "stop", grace = self.grace })
end

--- On quit: stop the helper and end the thread, waiting at most `timeout` seconds (default
--- grace + 2). Returns the events from the last update and whether the thread ended.
function Tray:shutdown(timeout)
  if not self.thread then return {}, true end
  self.stopping = true
  self.requests:push({ op = "quit", grace = self.grace })
  local deadline = love.timer.getTime() + (timeout or (self.grace + 2))
  while self.thread:isRunning() and love.timer.getTime() < deadline do
    love.timer.sleep(0.005)
  end
  local ended = not self.thread:isRunning()
  local events = self:update()
  if self.state == "starting" or self.state == "ready" then self.state = "stopped" end
  if ended then self.thread, self.requests, self.replies = nil, nil, nil end
  return events, ended
end

return Tray
