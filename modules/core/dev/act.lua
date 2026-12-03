-- One agent step on the program's interface, through the automation layer, across real frames.
--
-- Behind `program_act`. The steps are `modules.core.automation`'s own (`Bot:click`, `Bot:drag`,
-- `Bot:tap`, `Bot:pinch` ...), so a press is the same pointer events a person makes and a pinch is
-- the same two fingers. The difference is who draws: in a test the bot draws its own frames; here
-- the program does, so the bot's `step` waits for the program's next frame instead of drawing one. The
-- step runs in a coroutine that `Act.advance` resumes once per frame the program has finished.
--
--   local ticket = Act.start(ui, { action = "press", target = "label=Save" }, { audit = audit })
--   -- ... the program draws frames; call Act.advance(ui, ticket) after each ...
--   local result, err = Act.settle(ui, ticket)   -- nil, nil while it is still playing out
--
-- Every event is queued with `source = "agent"`, so a locked window (`modules.core.control`)
-- still takes it and the audit records it as the agent's, not the person's. A target is an exact
-- id, a selector the bot reads ("label=Save", "role=checkbox", { role =, label = }), or { x, y }.
-- A secret (password) field refuses `type` and `set_value` unless `opts.allow_secret`, and what is
-- typed into it is never recorded.
local automation = require("modules.core.automation")
local UiTree = require("modules.core.dev.uitree")

local Act = {}

--- Every action `start` accepts, in a stable order.
Act.ACTIONS = { "press", "click", "set_value", "focus", "type", "key", "scroll", "drag", "hover",
  "tap", "touch_drag", "swipe", "long_press", "pinch", "rotate" }

local KNOWN = {}
for _, name in ipairs(Act.ACTIONS) do KNOWN[name] = true end

-- Actions that may go without a target: they act on the focused control or the pointer.
local OPTIONAL_TARGET = { type = true, key = true, scroll = true }

-- The last frame drawn to the end, and the frame that will take events queued now.
local function completed(ui) return ui.in_frame and ui.frame - 1 or ui.frame end

local function point(target)
  return type(target) == "table" and type(target.x) == "number" and type(target.y) == "number"
end

-- A target as a selector the bot understands and a description for the answer.
local function resolve(ui, target, what)
  if point(target) then return { x = target.x, y = target.y }, { x = target.x, y = target.y } end
  local node, why = UiTree.find(ui, target)
  if not node then return nil, nil, (what and (what .. ": ") or "") .. why end
  return { id = node.id }, { id = node.id, role = node.role, label = node.label }, nil, node
end

local function centre(node) return node.rect.x + node.rect.w / 2, node.rect.y + node.rect.h / 2 end

-- An event as the host would deliver it: the LÖVE callback and its arguments.
local function host_call(event)
  local kind = event.type
  if kind == "pointer_move" then return { { "mousemoved", event.x, event.y, 0, 0, false } } end
  if kind == "pointer_down" then return { { "mousepressed", event.x, event.y, event.button or 1, false, 1 } } end
  if kind == "pointer_up" then return { { "mousereleased", event.x, event.y, event.button or 1, false, 1 } } end
  if kind == "wheel" then return { { "mousemoved", event.x, event.y, 0, 0, false }, { "wheelmoved", event.dx or 0, event.dy or 0 } } end
  if kind == "text" then return { { "textinput", event.text } } end
  if kind == "key" then
    if event.mods and next(event.mods) then error("host = true cannot hold a modifier: send the key without mods", 0) end
    return { { "keypressed", event.key, event.key, false }, { "keyreleased", event.key, event.key } }
  end
  if kind == "touch_down" then return { { "touchpressed", event.id or 1, event.x, event.y, 0, 0, 1 } } end
  if kind == "touch_move" then return { { "touchmoved", event.id or 1, event.x, event.y, 0, 0, 1 } } end
  if kind == "touch_up" then return { { "touchreleased", event.id or 1, event.x, event.y, 0, 0, 1 } } end
  error("host = true cannot send a " .. tostring(kind) .. " event", 0)
end

local function default_push()
  if love and love.event and love.event.push then return love.event.push end
  return nil
end

-- A bot whose frames are the program's: `step` yields until the program has drawn one more frame.
-- With `push`, its events go to the host's event queue instead of the Ui's (see `host` in `start`).
local function live_bot(ui, push)
  local bot = automation.new({ ui = ui, build = function() end })
  if push then
    bot.queue = function(_, event)
      for _, call in ipairs(host_call(event)) do push(unpack(call)) end
    end
  end
  bot.step = function(self, count)
    for _ = 1, count or 1 do
      self.frame = self.frame + 1
      coroutine.yield(ui.frame + 1)
    end
    return self
  end
  bot.ensure = function(self) return self end
  bot.nodes = function() return UiTree.semantics(ui) end
  return bot
end

