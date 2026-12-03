-- Driving a window that lives in another process.
--
-- A second OS window is a second LÖVE process (`procwindow.lua`): its own heap, its own `Ui`, its own
-- menus. A plan running in one process cannot call into the other, so the two talk through the a11y
-- bridge's two files:
--
--   <prefix>.json            the child publishes its semantic tree, plus `ack` for the last request
--   <prefix>.actions.jsonl   the driver appends one request per line: { seq, id, action, value }
--
-- This module has both halves.
--
--   remote.verbs   the child's extra verbs (`key`, `type`, `scroll`, `click`, `click_at`, `move`, `tap`,
--                  `drag`, `shot`, `quit`) on top of the
--                  accessibility actions `ui:action` already knows (`press`, `focus`, `set_value`,
--                  `increment`, `decrement`). `a11y.install` uses them; nothing else needs to.
--   remote.new     the driver's handle on one child: the same method names as `automation.Bot`
--                  (`click`, `type`, `key`, `check`, `shot`, `menu`, ...), so `drive` runs a step against
--                  the parent window or a child with one code path, and a menu in a child is exercised by
--                  the same `automation.press_menu` as a menu in the parent.
--
-- ONE REQUEST IN FLIGHT per window. `send` waits for its acknowledgement before it returns, and the child
-- reports only the latest one. The ack is published a few frames after the request is applied (`a11y.SETTLE`),
-- because a click resolves on the frame after it is queued and a dropdown's items exist a frame after that:
-- when `send` returns, the tree you read next already shows the result. That is what makes a step on another
-- process deterministic instead of a race.
--
-- The files are the capability: anyone who can write the actions file can press, type and write a PNG as
-- this user. Keep the directory private (mode 0700); `/tmp` is for demos.

local automation = require("modules.core.automation")
local fileio = require("modules.core.fileio")
local json = require("modules.core.json")
local log = require("modules.core.log")

local remote = {}

local function queue(ui, event)
  event.source = event.source or "agent"
  ui:queue_event(event)
end

-- -- the child's half ------------------------------------------------------

remote.verbs = {}

function remote.verbs.key(ui, event)
  local name, mods = automation.parse_key(event.value)
  if type(name) ~= "string" or name == "" then return false, "key needs a key name, e.g. \"esc\" or \"ctrl+s\"" end
  queue(ui, { type = "key", key = name, mods = mods })
  return true
end

remote.verbs["type"] = function(ui, event)
  queue(ui, { type = "text", text = tostring(event.value or "") })
  return true
end

function remote.verbs.scroll(ui, event)
  local x, y = ui.pointer.x, ui.pointer.y
  if event.id ~= nil then
    local zone = ui:find_zone(event.id)
    if not zone then return false, "no element '" .. tostring(event.id) .. "' to scroll" end
    x, y = zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h / 2
  end
  queue(ui, { type = "wheel", x = x, y = y, dx = 0, dy = tonumber(event.value) or 0 })
  return true
end

--- Where a gesture lands: `{ id = ... }` is that element's centre, `{ x =, y = }` a point in the
--- child's own coordinates. Returns x, y, or nil and why.
local function point_of(ui, spec)
  if type(spec) ~= "table" then return nil, nil, "a point is { id = ... } or { x = ..., y = ... }" end
  if spec.id ~= nil then
    local zone = ui:find_zone(spec.id)
    if not zone then return nil, nil, "no element '" .. tostring(spec.id) .. "'" end
    return zone.rect.x + zone.rect.w / 2, zone.rect.y + zone.rect.h / 2
  end
  local x, y = tonumber(spec.x), tonumber(spec.y)
  if not x or not y then return nil, nil, "a point needs numeric x and y" end
  return x, y
end

