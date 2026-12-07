-- The program's half of the development bridge.
--
-- The bridge process asks the program to do things (screenshot, state, pin, reload, test) on
-- the agent's behalf, and the program answers on the same file channel. Nothing here knows
-- about MCP, a harness or a model.
--
-- One program serves a run directory. A program that finds another one alive there (status.json's `pid`)
-- does not answer, send or heartbeat: it logs `run_dir_taken` and looks again at each heartbeat,
-- taking over once the other has gone. Taking over starts the channel files afresh
-- (`Protocol.rotate`): what was asked of an earlier program is not this one's to do.
local Protocol = require("modules.core.dev.protocol")

local Bridge = {}
Bridge.__index = Bridge

--- opts.dir       run directory
--- opts.name      process name
--- opts.on_record function(record) for records that are not tool requests
--- opts.log       optional function(level, event, fields)
function Bridge.new(opts)
  opts = opts or {}
  local self = setmetatable({
    protocol = Protocol.new({ dir = opts.dir, name = opts.name or "program", clock = opts.clock }),
    tools = {},
    cancels = {},          -- tool name -> cancel(id)
    inflight = {},         -- request id -> tool name, for a deferred request not yet answered
    on_record = opts.on_record,
    log = opts.log,
    seq = 0,
    serving = nil,         -- true once this program owns the run directory; false while another one does
  }, Bridge)
  self:claim()
  return self
end

--- Serve the run directory unless another live program does. The first time it may, the channel files
--- start afresh and the heartbeat names this process. Returns true when this program serves it.
function Bridge:claim()
  if self.serving then return true end
  local other = self.protocol:other_owner()
  if other then
    if self.serving == nil then
      local message = "another program (pid " .. tostring(other.pid) .. ") is serving " .. tostring(self.protocol.dir)
        .. ": this one will not answer the agent until it has gone"
      if self.log then self.log("error", "run_dir_taken", { pid = other.pid, mine = Protocol.pid(),
        dir = self.protocol.dir, error = message }) end
      pcall(function() io.stderr:write("ai-wright dev: ", message, "\n") end)
    end
    self.serving = false
    return false
  end
  local protocol = self.protocol
  Protocol.rotate(protocol.to_program)
  Protocol.rotate(protocol.to_bridge)
  protocol.offset, protocol.head = 0, ""   -- the old requests went with the old file
  if self.serving == false and self.log then
    self.log("info", "run_dir_claimed", { pid = Protocol.pid(), dir = protocol.dir })
  end
  self.serving = true
  protocol:status({ starting = true })
  return true
end

--- Offer a tool to the agent: `fn(args, id)` runs when a request for `name` arrives. `cancel(id)`, when
--- given, is called for a deferred request the agent gave up on (a `cancel` record from the bridge).
function Bridge:tool(name, fn, cancel)
  assert(type(name) == "string" and type(fn) == "function", "Bridge:tool needs a name and a function")
  self.tools[name] = fn
  self.cancels[name] = cancel
  return self
end

--- Write a record to the agent's side of the channel (nothing while another program serves it).
function Bridge:send(record)
  if not self.serving then return false, "another program serves this run directory" end
  return self.protocol:send(record)
end

--- Tell the agent something happened (no reply expected).
function Bridge:send_event(kind, name, data)
  return self:send({ type = "event", kind = kind, name = name, data = data })
end

--- Answer a request by its id: the result, or `ok = false` and an error message.
function Bridge:respond(id, ok, result, error_message)
  self.inflight[id] = nil
  return self:send({ type = "response", id = id, ok = ok and true or false, result = result, error = error_message })
end

--- Ask the bridge/harness to start a turn. `context` is the packet from dev.context;
--- `image` is an absolute PNG path.
--- Is there something from the bridge waiting to be read?
function Bridge:has_input()
  return self.serving == true and self.protocol:has_input()
end

-- The names of a request's arguments, sorted and comma-separated, without their values: the ledger is a file anyone can read,
-- and an argument may be text the agent typed into a password field, or a secret it was given.
local function arg_names(args)
  local names = {}
  if type(args) ~= "table" then return "" end
  for key in pairs(args) do names[#names + 1] = tostring(key) end
  table.sort(names)
  return table.concat(names, ",")
end

local function describe(value)
  local kind = type(value)
  if kind == "string" then return value:sub(1, 500) end
  if kind == "table" then return value end
  return tostring(value)
end

--- Poll bridge requests and notifications. Call once per frame.
--- A tool handler returns result, error, deferred. When `deferred` is true the handler
--- must call bridge:respond(id, ...) when it finishes; this is how screenshots and
--- threaded test suites avoid blocking the frame.
--- A line on the channel that is not a JSON object is logged as `malformed_record` (warn). Each request is
--- logged as `tool_request` with its arguments' names only, never their values.
function Bridge:poll()
  if not self.serving then return 0 end
  local records, malformed = self.protocol:poll()
  if self.log then
    for _, bad in ipairs(malformed or {}) do
      self.log("warn", "malformed_record", { file = self.protocol.to_program, offset = bad.offset,
        bytes = bad.bytes, error = bad.error })
    end
  end
  for _, record in ipairs(records) do
    if record.type == "request" then
      local fn = self.tools[record.name]
      if not fn then
        self:respond(record.id, false, nil, "unknown program tool: " .. tostring(record.name))
      else
        local started = self.protocol.clock()
        if self.log then self.log("info", "tool_request", { name = record.name, args = arg_names(record.args) }) end
        local ok, result, err, deferred = pcall(fn, record.args or {}, record.id, record)
        if not ok then
          if self.log then self.log("error", "tool_response", { name = record.name, ok = false, error = tostring(result) }) end
          self:respond(record.id, false, nil, tostring(result))
        elseif deferred then
          self.inflight[record.id] = record.name
        else
          if self.log then self.log("info", "tool_response", { name = record.name, ok = err == nil,
            ms = (self.protocol.clock() - started) * 1000, error = err and describe(err) or nil }) end
          self:respond(record.id, err == nil, result, err and describe(err) or nil)
        end
      end
    elseif record.type == "cancel" then
      -- The agent gave up on a deferred request: whatever it was waiting for is not wanted.
      local name = record.id ~= nil and self.inflight[record.id]
      if name then
        self.inflight[record.id] = nil
        local cancel = self.cancels[name]
        if cancel then
          local ok, err = pcall(cancel, record.id)
          if not ok and self.log then self.log("error", "tool_cancel", { name = name, error = tostring(err) }) end
        end
        if self.log then self.log("info", "tool_cancelled", { name = name }) end
      end
    elseif self.on_record then
      local ok, err = pcall(self.on_record, record)
      if not ok and self.log then self.log("error", "bridge_record", { error = tostring(err) }) end
    end
  end
  return #records
end

--- Heartbeat; call about once a second. While another program serves the run directory this only looks
--- again whether it has gone.
function Bridge:heartbeat(fields)
  if not self:claim() then return false end
  return self.protocol:status(fields)
end

return Bridge
