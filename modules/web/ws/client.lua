-- Client: the program's handle on one WebSocket connection. It never blocks: the connection
-- lives on a worker thread, and the program reads what arrived once per frame.
--
--   local Jobs = require("modules.core.jobs")
--   local WS = require("modules.web.ws.client")
--   local jobs = Jobs.new()
--   local ws = assert(WS.new({ jobs = jobs, url = "ws://192.168.1.10:8123/api/websocket" }))
--   ws:send('{"type":"auth","access_token":"..."}')     -- queued until the connection opens
--
--   -- each frame
--   jobs:update()
--   for _, e in ipairs(ws:receive()) do
--     if e.type == "message" then commands:dispatch({ type = "hub_said", text = e.data }) end
--   end
--   ws:status()       -- "connecting" | "open" | "offline" | "refused" | "closed"
--
--   ws:close()        -- on quit, before jobs:shutdown()
--
-- The events are the session's (see `session.lua`): open, message, pong, refused, offline
-- (with reason, code and retry_in), plus dropped (a send the link could not take), overflow
-- (messages dropped because the program did not read them) and closed.
--
-- A message sent before the connection opens, or while it is down, is queued (up to
-- `queue_limit`) and sent when it opens. A protocol that must say something first on every
-- connection (an auth message) should send it on each "open" event instead.
--
-- In-process instead, with no thread (tests): pass `link = Link.new{...}` and the client
-- steps it on every `receive`.
--
-- Boundaries: main-thread glue over Channels. It checks arguments and tracks the status; it
-- does not know what the messages mean.
local Handshake = require("modules.web.ws.handshake")

local Client = {}
Client.__index = Client

-- What the worker is given; everything else in opts stays here.
local LINK_OPTS = { "url", "headers", "protocols", "connect_timeout", "reconnect", "reconnect_min",
  "reconnect_max", "max_message", "ping_interval", "handshake_timeout", "close_timeout", "queue_limit",
  "inbox_limit" }

local function default_clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

--- opts.jobs: a `modules.core.jobs` (thread mode), or opts.link: an in-process Link.
--- opts.url: "ws://host:port/path" (wss:// is not supported). opts.clock: for the
--- in-process link. The rest is passed to the link: headers, protocols, connect_timeout,
--- reconnect, reconnect_min, reconnect_max, max_message, ping_interval, handshake_timeout,
--- close_timeout, queue_limit, inbox_limit. Returns the client, or nil and why.
function Client.new(opts)
  opts = opts or {}
  local self = setmetatable({ state = "connecting", clock = opts.clock or default_clock }, Client)
  if opts.link then
    self.link = opts.link
    return self
  end
  local url, why = Handshake.parse_url(opts.url)
  if not url then return nil, why end
  if not opts.jobs then return nil, "the WebSocket client needs jobs (a modules.core.jobs) or a link" end
  if opts.jobs.limit == 0 then return nil, "the WebSocket client needs worker threads; this jobs runs inline" end
  self.jobs = opts.jobs
  self.inbox, self.outbox = love.thread.newChannel(), love.thread.newChannel()
  local args = { inbox = self.inbox, outbox = self.outbox }
  for _, key in ipairs(LINK_OPTS) do args[key] = opts[key] end
  self.job = opts.jobs:run("modules.web.ws.link", "run", args, { timeout = math.huge })
  return self
end

local function command(self, cmd)
  if self.state == "closed" or self.state == "refused" then return nil, "the connection is " .. self.state end
  if self.link then return self.link:command(cmd, self.clock()) end
  self.outbox:push(cmd)
  return true
end

--- Send a text message. Returns true, or nil and why.
function Client:send(text)
  if type(text) ~= "string" then return nil, "a message is a string" end
  return command(self, { op = "send", data = text })
end

--- Send a binary message (a string of bytes).
function Client:send_binary(bytes)
  if type(bytes) ~= "string" then return nil, "a message is a string" end
  return command(self, { op = "send", data = bytes, binary = true })
end

--- Ping the server (at most 125 bytes of data); the answer is a "pong" event.
function Client:ping(data)
  return command(self, { op = "ping", data = data or "" })
end

local STATUS = { open = "open", offline = "offline", refused = "refused", closed = "closed" }

--- Everything that happened since the last call, in order. Call once per frame.
function Client:receive()
  local events = {}
  if self.link then
    -- Stepped until the link stops, so a close handshake started by `close` completes.
    if not self.link.stopped then events = self.link:step(self.clock()) end
    if self.link.stopped and not self.reported then
      self.reported = true
      events[#events + 1] = { type = "closed", reason = self.link.stopped }
    end
  elseif self.inbox then
    while true do
      local e = self.inbox:pop()
      if not e then break end
      events[#events + 1] = e
    end
    if self.job.done and not self.job.ok and self.state ~= "closed" and self.job.error ~= "cancelled" then
      events[#events + 1] = { type = "closed", reason = "the connection worker stopped: " .. tostring(self.job.error) }
    end
  end
  for _, e in ipairs(events) do
    local status = STATUS[e.type]
    if status and not (self.state == "refused" and status == "closed") then self.state = status end
  end
  return events
end

--- "connecting" | "open" | "offline" | "refused" | "closed"
function Client:status() return self.state end

--- Close politely (code default 1000) and stop. The worker ends on its own.
function Client:close(code, reason)
  if self.state == "closed" then return end
  if self.link then self.link:command({ op = "close", code = code, reason = reason }, self.clock())
  elseif self.outbox then self.outbox:push({ op = "close", code = code, reason = reason }) end
  self.state = "closed"
end

return Client
