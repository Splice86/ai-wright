-- Turn logs and a live state snapshot into a bounded packet for an agent.
--
-- The packet has two consumers: the bridge (which renders it into a prompt) and the
-- overlay (which shows the same evidence to a person). Keep the data plain and the
-- rendering boring; the model should spend its budget on facts, not formatting.
local json = require("modules.core.json")

local Context = {}
Context.__index = Context

local function estimate(text)
  -- A rough, stable budget: English/Lua text is about four characters per token.
  return math.max(1, math.floor(#tostring(text or "") / 4))
end

local function contains(list, value)
  for _, item in ipairs(list or {}) do if item == value then return true end end
  return false
end

--- opts.ledger, opts.state (function -> table), opts.events (function -> table),
--- opts.logs (function -> table), opts.artifacts (function -> table)
function Context.new(opts)
  return setmetatable({
    ledger = opts.ledger,
    state_fn = opts.state,
    events_fn = opts.events,
    logs_fn = opts.logs,
    artifacts_fn = opts.artifacts,
  }, Context)
end

local function pick_records(records, focus)
  local out = {}
  if not records then return out end
  -- Always keep errors and reloads; then the most recent facts.
  for _, record in ipairs(records) do
    if record.level == "error" or record.kind == "error" or record.kind == "reload" then
      out[#out + 1] = record
    end
  end
  for index = #records, 1, -1 do
    local record = records[index]
    local keep = false
    if focus == "reload" then keep = record.kind == "reload"
    elseif focus == "test" then keep = record.kind == "test" or record.kind == "error"
    elseif focus == "error" then keep = record.level == "error" or record.kind == "error" or record.kind == "command"
    else keep = record.kind ~= "debug" end
    if keep and not contains(out, record) then out[#out + 1] = record end
  end
  return out
end

--- The packet an agent reads to know the moment: state, a timeline of recent records, the
--- user's steps, events, logs, artifacts and the last screenshot, trimmed to `opts.budget_tokens`.
function Context:collect(opts)
  opts = opts or {}
  local budget = opts.budget_tokens or 6000
  local focus = opts.focus or "current"
  local limit = opts.records or 80
  local records = pick_records(self.ledger and self.ledger:recent(limit * 3), focus)
  local packet = {
    v = 1,
    moment = {
      scene = opts.scene,
      frame = opts.frame,
      tick = opts.tick,
      paused = opts.paused,
      generation = opts.generation,
    },
    state = self.state_fn and self.state_fn() or nil,
    timeline = {},
    user_steps = opts.user_steps,
    events = self.events_fn and self.events_fn(opts.events or 40) or nil,
    logs = self.logs_fn and self.logs_fn(opts.logs or 40) or nil,
    artifacts = self.artifacts_fn and self.artifacts_fn(opts.artifacts or 20) or nil,
    screenshot = opts.screenshot,
    estimated_tokens = 0,
  }

  local used = 0
  for _, record in ipairs(records) do
    local cost = estimate(json.encode(record))
    if used + cost <= budget then
      packet.timeline[#packet.timeline + 1] = record
      used = used + cost
    end
  end
  packet.estimated_tokens = used + estimate(json.encode(packet.state or {}))
  return packet
end

local function bullet(value)
  if type(value) == "string" then return value end
  local ok, text = pcall(json.encode, value)
  return ok and text or tostring(value)
end

--- A compact Markdown rendering. The bridge sends this as text and attaches the PNG
--- separately; it should still be useful when a harness cannot display images.
function Context.render(packet, opts)
  opts = opts or {}
  local out = {}
  out[#out + 1] = "## Program context"
  if packet.moment then
    local m = packet.moment
    out[#out + 1] = string.format("- frame: %s  tick: %s  scene: %s  paused: %s  generation: %s",
      tostring(m.frame or "?"), tostring(m.tick or "?"), tostring(m.scene or "?"),
      tostring(m.paused or false), tostring(m.generation or "?"))
  end
  if packet.screenshot then
    out[#out + 1] = "- screenshot: " .. tostring(packet.screenshot.path or packet.screenshot)
  end
  if packet.harness then
    local h = packet.harness
    out[#out + 1] = string.format("- harness: %s  thinking: %s  session: %s",
      tostring(h.model or "?"), tostring(h.thinking_level or "?"), tostring(h.session or "?"))
  end
  if packet.state then
    out[#out + 1] = "\n### State\n```json\n" .. bullet(packet.state) .. "\n```"
  end
  if packet.artifacts and #packet.artifacts > 0 then
    out[#out + 1] = "\n### Artifacts"
    for _, artifact in ipairs(packet.artifacts) do out[#out + 1] = "- " .. bullet(artifact) end
  end
  if packet.user_steps and #packet.user_steps > 0 then
    out[#out + 1] = "\n### User steps"
    for _, step in ipairs(packet.user_steps) do out[#out + 1] = "- " .. bullet(step) end
  end
  if packet.events and #packet.events > 0 then
    out[#out + 1] = "\n### Recent events"
    for _, event in ipairs(packet.events) do out[#out + 1] = "- " .. bullet(event) end
  end
  if packet.logs and #packet.logs > 0 then
    out[#out + 1] = "\n### Recent logs"
    for _, line in ipairs(packet.logs) do out[#out + 1] = "- " .. bullet(line) end
  end
  if packet.timeline and #packet.timeline > 0 then
    out[#out + 1] = "\n### Timeline"
    for _, record in ipairs(packet.timeline) do
      out[#out + 1] = string.format("- [%s] %s.%s %s", tostring(record.level or "info"),
        tostring(record.kind or "?"), tostring(record.event or "?"), bullet(record.data or {}))
    end
  end
  local text = table.concat(out, "\n")
  return text
end

Context.estimate = estimate

return Context
