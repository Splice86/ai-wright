-- Read an AT-SPI application the way a screen reader does: through libatspi, the library Orca uses
-- (LuaJIT FFI, nothing to install beyond at-spi2-core).
--
--   love tools/a11y-atspi --probe --program NAME [--press LABEL] [--events SECONDS] [--wait SECONDS]
--
-- Prints one JSON object per element (role, name, states, extents, actions, value, text), then, with
-- `--press`, runs the first action of the first element named LABEL and prints its result, and with
-- `--events`, every focus, state, property and children event received for that long. It is how
-- `server.lua` is checked against a real AT-SPI client; it changes nothing but what it presses.
-- Exit codes: 0; 1 no such application, nothing to press, or a refused press; 2 bad arguments.
local ffi = require("ffi")
local gio = require("modules.core.gio")
local json = require("modules.core.json")

local Probe = {}

local CDEF = [[
void g_usleep(unsigned long microseconds);
  typedef struct _AtspiAccessible AtspiAccessible;
  typedef struct _AtspiStateSet AtspiStateSet;
  typedef struct _AtspiEventListener AtspiEventListener;
  typedef struct { char *type; AtspiAccessible *source; int detail1; int detail2; } AtspiEvent;
  typedef struct { int x, y, width, height; } AtspiRect;
  typedef struct { char *data; unsigned int len; } ai_probe_array;
  typedef struct { int value; const char *value_name; const char *value_nick; } ai_probe_enum_value;
  typedef void (*ai_probe_listener)(AtspiEvent *, void *);

  void *g_type_class_ref(size_t);
  ai_probe_enum_value *g_enum_get_value(void *, int);
  void g_array_unref(ai_probe_array *);
  void g_boxed_free(size_t, void *);

  int atspi_init(void);
  AtspiAccessible *atspi_get_desktop(int);
  int atspi_accessible_get_child_count(AtspiAccessible *, GError **);
  AtspiAccessible *atspi_accessible_get_child_at_index(AtspiAccessible *, int, GError **);
  char *atspi_accessible_get_name(AtspiAccessible *, GError **);
  char *atspi_accessible_get_role_name(AtspiAccessible *, GError **);
  AtspiStateSet *atspi_accessible_get_state_set(AtspiAccessible *);
  ai_probe_array *atspi_state_set_get_states(AtspiStateSet *);
  size_t atspi_state_type_get_type(void);
  ai_probe_array *atspi_accessible_get_interfaces(AtspiAccessible *);
  AtspiRect *atspi_component_get_extents(AtspiAccessible *, int, GError **);
  int atspi_action_get_n_actions(AtspiAccessible *, GError **);
  char *atspi_action_get_action_name(AtspiAccessible *, int, GError **);
  int atspi_action_do_action(AtspiAccessible *, int, GError **);
  double atspi_value_get_minimum_value(AtspiAccessible *, GError **);
  double atspi_value_get_current_value(AtspiAccessible *, GError **);
  double atspi_value_get_maximum_value(AtspiAccessible *, GError **);
  char *atspi_text_get_text(AtspiAccessible *, int, int, GError **);
  size_t atspi_event_get_type(void);
  AtspiEventListener *atspi_event_listener_new(ai_probe_listener, void *, void *);
  int atspi_event_listener_register(AtspiEventListener *, const char *, GError **);
]]

local COORD_WINDOW = 1
local EVENTS = { "object:state-changed:focused", "object:state-changed:checked", "object:children-changed",
  "object:property-change:accessible-name", "object:property-change:accessible-value" }

local atspi, glib, gobject

--- Load libatspi and what the probe needs. Returns the libatspi namespace, or nil and why.
function Probe.load()
  if atspi then return atspi end
  local ok, why = gio.load()
  if not ok then return nil, why end
  local library
  ok, library = pcall(ffi.load, "libatspi.so.0")
  if not ok then return nil, "libatspi could not be loaded: " .. tostring(library) end
  ffi.cdef(CDEF)
  glib, gobject = ffi.load("libglib-2.0.so.0"), ffi.load("libgobject-2.0.so.0")
  atspi = library
  return atspi
