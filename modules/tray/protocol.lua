-- tray.protocol: the JSON-lines protocol between a program and its tray helper, as data.
--
--   local Protocol = require("modules.tray.protocol")
--   local line = Protocol.command("menu", { items = Protocol.menu({ { id = "open", label = "Open" } }) })
--   local event, why = Protocol.decode('{"event":"chosen","id":"open"}')
--
-- Program to helper, one object a line on the helper's stdin (`Protocol.COMMANDS`):
--   {"cmd":"set","icon":"name-or-/abs/path.png","tooltip":"...","title":"..."}   any of the three
--   {"cmd":"menu","items":[{"id":"open","label":"Open","enabled":true,"checked":false},{"separator":true}]}
--   {"cmd":"show"}  {"cmd":"hide"}  {"cmd":"quit"}
-- Helper to program, one object a line on its stdout (`Protocol.EVENTS`):
--   {"event":"ready","backend":"sni","pid":123,"protocol":1}   the icon is shown
--   {"event":"activated"}                                      the icon was clicked
--   {"event":"chosen","id":"open"}                             a menu item was chosen
--   {"event":"applied","cmd":"menu"}                           a command took effect
--   {"event":"error","message":"...","fatal":false}            something failed; fatal: it exits
--   {"event":"probe","ok":true,"backend":"sni"} | {"ok":false,"reason":"..."}   for --probe
-- Written by the launcher around the helper, not by the helper (modules/tray/host.lua):
--   {"event":"spawned","pid":456}  the shell that runs it     {"event":"exited","code":3}
--
-- `decode` never raises: a line that is not one of these returns nil and why, and the caller
-- logs it and goes on. `command` and `menu` raise on a programmer's mistake (an unknown
-- command, an item without an id), with a message naming the bad value.
--
-- Boundaries: pure. Strings in, tables out; no I/O.
local json = require("modules.core.json")

local Protocol = {}

Protocol.VERSION = 1
Protocol.MAX_LINE = 64 * 1024       -- a longer line is malformed
Protocol.MAX_LABEL = 200            -- bytes of a menu label or tooltip kept
Protocol.COMMANDS = { set = true, menu = true, show = true, hide = true, quit = true }
Protocol.EVENTS = { ready = true, activated = true, chosen = true, applied = true, error = true,
  probe = true, spawned = true, exited = true }

-- `text` without control characters other than newline and tab, cut to `limit` bytes at a
-- character boundary.
local function clean(text, limit)
  text = tostring(text):gsub("[%z\1-\8\11-\31\127]", "")
  if #text <= limit then return text end
  local cut = limit
  while cut > 0 do
    local b = text:byte(cut + 1)
    if not b or b < 0x80 or b >= 0xC0 then break end
    cut = cut - 1
  end
  return text:sub(1, cut)
end

--- A menu as the protocol carries it: a list of `{ id, label, enabled, checked }` or
--- `{ separator = true }`, checked and copied. `label` defaults to the id; `enabled` to true;
--- `checked` is nil (no check mark) or a boolean (a check item). Raises on a missing or
--- repeated id.
function Protocol.menu(items)
  assert(type(items) == "table", "tray menu: items must be a list")
  local out, seen = {}, {}
  for index, item in ipairs(items) do
    assert(type(item) == "table", "tray menu: item " .. index .. " is not a table")
    if item.separator then
      out[#out + 1] = { separator = true }
    else
      local id = item.id
      assert(type(id) == "string" and id ~= "", "tray menu: item " .. index .. " needs an id (a non-empty string)")
      assert(not seen[id], "tray menu: the id " .. id .. " is used twice")
      seen[id] = true
      assert(item.checked == nil or type(item.checked) == "boolean",
        "tray menu: item " .. id .. ": checked must be nil or a boolean")
      out[#out + 1] = { id = id, label = clean(item.label or id, Protocol.MAX_LABEL),
        enabled = item.enabled ~= false, checked = item.checked }
    end
  end
  return out
end

--- One command line (without the newline) for the helper's stdin. `fields` are the
--- command's own: `set` takes icon, tooltip, title; `menu` takes items (see `Protocol.menu`).
function Protocol.command(name, fields)
  assert(Protocol.COMMANDS[name], "tray: unknown command " .. tostring(name))
  local out = { cmd = name }
  fields = fields or {}
  if name == "set" then
    for _, key in ipairs({ "icon", "tooltip", "title" }) do
      if fields[key] ~= nil then
        assert(type(fields[key]) == "string", "tray set: " .. key .. " must be a string")
        out[key] = clean(fields[key], key == "icon" and 4096 or Protocol.MAX_LABEL)
      end
    end
  elseif name == "menu" then
    local items = Protocol.menu(fields.items or {})
    out.items = json.array(items)
  end
  return json.encode(out)
end

-- What each event must carry beyond its name: field -> Lua type.
local REQUIRED = {
  chosen = { id = "string" },
  spawned = { pid = "number" },
  exited = { code = "number" },
  probe = { ok = "boolean" },
}

--- One line from the helper as an event table (`event` plus its fields), or nil and why.
function Protocol.decode(line)
  if type(line) ~= "string" then return nil, "not a string" end
  if #line > Protocol.MAX_LINE then return nil, "a line longer than " .. Protocol.MAX_LINE .. " bytes" end
  local ok, value = pcall(json.decode, line)
  if not ok then return nil, "not JSON" end
  if type(value) ~= "table" or value[1] ~= nil then return nil, "not a JSON object" end
  local name = value.event
  if type(name) ~= "string" then return nil, "no event name" end
  if not Protocol.EVENTS[name] then return nil, "unknown event " .. name end
  for field, kind in pairs(REQUIRED[name] or {}) do
    if type(value[field]) ~= kind then return nil, name .. " needs " .. field .. " (a " .. kind .. ")" end
  end
  if name == "error" and type(value.message) ~= "string" then value.message = "the tray helper reported an error" end
  return value
end

return Protocol
