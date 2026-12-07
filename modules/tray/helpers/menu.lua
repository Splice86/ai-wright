-- tray.helpers.menu: what the tray helper shows, and what its stdin commands do to it, as data.
--
--   local Menu = require("modules.tray.helpers.menu")
--   local model = Menu.model("notes")
--   local out = Menu.command(model, '{"cmd":"show"}')
--   -- out.changed = "visible", out.event = { event = "applied", cmd = "show" }
--
-- The model is what a tray backend draws: id, title, tooltip, icon, items, visible. A menu item's
-- D-Bus number is its position in `model.items` (1-based); 0 is the menu itself.
--
-- Boundaries: pure. Strings in, tables out; no D-Bus and no I/O (modules/tray/helpers/sni.lua does both).
local json = require("modules.core.json")
local utf8x = require("modules.core.utf8x")

local Menu = {}

Menu.PROTOCOL = 1
Menu.USAGE = "usage: love modules/tray/helpers/linux [--probe] [--id PROGRAM_ID]"

--- A model before any command, for the program `program_id`.
function Menu.model(program_id)
  return {
    program_id = program_id, title = program_id, tooltip = "", icon = "application-x-executable",
    items = {},          -- { id, label, enabled, checked } | { separator = true }
    visible = true,
  }
end

--- The helper's own arguments -> { id, probe }, or nil for a usage error.
function Menu.parse_args(argv)
  local out, index = { id = "ai-wright", probe = false }, 1
  while index <= #argv do
    if argv[index] == "--probe" then
      out.probe = true
    elseif argv[index] == "--id" and argv[index + 1] ~= nil then
      index = index + 1
      out.id = argv[index]
    else
      return nil
    end
    index = index + 1
  end
  return out
end

--- True for text D-Bus can carry: valid UTF-8 (no surrogates) with no NUL.
function Menu.valid_text(text)
  if text:find("\0", 1, true) then return false end
  local index = 1
  while index <= #text do
    local cp, after = utf8x.decode_at(text, index)
    if after == index + 1 and text:byte(index) >= 0x80 then return false end
    if (cp >= 0xD800 and cp <= 0xDFFF) or cp > 0x10FFFF then return false end
    index = after
  end
  return true
end

local function mark_of(value)
  local meta = getmetatable(value)
  return type(meta) == "table" and meta.__json or nil
end

local function truthy(value)
  if value == nil or value == false or value == 0 or value == "" or value == json.null then return false end
  if type(value) == "table" then return next(value) ~= nil end
  return true
end

local function is_list(value)
  return type(value) == "table" and value ~= json.null and mark_of(value) ~= "object"
    and (next(value) == nil or value[1] ~= nil)
end

local function is_object(value)
  if type(value) ~= "table" or value == json.null then return false end
  return mark_of(value) == "object" or (next(value) ~= nil and value[1] == nil)
end

local function text(value, what)
  if not Menu.valid_text(value) then error(what .. " is not valid text", 0) end
  return value
end

--- The `items` of a menu command, checked and copied. Raises with the reason.
function Menu.clean_items(raw)
  if not is_list(raw) then error("menu items must be a list", 0) end
  local items = {}
  for index = 1, #raw do
    local entry = raw[index]
    if not is_object(entry) then error("a menu item must be an object", 0) end
    if truthy(entry.separator) then
      items[#items + 1] = { separator = true }
    else
      local id = entry.id
      if type(id) ~= "string" or id == "" then error("a menu item needs an id", 0) end
      local label = entry.label
      if type(label) == "number" or type(label) == "boolean" then label = tostring(label)
      elseif type(label) ~= "string" then label = id end
      local checked = entry.checked
      if type(checked) ~= "boolean" then checked = nil end
      items[#items + 1] = { id = text(id, "a menu id"), label = text(label, "a menu label"),
        enabled = entry.enabled ~= false, checked = checked }
    end
  end
  return items
end

local function failed(message)
  return { event = { event = "error", message = message } }
end

--- Apply one command line to `model`. Returns { event = reply or nil, changed = "set" | "menu" |
--- "visible" | nil, quit = true | nil }. Never raises: a bad line is an `error` event.
function Menu.command(model, line)
  local ok, command = pcall(function()
    assert(Menu.valid_text(line), "not valid UTF-8")
    local value = json.decode(line)
    assert(is_object(value) and type(value.cmd) == "string", "not a command object")
    return value
  end)
  if not ok then return failed("bad command line: " .. tostring(command)) end
  local name = command.cmd
  local applied, result = pcall(function()
    if name == "set" then
      local fields = {}
      for _, key in ipairs({ "icon", "tooltip", "title" }) do
        if type(command[key]) == "string" then fields[key] = text(command[key], key) end
      end
      for key, value in pairs(fields) do model[key] = value end
      return { changed = "set", event = { event = "applied", cmd = "set" } }
    elseif name == "menu" then
      model.items = Menu.clean_items(command.items)
      return { changed = "menu", event = { event = "applied", cmd = "menu", items = #model.items } }
    elseif name == "show" or name == "hide" then
      model.visible = name == "show"
      return { changed = "visible", event = { event = "applied", cmd = name } }
    elseif name == "quit" then
      return { quit = true }
    end
    return failed("unknown command: " .. (Menu.valid_text(name) and name or "?"))
  end)
  if not applied then return failed(name .. " failed: " .. tostring(result)) end
  return result
end

--- The dbusmenu properties of item `index` (0: the menu itself) as { name = { signature, value } },
--- or nil when there is no such item.
function Menu.properties(model, index)
  if index == 0 then return { ["children-display"] = { "s", "submenu" } } end
  local item = model.items[index]
  if not item then return nil end
  if item.separator then return { type = { "s", "separator" } } end
  local out = { label = { "s", item.label }, enabled = { "b", item.enabled }, visible = { "b", true } }
  if item.checked ~= nil then
    out["toggle-type"] = { "s", "checkmark" }
    out["toggle-state"] = { "i", item.checked and 1 or 0 }
  end
  return out
end

--- A dbusmenu event on item `index`. Returns whether there is such an item, and the event to send
--- the program (an enabled item clicked) or nil.
function Menu.clicked(model, index, event_id)
  local item = index >= 1 and model.items[index] or nil
  if not item then return false end
  if event_id == "clicked" and not item.separator and item.enabled then
    return true, { event = "chosen", id = item.id }
  end
  return true
end

--- The icon setting split for a StatusNotifierItem: an absolute path gives (its base name without the
--- extension, its directory, the path to load pixels from); a theme name gives (name, "", nil).
function Menu.icon(icon)
  if icon:sub(1, 1) ~= "/" then return icon, "", nil end
  local directory, base = icon:match("^(.*)/([^/]*)$")
  directory = directory:gsub("/+$", "")
  if directory == "" then directory = "/" end
  local stem = base:match("^(%.*[^%.].*)%.[^%.]*$")
  return stem or base, directory, icon
end

return Menu
