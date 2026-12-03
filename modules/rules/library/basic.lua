-- The basic actions: wait, log, state.set, ui.notify, ui.show. They need nothing but what
-- the program passes in.
--
--   Basic.install(registry, { commands = commands, display = display,
--     set = function(path, value) engine:set(path, value) end,   -- state.set (default: writes opts.state)
--     log = function(level, text) log:info("flow", { text = text }) end })
--
-- ui.notify, ui.show and state.set change the program, so each goes through a command
-- (`flows.notify`, `flows.show`, `flows.set`, defined on `commands` when missing) and is
-- recorded and replayable like any other. Without `commands` they apply directly.
--
-- Boundaries: pure Lua, no love.*.
local Actions = require("modules.rules.actions")
local Runner = require("modules.rules.runner")

local Basic = {}

local function set_path(root, path, value)
  local parts = {}
  for part in tostring(path):gmatch("[^%.]+") do parts[#parts + 1] = part end
  local target = root
  for index = 1, #parts - 1 do
    if type(target[parts[index]]) ~= "table" then target[parts[index]] = {} end
    target = target[parts[index]]
  end
  target[parts[#parts]] = value
end

--- Register the basic actions. Returns the names registered.
function Basic.install(registry, opts)
  opts = opts or {}
  local commands = opts.commands or registry.commands
  local display = opts.display
  local state = opts.state or {}
  local set = opts.set or function(path, value) set_path(state, path, value) end

  -- Apply through a command when there is a command layer, else directly.
  local function through(name, apply, payload, ctx)
    if not commands then
      local result, err = apply(payload)
      if result == nil and err then return nil, err end
      return result == nil and true or result
    end
    local spec = commands:get(name)
    if not spec or spec.flows_apply ~= apply then
      commands:define(name, { flows_apply = apply, apply = function(_, p) return apply(p) end })
    end
    return commands:dispatch(name, payload, { source = "system", now = ctx.now })
  end

  local function set_apply(p) set(p.path, p.value); return true end

  registry:define("wait", {
    description = "Wait, then go on.", async = true,
    inputs = { seconds = { type = "number", required = true, description = "how long" } },
    outputs = { waited = "the seconds waited" },
    start = function(input, ctx)
      local seconds = tonumber(input.seconds)
      if not seconds or seconds < 0 then return nil, "seconds is a number, 0 or more" end
      local due = ctx.now + seconds
      local h = Actions.handle()
      function h:poll(now) if now >= due then self:finish({ waited = seconds }) end end
      return h
    end,
  })

  registry:define("log", {
    description = "Write a line to the log.",
    inputs = { text = { type = "string", required = true }, level = { type = "string", description = "info, warn, error" } },
    outputs = { text = "the line" },
    run = function(input, ctx)
      local text = tostring(input.text)
      if opts.log then opts.log(input.level or "info", text, ctx) end
      if display then display:log(input.level or "info", text, ctx.now) end
      return { text = text }
    end,
  })

  registry:define("state.set", {
    description = "Set a state value (a dotted path). Rules watching it see the change.",
    inputs = { path = { type = "string", required = true }, value = { description = "any value; omit to clear" } },
    outputs = { path = "the path", value = "the value" },
    run = function(input, ctx)
      if type(input.path) ~= "string" or input.path == "" then return nil, "path is a dotted path" end
      local ok, err = through("flows.set", set_apply, { path = input.path, value = Runner.plain(input.value) }, ctx)
      if not ok then return nil, err end
      return { path = input.path, value = input.value }
    end,
  })

  if display then
    local pending_image
    local function show_apply(p)
      if p.clear then display:clear(p.slot) end
      display:set(p.slot, { text = p.text, status = p.status, run = p.run, image = pending_image or false }, p.at)
      return true
    end
    local function notify_apply(p)
      display:notify(p.text, { level = p.level, seconds = p.seconds }, p.at)
      return true
    end
    registry:define("ui.notify", {
      description = "Show a short notification (a toast).",
      inputs = { text = { type = "string", required = true }, level = { type = "string", description = "info, good, warn, bad" },
        seconds = { type = "number", description = "how long it shows" } },
      outputs = { text = "the text shown" },
      run = function(input, ctx)
        local text = input.text
        if type(text) ~= "string" then text = Runner.summary(text) end
        local ok, err = through("flows.notify", notify_apply,
          { text = text, level = input.level, seconds = input.seconds, flow = ctx.flow, run = ctx.run, at = ctx.now }, ctx)
        if not ok then return nil, err end
        return { text = text }
      end,
    })
    registry:define("ui.show", {
      description = "Put text, an image or a status into a named display slot that a widget shows.",
      inputs = { slot = { type = "string", required = true }, text = { type = "string" },
        image = { description = "an image (a camera step's image or the whole step)" },
        status = { type = "string" }, clear = { type = "boolean", description = "empty the slot first" } },
      outputs = { slot = "the slot" },
      run = function(input, ctx)
        if type(input.slot) ~= "string" or input.slot == "" then return nil, "slot is a name" end
        local image = input.image
        if type(image) == "table" and image.image ~= nil then image = image.image end
        local text = input.text
        if text ~= nil and type(text) ~= "string" then text = Runner.summary(text) end
        -- The image is presentation, and not plain data: it goes to the display beside the
        -- command (through `pending_image`), and the record carries its description.
        pending_image = image
        local ok, err = through("flows.show", show_apply, { slot = input.slot, text = text, status = input.status,
          clear = input.clear, run = ctx.run, at = ctx.now, image = image ~= nil and Runner.summary(image) or nil }, ctx)
        pending_image = nil
        if not ok then return nil, err end
        return { slot = input.slot }
      end,
    })
  else
    registry:unavailable("ui.notify", "no display (pass display = Display.new())")
    registry:unavailable("ui.show", "no display (pass display = Display.new())")
  end
  return registry:names()
end

return Basic
