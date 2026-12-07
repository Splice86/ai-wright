-- Audit: record what a person actually did, in semantic UI terms.
--
-- A normal accessibility bridge and a plan runner both know how to act on a Ui. This module is
-- the other direction: attach it to a Ui and it writes down clicks, typing, keys, scrolling,
-- focus changes and accessibility actions as replayable steps. The output can be read by a
-- person, fed to an agent as context, or turned into a drive.lua plan for regression testing.
--
--   local audit = require("modules.core.audit").new({ ui = ui, program = "editor" })
--   audit:install()
--   -- ... the user works ...
--   audit:write(".ai-wright/run/user.jsonl")      -- one JSON object per step
--   local plan = audit:plan({ name = "user session" })
--   audit:save_plan("plans/replay.json", { name = "user session" })
--
-- It never blocks input, never throws, and never stores screenshots by itself. Call
-- `audit:mark(kind, name, data)` for program-level facts, and `audit:snapshot()` for a current
-- description. What is typed into a field marked `secret` (a password field) is always recorded as
-- "<secret>", and its character keys as "*"; a redactor may be supplied for other secrets.
--
-- Each step says who took it (`source`: "human", "agent" for automation and the agent's tools,
-- "program" for a value the program changed on its own, "system"), and carries a `seq` that only grows,
-- so `audit:since(cursor)` hands a poller every step after its last look exactly once. Besides
-- clicks, typing, keys, scrolling and focus it records `change` (a checkbox, switch, slider,
-- spinbutton or select took a new value; a row, tab, radio or tree item became selected),
-- `gesture` (a finger's tap, swipe, touch_drag, long_press, or two fingers' pinch / rotate) and
-- `layer_open` / `layer_close` (a menu, dialog or window). With `opts.stamp` every step
-- carries `clock` (the dev layer's wall/uptime/frame/program block) in place of `frame`, `at`, `ms`.
--
-- `audit:watch(match, fn)` calls `fn(step, watch)` for every step that matches, which is how a
-- program feeds what the person did straight into something that reacts (an in-program model, a
-- tutorial): `{ id =, id_prefix =, role =, label =, action =, value =, gesture = }`. The agent's
-- own steps are skipped unless the watch says `agent = true`, so a reaction cannot feed itself.
local json = require("modules.core.json")
local fileio = require("modules.core.fileio")
local utf8x = require("modules.core.utf8x")

local Audit = {}
Audit.__index = Audit

local function now()
  return os.time()
end

local function safe_json(value)
  local ok, text = pcall(json.encode, value)
  if ok then return text end
  return '"<unencodable>"'
end

--- opts.ui (required), opts.program, opts.source, opts.path, opts.clock, opts.redact,
--- opts.max_steps, opts.stamp () -> clock table, put on every step as `clock`, opts.run (the cursor's
--- run id; default: one made for this audit, so a cursor from an earlier process is never taken for this one's)
---   redact: function(kind, text, id) -> text   applied before recording to typed/pasted
---     text (kind "text") and to a string value set by an accessibility action (kind
---     "value", with the target id)
---   max_steps: the most steps kept (default 10000); past it the oldest step is dropped and
---     counted in `audit.dropped`
-- An id no other audit (in this process or an earlier one) has had: the time and a table's address.
local function new_run()
  return string.format("%x%s%x", os.time(), (tostring({}):match("0x0*(%x+)") or "0"), math.floor(os.clock() * 1e6) % 0x10000)
end

function Audit.new(opts)
  opts = opts or {}
  return setmetatable({
    run = opts.run and tostring(opts.run) or new_run(),
    ui = assert(opts.ui, "Audit.new needs a ui"),
    program = opts.program or opts.app or "program",  -- opts.app: the deprecated name of opts.program
    source = opts.source or "human",
    clock = opts.clock or now,
    path = opts.path,
    redact = opts.redact,
    steps = {},
    max_steps = math.max(1, tonumber(opts.max_steps) or 10000),
    dropped = 0,
    seq = 0,
    frame = 0,
    last_focus = opts.ui.focus,
    installed = false,
    started = (opts.clock or now)(),
    stamp = opts.stamp,
    watches = {},
    watch_seq = 0,
    values = {},          -- control id -> its last value (or selected), to see a change
    layer_ids = nil,      -- layer ids of the last frame
    touch = nil,          -- the fingers of a gesture in progress
    batch = {},           -- who sent the pointer events this frame will take: { human =, agent = }
    agent_acting = 0,     -- > 0 while an agent step is playing out (`modules.core.dev.act`)
  }, Audit)
end

local SOURCE_DEFAULT = "human"

local deliver

local function emit(self, step)
  self.seq = self.seq + 1
  step.seq = self.seq
  step.source = step.source or self.source or SOURCE_DEFAULT
  local stamped, clock = false, nil
  if self.stamp then stamped, clock = pcall(self.stamp) end
  if stamped and type(clock) == "table" then
    step.clock = clock                     -- one time block, the same as every other record's
  else
    step.frame = step.frame or self.frame
    step.at = os.date("!%Y-%m-%dT%H:%M:%SZ")
    step.ms = math.floor(((self.clock or now)() - self.started) * 1000)
  end
  self.steps[#self.steps + 1] = step
  while #self.steps > self.max_steps do
    table.remove(self.steps, 1)
    self.dropped = self.dropped + 1
  end
  if next(self.watches) ~= nil then deliver(self, step) end
  return step
end

-- Who caused what the frame shows: the agent while one of its steps plays out, else the person.
local function acting(self)
  return (self.agent_acting or 0) > 0 and "agent" or (self.source or SOURCE_DEFAULT)
end

-- A zone's role and label for a step about it.
local function describe_target(self, step, id)
  if id == nil then return step end
  local zone = self.ui.find_zone and self.ui:find_zone(id)
  if zone then
    step.role = zone.role
    if zone.label ~= nil then step.label = tostring(zone.label) end
  end
  return step
end

local function text_of(self, value)
  value = tostring(value or "")
  if self.redact then
    local ok, redacted = pcall(self.redact, "text", value)
    if ok and redacted ~= nil then value = tostring(redacted) end
  end
  return value
end

--- Record a program-level fact that is not an input event. Safe to call at any time.
function Audit:mark(kind, name, data)
  return emit(self, { action = "note", kind = kind or "program", name = name, data = data,
    source = kind == "agent" and "agent" or nil })
end

--- Record a fact that is a step of its own kind (`action`), such as an "error" the dev layer saw.
--- `fields` are copied in; `source` defaults to "system". Returns the step.
function Audit:fact(action, fields)
  local step = { action = action, source = "system" }
  for key, value in pairs(fields or {}) do step[key] = value end
  return emit(self, step)
end

--- The steps after `cursor`, oldest first, at most `limit` (default 50). A cursor is "run:seq" (what the
--- last call returned: this audit's run id and a step's `seq`); a bare `seq` number is taken as this
--- audit's; 0 or nil is the oldest kept. Returns { steps, cursor, more?, missed?, reset? }: pass `cursor`
--- back next time; `more` means call again now; `missed` counts steps dropped past `max_steps` before
--- they were read; `reset` means the cursor was from another run (the program restarted) or from before a
--- `clear`, so it starts over from the oldest step kept.
function Audit:since(cursor, limit)
  limit = math.max(1, tonumber(limit) or 50)
  local out = { steps = {} }
  local run, seq = nil, nil
  if type(cursor) == "string" then run, seq = cursor:match("^(.*):(%d+)$") end
  if run then
    cursor = tonumber(seq)
    if run ~= self.run then
      out.reset = true
      cursor = 0
    end
  else
    cursor = tonumber(cursor) or 0
  end
  if cursor > self.seq then
    out.reset = true
    cursor = 0
  end
  local first = self.steps[1]
  if first and self.dropped > 0 and first.seq > cursor + 1 then out.missed = first.seq - cursor - 1 end
  for _, step in ipairs(self.steps) do
    if step.seq > cursor then
      if #out.steps >= limit then out.more = true break end
      out.steps[#out.steps + 1] = step
    end
  end
  local last = #out.steps > 0 and out.steps[#out.steps].seq or math.max(cursor, out.reset and self.seq or cursor)
  out.cursor = self.run .. ":" .. last
  return out
end

-- -- watches ---------------------------------------------------------------

local ALIASES = { press = "click", click = "click", ["a11y"] = "a11y" }

local function contains(haystack, needle)
  return haystack ~= nil and tostring(haystack):lower():find(tostring(needle):lower(), 1, true) ~= nil
end

--- Does `step` match `match`? Every field given must hold: action (or kind; "press" is a click),
--- id (exact), id_prefix, role, label (a case-insensitive part of it), value, gesture, source.
function Audit.matches(match, step)
  if type(match) ~= "table" then return true end
  local action = match.action or match.kind
  if action ~= nil and (ALIASES[action] or action) ~= step.action then return false end
  if match.id ~= nil and tostring(step.target) ~= tostring(match.id) then return false end
  if match.id_prefix ~= nil then
    local prefix = tostring(match.id_prefix)
    if step.target == nil or tostring(step.target):sub(1, #prefix) ~= prefix then return false end
  end
  if match.role ~= nil and step.role ~= match.role then return false end
  if match.label ~= nil and not contains(step.label, match.label) then return false end
  if match.value ~= nil then
    local value = step.value
    if value == nil and step.selected ~= nil then value = step.selected end
    if value ~= match.value and tostring(value) ~= tostring(match.value) then return false end
  end
  if match.gesture ~= nil and step.gesture ~= match.gesture then return false end
  local source = match.source
  if source == "app" then source = "program" end  -- the deprecated name of the source "program"
  if source ~= nil and step.source ~= source then return false end
  return true
end

--- Call `fn(step, watch)` for every step that matches `match` (see `Audit.matches`).
--- opts.once (remove after the first hit), opts.cooldown (seconds between hits), opts.agent (also
--- the agent's own steps; default false), opts.note (kept on the watch). Returns the watch's id.
--- `fn` runs when the step is recorded (inside the frame's input handling), in a pcall.
function Audit:watch(match, fn, opts)
  assert(type(fn) == "function", "audit:watch needs a function")
  opts = opts or {}
  self.watch_seq = self.watch_seq + 1
  local id = opts.id or ("w" .. self.watch_seq)
  self.watches[id] = { id = id, match = match or {}, fn = fn, once = opts.once == true,
    cooldown = tonumber(opts.cooldown), agent = opts.agent == true, note = opts.note, hits = 0,
    order = self.watch_seq }
  return id
end

--- Stop a watch. Returns true when there was one.
function Audit:unwatch(id)
  local had = self.watches[id] ~= nil
  self.watches[id] = nil
  return had
end

local function seconds_of(self, step)
  if type(step.clock) == "table" and type(step.clock.uptime) == "number" then return step.clock.uptime end
  return (self.clock or now)()
end

deliver = function(self, step)
  local due = {}
  for _, watch in pairs(self.watches) do
    if (watch.agent or step.source ~= "agent") and Audit.matches(watch.match, step) then
      local at = seconds_of(self, step)
      if not (watch.cooldown and watch.last_at and at - watch.last_at < watch.cooldown) then
        due[#due + 1] = watch
      end
    end
  end
  table.sort(due, function(a, b) return a.order < b.order end)
  for _, watch in ipairs(due) do
    watch.hits = watch.hits + 1
    watch.last_at = seconds_of(self, step)
    if watch.once then self.watches[watch.id] = nil end
    pcall(watch.fn, step, watch)
  end
end

--- Current semantic description (same shape as automation.Bot:describe).
function Audit:snapshot()
  local inspect = require("modules.core.inspect")
  return {
    frame = self.frame,
    focus = self.ui.focus,
    width = self.ui.width,
    height = self.ui.height,
    nodes = inspect.semantics(self.ui, self.ui.zones),
  }
end

--- The steps as a drive.lua plan. `opts.name`, `opts.report`, `opts.screenshots`.
function Audit:plan(opts)
  opts = opts or {}
  local steps = {}
  local previous_focus = nil
  for _, step in ipairs(self.steps) do
    local action = step.action
    if action == "click" then
      if step.target then
        local entry = { action = "click", target = "#" .. tostring(step.target) }
        if (step.click_count or 1) > 1 then entry.clicks = step.click_count end
        steps[#steps + 1] = entry
      else
        steps[#steps + 1] = { action = "click_at", x = step.x or 0, y = step.y or 0 }
      end
    elseif action == "type" then
      if step.target and step.target ~= previous_focus then
        steps[#steps + 1] = { action = "focus", target = "#" .. tostring(step.target) }
      end
      steps[#steps + 1] = { action = "type", text = step.text }
      previous_focus = step.target or previous_focus
    elseif action == "key" then
      steps[#steps + 1] = { action = "key", key = step.key }
    elseif action == "scroll" then
      local entry = { action = "scroll", dy = step.dy or 0 }
      if step.target then entry.target = "#" .. tostring(step.target) end
      steps[#steps + 1] = entry
    elseif action == "focus" and step.target then
      steps[#steps + 1] = { action = "focus", target = "#" .. tostring(step.target) }
      previous_focus = step.target
    elseif action == "a11y" then
      local mapped = step.verb == "set_value" and "set_value"
        or step.verb == "increment" and "increment"
        or step.verb == "decrement" and "decrement"
      if mapped and step.target then
        steps[#steps + 1] = { action = mapped, target = "#" .. tostring(step.target), value = step.value }
      end
    elseif action == "note" then
      steps[#steps + 1] = { action = "note", text = tostring(step.name or "") }
    end
  end
  local plan = { name = opts.name or "audited session", steps = steps }
  if opts.report then plan.report = opts.report end
  if opts.screenshots then plan.screenshots = opts.screenshots end
  return plan
end

--- Write one JSON object per step. Uses atomic replacement at the end, so a reader never sees
--- a half-written report.
function Audit:write(path)
  path = path or self.path
  if not path then return false, "no audit path" end
  local lines = {}
  for _, step in ipairs(self.steps) do lines[#lines + 1] = safe_json(step) end
  local text = table.concat(lines, "\n")
  if text ~= "" then text = text .. "\n" end
  local ok, err = fileio.write_atomic(path, text)
  if ok then self.path = path end
  return ok, err
end

--- Write a drive.lua plan. The path must be absolute or relative to the process cwd.
function Audit:save_plan(path, opts)
  local plan = self:plan(opts)
  return fileio.write_atomic(path, safe_json(plan) .. "\n"), plan
end

--- Recent steps, newest last, bounded for a context packet.
function Audit:recent(limit)
  local out = {}
  local first = math.max(1, #self.steps - (limit or 40) + 1)
  for index = first, #self.steps do out[#out + 1] = self.steps[index] end
  return out
end

--- Forget every recorded step and restart the step sequence at 1 (and `dropped` at 0), under a new run id,
--- so an older cursor reads as `reset`. Stays installed. Returns self.
function Audit:clear()
  self.run = new_run()
  self.steps = {}
  self.dropped = 0
  self.seq = 0
  return self
end

--- Attach to the Ui. Wraps queue_event, begin_frame and action once; safe to call twice.
function Audit:install()
  if self.installed then return self end
  assert(self.ui and not self.ui._audit, "this Ui already has an audit")
  local audit = self
  local ui = self.ui
  ui._audit = audit

  local queue_event = ui.queue_event
  function ui:queue_event(event)
    audit:on_event(event)
    return queue_event(self, event)
  end

  local begin_frame = ui.begin_frame
  function ui:begin_frame(dt)
    local result = begin_frame(self, dt)
    audit.frame = self.frame or (audit.frame + 1)
    audit:on_frame()
    return result
  end

  local action = ui.action
  function ui:action(id, verb, value)
    audit:on_action(id, verb, value)
    return action(self, id, verb, value)
  end

  self.installed = true
  self.last_focus = ui.focus
  emit(self, { action = "session", program = self.program, width = ui.width, height = ui.height })
  return self
end

-- The topmost zone under a point in the last frame drawn to the end (inside a frame, the one before).
local function zone_at(ui, x, y)
  local zones = ui.in_frame and ui.prev_zones or ui.zones
  for index = #(zones or {}), 1, -1 do
    local r = zones[index].rect
    if r and x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h then return zones[index] end
  end
  return nil
end

-- The fingers of one gesture, from the first down to the last up, as one step.
local function track_touch(self, event)
  local touch = self.touch
  local now_t = self.ui.time or 0
  if event.type == "touch_down" then
    if not touch then
      local zone = zone_at(self.ui, event.x, event.y)
      touch = { fingers = {}, count = 0, max = 0, at = now_t, x = event.x, y = event.y,
        target = zone and zone.id, source = event.source }
      self.touch = touch
    end
    if not touch.fingers[event.id or 1] then touch.count = touch.count + 1 end
    touch.fingers[event.id or 1] = { x0 = event.x, y0 = event.y, x = event.x, y = event.y }
    touch.max = math.max(touch.max, touch.count)
    if touch.max == 2 then touch.pair = touch.pair or {} end
    return
  end
  if not touch then return end
  local finger = touch.fingers[event.id or 1]
  if not finger then return end
  finger.x, finger.y = event.x or finger.x, event.y or finger.y
  if event.type == "touch_move" then return end
  if not touch.order then
    -- the first two fingers, for a pinch's spread and a rotation's angle
    touch.order = {}
    for _, item in pairs(touch.fingers) do touch.order[#touch.order + 1] = item end
  end
  touch.fingers[event.id or 1] = nil
  touch.count = touch.count - 1
  if touch.count > 0 then return end
  self.touch = nil
  local first = touch.order[1]
  local dx, dy = first.x - first.x0, first.y - first.y0
  local seconds = now_t - touch.at
  local gesture
  if touch.max >= 2 and touch.order[2] then
    local a, b = touch.order[1], touch.order[2]
    local d0 = math.sqrt((b.x0 - a.x0) ^ 2 + (b.y0 - a.y0) ^ 2)
    local d1 = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    local turn = math.atan2(b.y - a.y, b.x - a.x) - math.atan2(b.y0 - a.y0, b.x0 - a.x0)
    turn = (turn + math.pi) % (2 * math.pi) - math.pi
    if math.abs(turn) > 0.2 then gesture = "rotate" elseif math.abs(d1 - d0) > 20 then gesture = "pinch"
    else gesture = "two_finger" end
  else
    local moved = math.sqrt(dx * dx + dy * dy)
    if moved < 16 then gesture = seconds >= 0.55 and "long_press" or "tap"
    else gesture = seconds < 0.35 and "swipe" or "touch_drag" end
  end
  local step = { action = "gesture", gesture = gesture, target = touch.target, x = touch.x, y = touch.y,
    dx = math.floor(dx + 0.5), dy = math.floor(dy + 0.5), seconds = math.floor(seconds * 1000 + 0.5) / 1000,
    fingers = touch.max, source = touch.source }
  emit(self, describe_target(self, step, touch.target))
end

local POINTER = { pointer_down = true, pointer_up = true, wheel = true, touch_down = true, touch_up = true }

--- Called before the Ui dispatches an event. Text/key are semantic at this point; pointer
--- actions are resolved after dispatch, when the router has a zone id. A tagged event keeps
--- its `source` ("agent"), so the agent's typing is not mistaken for the person's.
function Audit:on_event(event)
  if not event or not event.type then return end
  if event.source ~= "agent" then self.human_frame = self.frame end
  if POINTER[event.type] then self.batch[event.source == "agent" and "agent" or "human"] = true end
  -- What goes into a field marked `secret` (a password field) is never written down, whoever types it.
  local focus_zone = (event.type == "text" or event.type == "key") and self.ui.focus ~= nil
    and self.ui.find_zone and self.ui:find_zone(self.ui.focus)
  local secret = focus_zone and focus_zone.secret == true
  if event.type == "touch_down" or event.type == "touch_move" or event.type == "touch_up" then
    track_touch(self, event)
  elseif event.type == "text" then
    local target = self.ui.focus
    local typed = (event.secret or secret) and "<secret>" or text_of(self, event.text)
    emit(self, { action = "type", text = typed, target = target, source = event.source })
  elseif event.type == "key" then
    -- Modifier-only key events are not useful steps.
    local key = tostring(event.key or "")
    -- A character key in a secret field would spell the password out one step at a time.
    if (event.secret or secret) and utf8x.len(key) == 1 then key = "*" end
    if key == "lshift" or key == "rshift" or key == "lctrl" or key == "rctrl"
      or key == "lalt" or key == "ralt" or key == "lgui" or key == "rgui" then return end
    local mods = event.mods or {}
    local prefix = {}
    if mods.ctrl or mods.cmd then prefix[#prefix + 1] = "ctrl" end
    if mods.shift then prefix[#prefix + 1] = "shift" end
    if mods.alt then prefix[#prefix + 1] = "alt" end
    local value = (#prefix > 0 and (table.concat(prefix, "+") .. "+") or "") .. key
    emit(self, { action = "key", key = value, target = self.ui.focus, source = event.source })
  end
end

local VALUE_ROLES = { checkbox = true, switch = true, slider = true, spinbutton = true, combobox = true }
local SELECT_ROLES = { row = true, radio = true, tab = true, treeitem = true }
local NONE = {}

local function plain(value)
  local kind = type(value)
  if kind == "string" or kind == "number" or kind == "boolean" then return value end
  return nil
end

-- A control that took a new value in the frame just drawn, or a layer that opened or closed.
local function watch_frame(self)
  local ui = self.ui
  local source = acting(self)
  if source ~= "agent" and self.frame - (self.human_frame or -100) > 3 then source = "program" end
  for _, zone in ipairs(ui.prev_zones or {}) do
    local role = zone.role
    if VALUE_ROLES[role] then
      local value = nil
      if not zone.secret then value = plain(zone.value) end
      local stored = value == nil and NONE or value
      local old = self.values[zone.id]
      if old ~= nil and old ~= stored then
        local step = { action = "change", target = zone.id, role = role,
          label = zone.label ~= nil and tostring(zone.label) or nil, value = value,
          source = source }
        if old ~= NONE then step.from = old end
        -- A drag moves a slider every frame: the steps of one drag become one.
        local last = self.steps[#self.steps]
        if last and last == self.last_change and last.target == zone.id and last.source == source
          and self.frame - (self.last_change_frame or 0) <= 2 then
          table.remove(self.steps)
          step.from = last.from
        end
        self.last_change, self.last_change_frame = emit(self, step), self.frame
      end
      self.values[zone.id] = stored
    elseif SELECT_ROLES[role] then
      local on = zone.selected == true or zone.value == true
      if on and self.values[zone.id] == false then
        emit(self, { action = "change", target = zone.id, role = role,
          label = zone.label ~= nil and tostring(zone.label) or nil, selected = true, source = source })
      end
      self.values[zone.id] = on
    end
  end
  local ids, order = {}, {}
  for _, layer in ipairs(ui.prev_layers or {}) do
    if not ids[layer.id] then ids[layer.id] = layer; order[#order + 1] = layer end
  end
  if self.layer_ids then
    for _, layer in ipairs(order) do
      if not self.layer_ids[layer.id] then
        emit(self, { action = "layer_open", target = layer.id, modal = layer.capture or nil, source = source })
      end
    end
    for id in pairs(self.layer_ids) do
      if not ids[id] then emit(self, { action = "layer_close", target = id, source = source }) end
    end
  end
  self.layer_ids = ids
end

--- Called after the Ui has dispatched the frame's events and resolved zones. Records clicks, scrolls,
--- focus, then the values and layers that changed in the frame just drawn.
function Audit:on_frame()
  local ui = self.ui
  local batch = self.batch
  self.batch = {}
  local pointer_source = (batch.agent and not batch.human) and "agent" or (self.source or SOURCE_DEFAULT)
  if ui.click_id then
    emit(self, describe_target(self, { action = "click", target = ui.click_id, click_count = ui.click_count or 1,
      source = pointer_source }, ui.click_id))
  elseif ui.click_point and (ui.click_count or 0) > 0 then
    emit(self, { action = "click", x = ui.click_point.x, y = ui.click_point.y,
      click_count = ui.click_count, source = pointer_source })
  elseif ui.right_click_id then
    emit(self, describe_target(self, { action = "click", target = ui.right_click_id, button = 2,
      source = pointer_source }, ui.right_click_id))
  end
  if ui.wheel_id and (tonumber(ui.wheel_dy) or 0) ~= 0 then
    emit(self, { action = "scroll", target = ui.wheel_id, dy = ui.wheel_dy, source = pointer_source })
  end
  local focus = ui.focus
  if focus ~= self.last_focus then
    -- A click already records the same target; the focus step matters for keyboard-only flows.
    if not ui.click_id or ui.click_id ~= focus then
      emit(self, { action = "focus", target = focus,
        source = (batch.agent and not batch.human) and "agent" or acting(self) })
    end
    self.last_focus = focus
  end
  watch_frame(self)
end

--- Record an accessibility action (installed as a wrapper on `ui:action`, called before the
--- Ui performs it) as { action = "a11y", target, verb, value }. A value aimed at a zone
--- marked `secret` (a password field) is recorded as "<redacted>"; any other string value
--- goes through the redactor as redact("value", value, id).
function Audit:on_action(id, verb, value)
  if value ~= nil then
    local zone = id ~= nil and self.ui.find_zone and self.ui:find_zone(id)
    if zone and zone.secret then
      value = "<redacted>"
    elseif type(value) == "string" and self.redact then
      local ok, redacted = pcall(self.redact, "value", value, id)
      if ok and redacted ~= nil then value = tostring(redacted) end
    end
  end
  emit(self, { action = "a11y", target = id, verb = verb, value = value, source = acting(self) })
end

return Audit