--- A mouse click, with whatever button and modifiers the driver asked for: on the element `id`
--- (`click`) or at `value.x, value.y` (`click_at`). Down on one frame, up on the next, the same
--- frames `Bot:click` uses.
local function pointer_click(ui, event, reply)
  local value = type(event.value) == "table" and event.value or {}
  local x, y, why = point_of(ui, event.id ~= nil and { id = event.id } or value)
  if not x then return false, why end
  local button, mods = tonumber(value.button) or 1, value.mods
  reply.sequence({
    { { type = "pointer_move", x = x, y = y, mods = mods },
      { type = "pointer_down", x = x, y = y, button = button, mods = mods } },
    { { type = "pointer_up", x = x, y = y, button = button, mods = mods } },
  })
  return true
end

remote.verbs.click = pointer_click
remote.verbs.click_at = pointer_click

function remote.verbs.move(ui, event, reply)
  local x, y, why = point_of(ui, event.value)
  if not x then return false, why end
  reply.sequence({ { { type = "pointer_move", x = x, y = y } } })
  return true
end

--- A touch, not a mouse: `ui:is_touch()` is true for it, as for a finger on the real screen.
function remote.verbs.tap(ui, event, reply)
  local x, y, why = point_of(ui, { id = event.id })
  if not x then return false, why end
  reply.sequence({
    { { type = "touch_down", id = 1, x = x, y = y, touch = true } },
    { { type = "touch_up", id = 1, x = x, y = y, touch = true } },
  })
  return true
end

--- Press at `value.from`, move to `value.to`, release there. Each end is a point spec.
function remote.verbs.drag(ui, event, reply)
  local value = type(event.value) == "table" and event.value or {}
  local from_x, from_y, from_why = point_of(ui, value.from)
  if not from_x then return false, "drag from: " .. from_why end
  local to_x, to_y, to_why = point_of(ui, value.to)
  if not to_x then return false, "drag to: " .. to_why end
  local button, mods = tonumber(value.button) or 1, value.mods
  reply.sequence({
    { { type = "pointer_move", x = from_x, y = from_y, mods = mods },
      { type = "pointer_down", x = from_x, y = from_y, button = button, mods = mods } },
    { { type = "pointer_move", x = to_x, y = to_y, mods = mods } },
    { { type = "pointer_up", x = to_x, y = to_y, button = button, mods = mods } },
  })
  return true
end

--- A screenshot is asynchronous: the host writes it between frames. The reply is held (`reply.waiting`)
--- until the write is confirmed, so the driver is told the file exists, not that it was requested.
function remote.verbs.shot(ui, event, reply)
  local path = event.value
  if not fileio.is_absolute(path) then
    return false, "shot needs an absolute path, got " .. tostring(path)
  end
  if not ui.backend.capture then return false, "the backend cannot capture a screenshot" end
  reply.waiting = true
  ui.backend.capture(path, function(ok)
    reply.finish(ok == true, ok and nil or ("the host did not write " .. path))
  end)
  return true
end

