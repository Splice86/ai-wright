-- Server-sent events: turn a byte stream into events, however the bytes are cut up.
--
-- A streaming reply arrives as `data: {...}` lines separated by blank lines. The network
-- delivers them in arbitrary pieces, so a chunk may end in the middle of a line.
--
--   local SSE = require("modules.llm.sse")
--   local parser = SSE.new()
--   for _, event in ipairs(parser:feed(chunk)) do handle(event.event, event.data) end
--
-- Boundaries: pure Lua, no love.*. It knows the wire format and nothing about models.
local SSE = {}
SSE.__index = SSE

function SSE.new()
  return setmetatable({ buffer = "", event = nil, data = nil }, SSE)
end

--- Feed bytes. Returns the events they completed: { { event = name | nil, data = string } }.
function SSE:feed(chunk)
  local events = {}
  self.buffer = self.buffer .. (chunk or "")
  while true do
    local stop = self.buffer:find("\n", 1, true)
    if not stop then break end
    local line = self.buffer:sub(1, stop - 1):gsub("\r$", "")
    self.buffer = self.buffer:sub(stop + 1)
    if line == "" then
      if self.data then
        events[#events + 1] = { event = self.event, data = table.concat(self.data, "\n") }
      end
      self.event, self.data = nil, nil
    elseif line:sub(1, 1) ~= ":" then                       -- a line starting with ":" is a comment
      local field, value = line:match("^([^:]+):%s?(.*)$")
      if not field then field, value = line, "" end
      if field == "data" then
        self.data = self.data or {}
        self.data[#self.data + 1] = value
      elseif field == "event" then
        self.event = value
      end
    end
  end
  return events
end

--- The stream ended: an event left without its closing blank line still counts.
function SSE:finish()
  local events = self:feed("\n\n")
  return events
end

return SSE