end

local function failure(err)
  local message = ffi.string(err[0].message)
  glib.g_error_free(err[0])
  err[0] = nil
  error(message, 0)
end

-- Call a libatspi function whose last argument is a GError**; a failure raises.
local function checked(name, ...)
  local err = ffi.new("GError *[1]")
  local count = select("#", ...)
  local args = { ... }
  args[count + 1] = err
  local result = atspi[name](unpack(args, 1, count + 1))
  if err[0] ~= nil then failure(err) end
  return result
end

local function owned_string(pointer)
  if pointer == nil then return "" end
  local text = ffi.string(pointer)
  glib.g_free(pointer)
  return text
end

local function name_of(accessible)
  return owned_string(checked("atspi_accessible_get_name", accessible))
end

local function object(pointer)
  if pointer == nil then return nil end
  return ffi.gc(pointer, function(p) gobject.g_object_unref(p) end)
end

local function child(accessible, index)
  return object(checked("atspi_accessible_get_child_at_index", accessible, index))
end

local state_class = nil
local function states_of(accessible)
  local set = atspi.atspi_accessible_get_state_set(accessible)
  local out = json.array({})
  if set == nil then return out end
  local array = atspi.atspi_state_set_get_states(set)
  state_class = state_class or gobject.g_type_class_ref(atspi.atspi_state_type_get_type())
  local values = ffi.cast("int *", array.data)
  for index = 0, array.len - 1 do
    local value = gobject.g_enum_get_value(state_class, values[index])
    out[#out + 1] = value ~= nil and ffi.string(value.value_nick) or tostring(values[index])
  end
  glib.g_array_unref(array)
  gobject.g_object_unref(set)
  table.sort(out)
  return out
end

local function interfaces_of(accessible)
  local array = atspi.atspi_accessible_get_interfaces(accessible)
  local out, has = json.array({}), {}
  if array == nil then return out, has end
  local values = ffi.cast("char **", array.data)
  for index = 0, array.len - 1 do
    local name = owned_string(values[index])
    out[#out + 1], has[name] = name, true
  end
  glib.g_array_unref(array)
  return out, has
end

local function action_name(accessible, index)
  return owned_string(checked("atspi_action_get_action_name", accessible, index))
end

local function describe(accessible, depth)
  local item = { depth = depth, role = owned_string(checked("atspi_accessible_get_role_name", accessible)),
    name = name_of(accessible), states = states_of(accessible) }
  local names, has = interfaces_of(accessible)
  item.interfaces = names
  if has.Component then
    local e = checked("atspi_component_get_extents", accessible, COORD_WINDOW)
    item.extents = { e.x, e.y, e.width, e.height }
    glib.g_free(e)
  end
  if has.Action then
    item.actions = json.array({})
    for index = 0, checked("atspi_action_get_n_actions", accessible) - 1 do
      item.actions[index + 1] = action_name(accessible, index)
    end
  end
  if has.Value then
    item.value = { checked("atspi_value_get_minimum_value", accessible),
      checked("atspi_value_get_current_value", accessible), checked("atspi_value_get_maximum_value", accessible) }
  end
  if has.Text then item.text = owned_string(checked("atspi_text_get_text", accessible, 0, -1)) end
  return item
end

local function walk(accessible, depth, out)
  out[#out + 1] = { accessible = accessible, item = describe(accessible, depth) }
  for index = 0, checked("atspi_accessible_get_child_count", accessible) - 1 do
    local found = child(accessible, index)
    if found then walk(found, depth + 1, out) end
  end
end

local function pump(seconds)
  local deadline = gio.monotonic() + seconds
  repeat
    while gio.iterate(false) do end
    glib.g_usleep(10000)        -- in this process: a shell per tick would swallow Ctrl-C
  until gio.monotonic() >= deadline
end

local function find_program(name, wait)
  local deadline = gio.monotonic() + wait
  while true do
    local desktop = object(atspi.atspi_get_desktop(0))
    for index = 0, checked("atspi_accessible_get_child_count", desktop) - 1 do
      -- another program on the desktop may be gone or silent: it is not the one asked for
      local ok, program, found = pcall(function()
        local one = child(desktop, index)
        return one, one ~= nil and name_of(one) == name
      end)
      if ok and found then return program end
    end
    if gio.monotonic() > deadline then return nil end
    pump(0.2)
  end
end

local function say(value)
  io.stdout:write(json.encode(value), "\n")
  io.stdout:flush()
end

local function parse(argv)
  local out = { program = "ai-wright", events = 0, wait = 10 }
  -- the second name of --program is deprecated
  local keys = { ["--program"] = "program", ["--app"] = "program", -- deprecated
    ["--press"] = "press", ["--events"] = "events", ["--wait"] = "wait" }
  local index = 1
  while index <= #argv do
    local word = argv[index]
    local flag, value = word:match("^(%-%-[%w]+)=(.*)$")
    flag = flag or word
    local key = keys[flag]
    if not key then return nil, "unknown argument: " .. word end
    if not value then
      index = index + 1
      value = argv[index]
      if value == nil then return nil, "missing a value after " .. word end
    end
    if key == "events" or key == "wait" then
      value = tonumber(value)
      if not value then return nil, flag .. " wants a number of seconds" end
    end
    out[key] = value
    index = index + 1
  end
  return out
end

local function run(options)
  assert(atspi.atspi_init() < 2, "atspi_init failed: is the accessibility bus there?")
  local program = find_program(options.program, options.wait)
  if not program then
    say({ error = "no application named " .. options.program })
    return 1
  end
  local seen = {}
  -- Anchored here for the life of the process: libatspi keeps the pointer.
  Probe.callback = ffi.cast("ai_probe_listener", function(event)
    local ok, why = pcall(function()
      local source = nil
      if event.source ~= nil then
        local named, name = pcall(name_of, event.source)
        if named then source = name end
      end
      seen[#seen + 1] = { type = ffi.string(event.type), source = source, detail1 = event.detail1 }
    end)
    pcall(gobject.g_boxed_free, atspi.atspi_event_get_type(), event)
    if not ok then io.stderr:write("event: " .. tostring(why) .. "\n") end
  end)
  Probe.listener = atspi.atspi_event_listener_new(Probe.callback, nil, nil)
  for _, kind in ipairs(EVENTS) do checked("atspi_event_listener_register", Probe.listener, kind) end

  local found = {}
  walk(program, 0, found)
  for _, entry in ipairs(found) do say(entry.item) end
  local code = 0
  if options.press then
    local target = nil
    for _, entry in ipairs(found) do
      if entry.item.name == options.press and entry.item.actions and #entry.item.actions > 0 then
        target = entry.accessible
        break
      end
    end
    if not target then
      say({ error = "nothing named '" .. options.press .. "' with an action" })
      code = 1
    else
      local action = action_name(target, 0)       -- before: the press may remove the element
      local ok = checked("atspi_action_do_action", target, 0) ~= 0
      say({ pressed = options.press, action = action, result = ok })
      code = ok and 0 or 1
    end
  end
  if options.events > 0 then
    pump(options.events)
    for _, event in ipairs(seen) do say({ event = event }) end
  end
  return code
end

--- Run the probe with `argv`. Returns the exit code.
function Probe.main(argv)
  local options, why = parse(argv)
  if not options then
    io.stderr:write(why, "\n")
    return 2
  end
  local loaded
  loaded, why = Probe.load()
  if not loaded then
    say({ error = why })
    return 1
  end
  local ok, code = pcall(run, options)
  if not ok then
    say({ error = tostring(code) })
    return 1
  end
  return code
end

return Probe