--- End the process. There is no acknowledgement to wait for: the window is gone.
function remote.verbs.quit(ui, event)
  if not ui.backend.quit then return false, "the backend cannot quit" end
  local code = tonumber(event.value) or 0
  -- This is how a driven window ends, so it logs its own exit like every other way out (`host.start`'s quit).
  log.info("exit", { code = code, reason = "quit requested by a driver" })
  ui.backend.quit(code)
  return true
end

-- -- the driver's half -----------------------------------------------------

local Remote = {}
Remote.__index = Remote

--- A handle on one child window.
---   bot      the parent's `automation.Bot`: it steps frames while we wait, and keeps the trace
---   name     what the plan calls this window
---   prefix   the child's `--a11y` prefix (`a11y.paths` derives the two files); or give `snapshot` + `actions`
---   timeout  seconds to wait for any one reply (default 10)
---   now      a clock in seconds (default `os.time`), injectable so a timeout is provable
---   pump     called once per wait iteration; a spec uses it to run the child's frame in-process
function remote.new(opts)
  assert(opts and opts.bot, "remote.new needs the parent bot")
  local snapshot, actions = opts.snapshot, opts.actions
  if opts.prefix then
    snapshot, actions = opts.prefix .. ".json", opts.prefix .. ".actions.jsonl"
  end
  assert(snapshot and actions, "remote.new needs a prefix, or a snapshot and an actions path")
  local self = setmetatable({
    bot = opts.bot,
    name = opts.name or "window",
    snapshot_path = snapshot,
    actions_path = actions,
    timeout = opts.timeout or 10,
    now = opts.now or os.time,
    pump = opts.pump,
    seq = 0,
  }, Remote)
  -- A stale snapshot from an earlier run must not satisfy this run's first wait: number from past its ack.
  local stale = self:read()
  if stale and type(stale.ack) == "table" and tonumber(stale.ack.seq) then
    self.seq = tonumber(stale.ack.seq)
  end
  return self
end

--- The child's latest published document, or nil if it has published nothing readable yet.
function Remote:read()
  local text = fileio.read_all(self.snapshot_path)
  if not text then return nil end
  local ok, document = pcall(json.decode, text)
  if ok and type(document) == "table" then return document end
  return nil
end

function Remote:record(action, detail)
  detail = detail or {}
  detail.window = self.name
  return self.bot:record(action, detail)
end

--- Step the parent's frames until `predicate(document)` holds. Returns the document, or nil and why.
function Remote:wait_for(predicate, what, timeout)
  local started = self.now()
  local limit = timeout or self.timeout
  while true do
    local document = self:read()
    if document and predicate(document) then return document end
    if self.now() - started > limit then
      return nil, string.format("window '%s': timed out after %ss waiting for %s "
        .. "(is it running with `--a11y %s`?)", self.name, tostring(limit), what,
        (self.snapshot_path:gsub("%.json$", "")))
    end
    self.bot:step(1)
    if self.pump then self.pump() end
  end
end

--- Wait for the child's first snapshot: it is up, drawn, and has a tree.
function Remote:ready(timeout)
  local document, why = self:wait_for(function(doc)
    return type(doc.nodes) == "table" and #doc.nodes > 0
  end, "its first snapshot", timeout)
  if not document then error(why, 0) end
  return document
end

--- Send one request and wait for its acknowledgement. Returns true, or false and the child's reason.
--- Raises when the child never answers, because that is a broken plan, not a refused step.
function Remote:call(action, id, value)
  self.seq = self.seq + 1
  local seq = self.seq
  local line = json.encode({ seq = seq, id = id, action = action, value = value })
  if not fileio.append_line(self.actions_path, line) then
    error("window '" .. self.name .. "': cannot write " .. self.actions_path, 0)
  end
  local document, why = self:wait_for(function(doc)
    return type(doc.ack) == "table" and (tonumber(doc.ack.seq) or -1) >= seq
  end, "'" .. action .. "' to be acknowledged")
  if not document then
    log.error("remote", { window = self.name, verb = action, seq = seq, ok = false, error = why })
    error(why, 0)
  end
  local ok = document.ack.ok == true
  self:record("remote", { verb = action, target = id, ok = ok, reason = document.ack.error })
  log.info("remote", { window = self.name, verb = action, target = id, seq = seq, ok = ok,
    reason = document.ack.error })
  if not ok then return false, document.ack.error or "refused" end
  return true
end

--- `call` that raises on a refusal, for the Bot-shaped methods that return `self`.
function Remote:must(action, id, value)
  local ok, why = self:call(action, id, value)
  if not ok then error("window '" .. self.name .. "': " .. tostring(why), 0) end
  return self
end

-- -- the Bot-shaped surface ------------------------------------------------

function Remote:nodes()
  local document = self:read()
  if not document then
    error("window '" .. self.name .. "' has published no snapshot: " .. self.snapshot_path, 0)
  end
  return document.nodes or {}
end

function Remote:describe()
  local document = self:read() or {}
  return { focus = document.focus, nodes = document.nodes or {}, ack = document.ack }
end

function Remote:find(selector)
  return automation.find_in(self:nodes(), selector)
end

function Remote:require(selector)
  local nodes = self:nodes()
  local node = automation.find_in(nodes, selector)
  if not node then
    error(string.format("window '%s': no element matches %s; there is: %s", self.name,
      tostring(selector), automation.candidates(nodes)), 0)
  end
  return node
end

function Remote:check(selector, expect)
  return automation.check_node(self:find(selector), selector, expect)
end

--- A click on the element's centre, in the child. A plain left click is the accessibility `press` (what a
--- screen reader does); a click with modifiers or another button is a real pointer gesture in the child, so
--- ctrl-click selects a row there exactly as it would here.
function Remote:click(selector, opts)
  local id = self:require(selector).id
  if opts and ((opts.button ~= nil and opts.button ~= 1) or (opts.mods and next(opts.mods) ~= nil)) then
    return self:must("click", id, { button = opts.button or 1, mods = opts.mods })
  end
  return self:must("press", id)