local function number(value, name, default)
  if value == nil then return default end
  if type(value) ~= "number" then error(name .. " must be a number", 0) end
  return value
end

-- The step itself, run inside the coroutine. `selector` is the resolved target (or nil).
local function perform(bot, ui, args, selector, node, extra)
  local action = args.action
  if action == "press" or action == "click" then
    local button = number(args.button, "button", 1)
    local opts = { button = button, mods = extra.mods }
    if point(selector) then
      bot:click_at(selector.x, selector.y, opts)
      if args.double then bot:click_at(selector.x, selector.y, opts) end
    else
      bot:click(selector, opts)
      if args.double then bot:click(selector, opts) end
    end
  elseif action == "set_value" then
    local ok = bot:action(selector, "set_value", args.value)
    if not ok then error(tostring(node.id) .. " (a " .. tostring(node.role) .. ") does not take set_value: "
      .. "press it, drag it, or type into it instead", 0) end
  elseif action == "focus" then
    bot:focus(selector)
  elseif action == "type" then
    if type(args.text) ~= "string" then error("type needs text (a string)", 0) end
    if selector and extra.host then bot:click(selector) elseif selector then bot:focus(selector) end
    if extra.secret then
      bot:record("type", { secret = true })
      bot:queue({ type = "text", text = args.text, secret = true })
      bot:step(2)
    else
      bot:type(args.text)
    end
  elseif action == "key" then
    if type(args.key) ~= "string" then error("key needs a key name (\"return\", \"escape\", \"ctrl+s\")", 0) end
    if selector and extra.host then bot:click(selector) elseif selector then bot:focus(selector) end
    bot:key(args.key, extra.mods or {})
  elseif action == "scroll" then
    local x, y = ui.pointer.x, ui.pointer.y
    if point(selector) then x, y = selector.x, selector.y elseif node then x, y = centre(node) end
    local dx, dy = number(args.dx, "dx", 0), number(args.dy, "dy", 0)
    bot:record("scroll", { target = node and node.id, x = x, y = y, dx = dx, dy = dy })
    bot:queue({ type = "pointer_move", x = x, y = y })
    bot:queue({ type = "wheel", x = x, y = y, dx = dx, dy = dy })
    bot:step(1)
  elseif action == "drag" then
    bot:drag(selector, extra.to, { button = args.button, mods = extra.mods })
  elseif action == "hover" then
    local x, y
    if point(selector) then x, y = selector.x, selector.y else x, y = centre(node) end
    bot:record("hover", { target = node and node.id, x = x, y = y })
    bot:move(x, y)
  elseif action == "tap" then
    bot:tap(selector)
  elseif action == "touch_drag" then
    bot:touch_drag(selector, extra.to, { steps = args.steps, hold = args.hold })
  elseif action == "swipe" then
    bot:swipe(selector, number(args.dx, "dx", 0), number(args.dy, "dy", 0), { frames = args.frames })
  elseif action == "long_press" then
    bot:long_press(selector, number(args.seconds, "seconds", 0.8))
  elseif action == "pinch" then
    bot:pinch(selector, number(args.from, "from", 80), number(args.to, "to", 160), { steps = args.steps })
  elseif action == "rotate" then
    bot:rotate(selector, number(args.radians, "radians", math.pi / 4), { steps = args.steps, distance = args.distance })
  end
  -- One settle frame for every action: the zones that carry the result are the next frame's.
  bot:step(1)
end

local function resume(ticket)
  local ok, wait = coroutine.resume(ticket.co)
  if not ok then
    ticket.finished = true
    ticket.error = tostring(wait):gsub("^automation: ", "")
  elseif coroutine.status(ticket.co) == "dead" then
    ticket.finished = true
  else
    ticket.wait = wait
  end
end

local function mods_of(value)
  if type(value) ~= "table" then return nil end
  local set = {}
  for key, item in pairs(value) do
    if type(key) == "number" then set[tostring(item)] = true elseif item then set[key] = true end
  end
  return set
end

