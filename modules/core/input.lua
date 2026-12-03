-- Input: one event shape for every host.
--
-- A backend converts its native events into these tables and hands them to `ui:queue`:
--
--   { type = "pointer_move", x = 10, y = 20 }
--   { type = "pointer_leave" }                              -- the cursor left the window, or it lost focus
--   { type = "pointer_down", x = 10, y = 20, button = 1 }   -- 1 left, 2 right, 3 middle
--   { type = "pointer_up",   x = 10, y = 20, button = 1 }
--   { type = "wheel",        x = 10, y = 20, dx = 0, dy = -2 }
--   { type = "key",   key = "s", mods = { ctrl = true }, repeat = false }
--   { type = "text",  text = "s" }
--   { type = "focus_lost" }
--   { type = "resize", width = 800, height = 600 }
--
-- Key names are canonical and lower case: "enter" (not "return"), "esc" (not "escape"),
-- "left", "right", "up", "down", "backspace", "delete", "tab", "space", "home", "end",
-- "pageup", "pagedown", a single printable character, or "f1".."f24".

local input = {}

local ALIAS = {
  ["return"] = "enter",
  ["escape"] = "esc",
  ["kpenter"] = "enter",
  ["del"] = "delete",
  ["ins"] = "insert",
  ["prior"] = "pageup",
  ["next"] = "pagedown",
  [" "] = "space",
  ["ctrl"] = "ctrl",
  ["control"] = "ctrl",
  ["super"] = "cmd",
  ["meta"] = "cmd",
  ["command"] = "cmd",
  ["option"] = "alt",
}

function input.key_name(key)
  if not key then return nil end
  key = tostring(key):lower()
  return ALIAS[key] or key
end

--- Normalize a raw event in place (and return it). Unknown fields are left alone so a host
--- can attach whatever it needs (a scancode, a finger id) without the library complaining.
function input.normalize(event)
  if not event or not event.type then return nil end
  if event.type == "key_down" then event.type = "key" end
  if event.type == "key_up" then event.type = "key_up" end
  if event.type == "key" then
    event.key = input.key_name(event.key)
    event.mods = event.mods or {}
    -- `repeat` is a Lua keyword; the field is `is_repeat` so it can be read with a dot.
    if event.is_repeat == nil then event.is_repeat = event["repeat"] == true end
  end
  if event.type == "key_up" then
    event.key = input.key_name(event.key)
    event.mods = event.mods or {}
  end
  if event.type == "touch_down" or event.type == "touch_move"
    or event.type == "touch_up" or event.type == "touch_cancel" then
    event.id = event.id or 0
    event.touch = true
  end
  if event.type == "resize" then
    event.width = event.width or event.w
    event.height = event.height or event.h
  end
  return event
end

--- A modifier set from a list of names: `input.mods("ctrl", "shift")`.
function input.mods(...)
  local set = {}
  for index = 1, select("#", ...) do
    local name = select(index, ...)
    if name then set[input.key_name(name)] = true end
  end
  return set
end

-- -- bindings ------------------------------------------------------------

local BINDING_CACHE = {}

--- Parse "mod+shift+s" into `{ key = "s", mods = { mod = true, shift = true } }`.
--- `mod` is resolved against the platform by `input.matches`.
function input.binding(text)
  local cached = BINDING_CACHE[text]
  if cached then return cached end
  local parsed = { key = nil, mods = {}, text = text }
  for part in tostring(text):gmatch("[^+]+") do
    local name = input.key_name(part)
    if name == "mod" or name == "ctrl" or name == "alt" or name == "shift" or name == "cmd" then
      parsed.mods[name] = true
    else
      parsed.key = name
    end
  end
  BINDING_CACHE[text] = parsed
  return parsed
end

--- `mod_key` is "cmd" on macOS and "ctrl" elsewhere. The library resolves it once, so a
--- binding says what a person means, not which OS they are on.
function input.matches(binding, key, mods, mod_key)
  local b = type(binding) == "table" and binding or input.binding(binding)
  if b.key ~= key then return false end
  mods = mods or {}
  mod_key = mod_key or "ctrl"
  local wanted = b.mods
  if (wanted.ctrl and not mods.ctrl) then return false end
  if (wanted.alt and not mods.alt) then return false end
  if (wanted.shift and not mods.shift) then return false end
  if (wanted.cmd and not mods.cmd) then return false end
  if wanted.mod then
    if not mods[mod_key] then return false end
  end
  -- A binding that asks for no modifier must not fire while a command modifier is held:
  -- otherwise pressing ctrl+c types "c" into the field as well as copying.
  local commanded = mods.ctrl or mods.alt or mods.cmd
  if not (wanted.ctrl or wanted.alt or wanted.cmd or wanted.mod) and commanded then
    return false
  end
  return true
end

--- Which command modifier a host uses. The library never asks the OS itself.
function input.mod_key(platform)
  if platform == "macos" or platform == "osx" or platform == "darwin" then return "cmd" end
  return "ctrl"
end

-- -- queue ---------------------------------------------------------------

local Queue = {}
Queue.__index = Queue

function input.queue()
  return setmetatable({ events = {} }, Queue)
end

function Queue:push(event)
  local normalized = input.normalize(event)
  if normalized then
    self.events[#self.events + 1] = normalized
  end
  return self
end

function Queue:drain()
  local events = self.events
  self.events = {}
  return events
end

function Queue:size()
  return #self.events
end

return input