end

--- A click at a point in the child's coordinates.
function Remote:click_at(x, y, opts)
  opts = opts or {}
  return self:must("click_at", nil, { x = x, y = y, button = opts.button or 1, mods = opts.mods })
end

function Remote:move(x, y)
  return self:must("move", nil, { x = x, y = y })
end

function Remote:tap(selector)
  return self:must("tap", self:require(selector).id)
end

--- Press on `from`, move to `to`, release. Each is a selector or an `{ x =, y = }` point in the child.
--- opts: button (default 1), mods.
function Remote:drag(from, to, opts)
  opts = opts or {}
  local function spec(where)
    if type(where) == "table" and where.x then return { x = where.x, y = where.y } end
    return { id = self:require(where).id }
  end
  return self:must("drag", nil, { from = spec(from), to = spec(to), button = opts.button,
    mods = opts.mods })
end

function Remote:focus(selector)
  return self:must("focus", self:require(selector).id)
end

function Remote:type(text)
  return self:must("type", nil, tostring(text))
end

local function key_spec(key, mods)
  if type(key) == "table" then
    mods = key
    key = key.key
  end
  local parts = {}
  for _, name in ipairs({ "ctrl", "alt", "shift", "cmd", "mod" }) do
    if mods and mods[name] then parts[#parts + 1] = name end
  end
  parts[#parts + 1] = tostring(key)
  return table.concat(parts, "+")
end

function Remote:key(key, mods)
  return self:must("key", nil, key_spec(key, mods))
end

function Remote:scroll(dy, target)
  return self:must("scroll", target and self:require(target).id or nil, dy)
end

--- An accessibility action (press, set_value, increment, decrement, focus). Returns true when accepted.
function Remote:action(selector, verb, value)
  local ok = self:call(verb, self:require(selector).id, value)
  return ok == true
end

function Remote:shot(path)
  self.shot_error = nil
  local ok, why = self:call("shot", nil, path)
  if not ok then
    self.shot_error = why
    return false
  end
  self.bot.shots[#self.bot.shots + 1] = { path = path, ok = true, window = self.name }
  return true
end

function Remote:menu(path)
  return automation.press_menu(self, path)
end

function Remote:menus()
  local tree = automation.list_menus(self)
  self:record("menus", { menus = tree })
  return tree
end

--- Ask the child to exit. No acknowledgement: there is nobody left to send one. Once is enough, so a second
--- call (a plan's `quit_window`, then the end-of-plan close) does not send another.
function Remote:quit(code)
  if self.quit_sent then return self end
  self.quit_sent = true
  fileio.append_line(self.actions_path, json.encode({ action = "quit", value = code or 0 }))
  self:record("remote", { verb = "quit", ok = true })
  return self
end

-- Parent-window time passes in the parent; a child's timers are the child's.
function Remote:wait(seconds)
  self.bot:wait(seconds)
  return self
end

return remote