--- Start one step. args: action (one of `Act.ACTIONS`), target (or id), and the action's own:
---   press/click { button = 1|2|3, double, mods }   set_value { value }   focus   hover
---   type { text }   key { key, mods }   scroll { dx, dy }   drag { to, button }
---   tap   touch_drag { to }   swipe { dx, dy }   long_press { seconds }
---   pinch { from, to } (finger spread in px)   rotate { radians }
--- `to` is a target too. opts.audit (a `modules.core.audit`), opts.allow_secret.
--- args.host = true sends the events through the host instead (`love.event.push`, or opts.push):
--- the program's own LÖVE callbacks get them, untagged, exactly as if the person had done it, so a lock
--- blocks them, the audit records them as the person's and watches hit. It is for testing the program's
--- input wiring and the agent's own watches; keys cannot hold modifiers this way.
--- Returns a ticket for `advance`/`settle`, or nil and why (an unknown action, a target that is not
--- there with close matches, a secret field).
function Act.start(ui, args, opts)
  opts = opts or {}
  args = args or {}
  if not ui then return nil, "the dev platform has no Ui: pass `ui` to host.dev (or call dev:attach_ui(ui))" end
  local action = args.action
  if not KNOWN[action] then
    return nil, "unknown action " .. tostring(action) .. ": use one of " .. table.concat(Act.ACTIONS, ", ")
  end
  local target = args.target
  if target == nil then target = args.id end
  if target == nil and type(args.x) == "number" and type(args.y) == "number" then target = { x = args.x, y = args.y } end
  local selector, described, err, node
  if target ~= nil then
    selector, described, err, node = resolve(ui, target)
    if err then return nil, err end
  elseif not OPTIONAL_TARGET[action] then
    return nil, action .. " needs a target: an id, a selector (\"label=Save\", \"role=checkbox\") or { x, y }"
  end
  local extra = { mods = mods_of(args.mods) }
  if action == "drag" or action == "touch_drag" then
    if args.to == nil then return nil, action .. " needs `to`: a target or { x, y }" end
    local to_err, _
    extra.to, _, to_err = resolve(ui, args.to, "to")
    if to_err then return nil, to_err end
  end
  -- A secret field: the target, or (for typing with no target) the focused control.
  if action == "type" or action == "set_value" then
    local zone = ui:find_zone(node and node.id or ui.focus)
    if zone and zone.secret then
      if not opts.allow_secret then
        return nil, tostring(zone.id) .. " is a secret (password) field: the program does not let the agent type into it"
      end
      extra.secret = true
    end
    if zone and zone.disabled then return nil, tostring(zone.id) .. " is disabled" end
  end

  local push
  if args.host then
    push = opts.push or default_push()
    if not push then return nil, "host = true needs the host's event queue (love.event)" end
    if action == "set_value" or action == "focus" then
      return nil, action .. " is not input a person makes: use press, type or key with host = true"
    end
  end
  extra.host = push ~= nil
  local bot = live_bot(ui, push)
  local ticket = { action = action, target = described, args = args, bot = bot, host = push ~= nil,
    before = UiTree.values(ui), started = completed(ui), secret = extra.secret }
  ticket.co = coroutine.create(function() perform(bot, ui, args, selector, node, extra) end)
  local audit = opts.audit
  if audit and audit.mark then
    pcall(audit.mark, audit, "agent", "act", { action = action, target = described and (described.id or described),
      text = (action == "type" and not extra.secret) and args.text or nil, key = args.key, host = push ~= nil or nil })
  end
  -- Host input is the person's as far as the program can tell; only the agent's own events count as the agent's.
  if audit and not push then
    ticket.audit = audit
    audit.agent_acting = (audit.agent_acting or 0) + 1
  end
  resume(ticket)
  return ticket
end

--- Resume the step when the program has drawn the frame it waits for. Returns true when it is done.
function Act.advance(ui, ticket)
  if ticket.finished then return true end
  if ticket.wait and completed(ui) >= ticket.wait then resume(ticket) end
  return ticket.finished == true
end

local function release(ticket)
  local audit = ticket.audit
  if audit and not ticket.released then
    ticket.released = true
    audit.agent_acting = math.max(0, (audit.agent_acting or 1) - 1)
  end
end

--- Finish a step: nil, nil while it is still playing out; then { ok, applied, action, target,
--- focused, changed, appeared?, gone?, focus?, frames, frame } (`applied`: something on screen
--- changed), or nil and why. opts.tree = true adds `tree`: the target's subtree after the step
--- (or the whole interface when there was no control target).
function Act.settle(ui, ticket, opts)
  opts = opts or {}
  Act.advance(ui, ticket)
  if not ticket.finished then return nil, nil end
  release(ticket)
  if ticket.error then return nil, ticket.error end
  local diff = UiTree.diff(ticket.before, UiTree.values(ui))
  local result = {
    ok = true, action = ticket.action, target = ticket.target, focused = ui.focus,
    changed = diff.changed, appeared = diff.appeared, gone = diff.gone, focus = diff.focus,
    changed_count = diff.changed_count, appeared_count = diff.appeared_count, gone_count = diff.gone_count,
    frames = completed(ui) - ticket.started, frame = completed(ui),
  }
  result.applied = #diff.changed > 0 or diff.appeared ~= nil or diff.gone ~= nil or diff.focus ~= nil
  if opts.tree then
    local id = ticket.target and ticket.target.id
    local tree = UiTree.describe(ui, id ~= nil and ui:find_zone(id) and { id = id } or {})
    result.tree = tree
  end
  return result
end

--- Give up on a step (the program stopped drawing it): its audit mark is released.
function Act.cancel(ticket)
  ticket.finished = true
  ticket.error = ticket.error or "cancelled"
  release(ticket)
end

return Act
