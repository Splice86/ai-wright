-- GLib and GIO through LuaJIT's FFI: GVariant, D-Bus and the GLib main loop, for the helper processes
-- that live on a desktop bus (the tray helper in `modules/tray`, the AT-SPI adapter in
-- `tools/a11y-atspi`). Nothing to compile or install: it loads the system's own libglib, libgobject and
-- libgio.
--
--   local gio = require("modules.core.gio")
--   assert(gio.load())                                   -- or nil, why
--   local bus = assert(gio.session_bus())
--   local reply = gio.call_sync(bus, { name = ..., path = ..., interface = ..., method = "NameHasOwner",
--     args = gio.variant("(s)", { "org.example" }), reply = "(b)", timeout = 2000 })   -- { true }
--   gio.every(50, function() ... return true end)
--   while running do gio.iterate(true) end
--
-- FOR A HELPER PROCESS, NOT FOR A PROGRAM'S FRAME. Loading it turns LuaJIT's compiler off for the
-- whole Lua state: GLib calls back into Lua from inside `g_main_context_iteration`, and LuaJIT aborts
-- the process when a callback arrives through a compiled call. Everything runs on the one thread that
-- calls `iterate`; GIO's own worker threads never enter Lua.
--
-- Values. `variant(signature, value)` builds a GVariant: booleans, numbers (range checked), strings
-- (valid UTF-8 without NUL), tuples and arrays as lists, `ay` as a string, dictionaries as tables,
-- and `v` as a GVariant already built. `unpack(variant)` goes back (a `v` unpacks to its content).
-- A built variant is "floating": the call, signal, reply or property getter it is handed to takes it.
--
-- Callbacks. Each kind of C callback is one `ffi.cast` closure, made once, kept for the life of the
-- process and routed to a Lua function by an integer in `user_data`. No Lua error leaves one: it is
-- caught and given to `gio.on_error(where, message)`.
--
-- Boundaries: an adapter over three shared libraries and a few POSIX calls. It holds the callbacks
-- and their handlers; it owns no bus names or objects of its own.
local ffi = require("ffi")
local bit = require("bit")

local gio = {}

local CDEF = [[
  typedef int gboolean;
  typedef unsigned int guint;
  typedef struct _GError { uint32_t domain; int code; char *message; } GError;
  typedef struct _GVariant GVariant;
  typedef struct _GVariantType GVariantType;
  typedef struct _GDBusConnection GDBusConnection;
  typedef struct _GDBusMethodInvocation GDBusMethodInvocation;
  typedef struct _GAsyncResult GAsyncResult;
  typedef struct _GDBusInterfaceInfo { int ref_count; char *name; } GDBusInterfaceInfo;
  typedef struct _GDBusNodeInfo { int ref_count; char *path; GDBusInterfaceInfo **interfaces; } GDBusNodeInfo;

  typedef void (*ai_gio_method_call)(GDBusConnection *, const char *, const char *, const char *, const char *,
    GVariant *, GDBusMethodInvocation *, void *);
  typedef GVariant *(*ai_gio_get_property)(GDBusConnection *, const char *, const char *, const char *,
    const char *, GError **, void *);
  typedef gboolean (*ai_gio_set_property)(GDBusConnection *, const char *, const char *, const char *,
    const char *, GVariant *, GError **, void *);
  typedef struct { ai_gio_method_call method_call; ai_gio_get_property get_property;
    ai_gio_set_property set_property; void *padding[8]; } ai_gio_vtable;
  typedef void (*ai_gio_async_ready)(void *, GAsyncResult *, void *);
  typedef void (*ai_gio_name_appeared)(GDBusConnection *, const char *, const char *, void *);
  typedef void (*ai_gio_name_event)(GDBusConnection *, const char *, void *);
  typedef gboolean (*ai_gio_source)(void *);
  typedef gboolean (*ai_gio_fd_source)(int, int, void *);

  void g_free(void *);
  void g_error_free(GError *);
  void g_set_error_literal(GError **, uint32_t, int, const char *);
  uint32_t g_dbus_error_quark(void);
  void g_object_unref(void *);
  int64_t g_get_monotonic_time(void);
  gboolean g_utf8_validate(const char *, ptrdiff_t, const char **);

  gboolean g_main_context_iteration(void *, gboolean);
  guint g_timeout_add(guint, ai_gio_source, void *);
  guint g_unix_signal_add(int, ai_gio_source, void *);
  guint g_unix_fd_add(int, int, ai_gio_fd_source, void *);
  gboolean g_source_remove(guint);

  GVariantType *g_variant_type_new(const char *);
  void g_variant_type_free(GVariantType *);
  GVariant *g_variant_new_boolean(gboolean);
  GVariant *g_variant_new_byte(uint8_t);
  GVariant *g_variant_new_int16(int16_t);
  GVariant *g_variant_new_uint16(uint16_t);
  GVariant *g_variant_new_int32(int32_t);
  GVariant *g_variant_new_uint32(uint32_t);
  GVariant *g_variant_new_int64(int64_t);
  GVariant *g_variant_new_uint64(uint64_t);
  GVariant *g_variant_new_handle(int32_t);
  GVariant *g_variant_new_double(double);
  GVariant *g_variant_new_string(const char *);
  GVariant *g_variant_new_object_path(const char *);
  GVariant *g_variant_new_signature(const char *);
  gboolean g_variant_is_object_path(const char *);
  gboolean g_variant_is_signature(const char *);
  GVariant *g_variant_new_variant(GVariant *);
  GVariant *g_variant_new_tuple(GVariant *const *, size_t);
  GVariant *g_variant_new_array(const GVariantType *, GVariant *const *, size_t);
  GVariant *g_variant_new_dict_entry(GVariant *, GVariant *);
  GVariant *g_variant_new_fixed_array(const GVariantType *, const void *, size_t, size_t);
  GVariant *g_variant_ref_sink(GVariant *);
  void g_variant_unref(GVariant *);
  const char *g_variant_get_type_string(GVariant *);
  gboolean g_variant_get_boolean(GVariant *);
  uint8_t g_variant_get_byte(GVariant *);
  int16_t g_variant_get_int16(GVariant *);
  uint16_t g_variant_get_uint16(GVariant *);
  int32_t g_variant_get_int32(GVariant *);
  uint32_t g_variant_get_uint32(GVariant *);
  int64_t g_variant_get_int64(GVariant *);
  uint64_t g_variant_get_uint64(GVariant *);
  int32_t g_variant_get_handle(GVariant *);
  double g_variant_get_double(GVariant *);
  const char *g_variant_get_string(GVariant *, size_t *);
  GVariant *g_variant_get_variant(GVariant *);
  size_t g_variant_n_children(GVariant *);
  GVariant *g_variant_get_child_value(GVariant *, size_t);
  const void *g_variant_get_fixed_array(GVariant *, size_t *, size_t);

  GDBusConnection *g_bus_get_sync(int, void *, GError **);
  GDBusConnection *g_dbus_connection_new_for_address_sync(const char *, int, void *, void *, GError **);
  const char *g_dbus_connection_get_unique_name(GDBusConnection *);
  void g_dbus_connection_set_exit_on_close(GDBusConnection *, gboolean);
  gboolean g_dbus_connection_flush_sync(GDBusConnection *, void *, GError **);
  GVariant *g_dbus_connection_call_sync(GDBusConnection *, const char *, const char *, const char *, const char *,
    GVariant *, const GVariantType *, int, int, void *, GError **);
  void g_dbus_connection_call(GDBusConnection *, const char *, const char *, const char *, const char *,
    GVariant *, const GVariantType *, int, int, void *, ai_gio_async_ready, void *);
  GVariant *g_dbus_connection_call_finish(GDBusConnection *, GAsyncResult *, GError **);
  gboolean g_dbus_connection_emit_signal(GDBusConnection *, const char *, const char *, const char *, const char *,
    GVariant *, GError **);
  GDBusNodeInfo *g_dbus_node_info_new_for_xml(const char *, GError **);
  guint g_dbus_connection_register_object(GDBusConnection *, const char *, GDBusInterfaceInfo *,
    const ai_gio_vtable *, void *, void *, GError **);
  gboolean g_dbus_connection_unregister_object(GDBusConnection *, guint);
  void g_dbus_method_invocation_return_value(GDBusMethodInvocation *, GVariant *);
  void g_dbus_method_invocation_return_dbus_error(GDBusMethodInvocation *, const char *, const char *);
  guint g_bus_watch_name_on_connection(GDBusConnection *, const char *, int, ai_gio_name_appeared,
    ai_gio_name_event, void *, void *);
  guint g_bus_own_name_on_connection(GDBusConnection *, const char *, int, ai_gio_name_event,
    ai_gio_name_event, void *, void *);
  void g_bus_unown_name(guint);
]]

local SESSION_BUS = 2
local AUTHENTICATION_CLIENT, MESSAGE_BUS_CONNECTION = 1, 8
local DBUS_ERROR_FAILED = 0
local IO_IN, IO_ERR, IO_HUP, IO_NVAL = 1, 8, 16, 32

local lib = nil           -- { glib, gobject, gio } once loaded

local LIBRARIES = {
  { "glib", "libglib-2.0.so.0" }, { "gobject", "libgobject-2.0.so.0" }, { "gio", "libgio-2.0.so.0" },
}

--- Where a Lua error raised inside a callback goes (it never reaches C). Replace it to log your own way.
function gio.on_error(where, message)
  io.stderr:write("gio: error in " .. tostring(where) .. ": " .. tostring(message) .. "\n")
  io.stderr:flush()
end

local function report(where, message) pcall(gio.on_error, where, message) end

--- Load the libraries (once) and turn the JIT off for this Lua state. Returns true, or nil and why.
function gio.load()
  if lib then return true end
  local loaded = {}
  for _, entry in ipairs(LIBRARIES) do
    local ok, handle = pcall(ffi.load, entry[2])
    if not ok then return nil, "the system library " .. entry[2] .. " could not be loaded: " .. tostring(handle) end
    loaded[entry[1]] = handle
  end
  local ok, why = pcall(ffi.cdef, CDEF)
  if not ok then return nil, "could not declare the GLib functions: " .. tostring(why) end
  -- One declaration each: another module may have declared one of these first.
  for _, line in ipairs({ "long read(int, void *, size_t);", "int getpid(void);", "int kill(int, int);" }) do
    pcall(ffi.cdef, line)
  end
  jit.off()
  jit.flush()
  lib = loaded
  return true
end

local function G()
  assert(lib, "gio: call gio.load() first")
  return lib.gio
end

-- Take a `GError **` that was filled: its message, and the error freed.
local function take_error(err)
  if err[0] == nil then return "unknown error" end
  local message = ffi.string(err[0].message)
  lib.glib.g_error_free(err[0])
  err[0] = nil
  return message
end

--- Seconds from a clock that never goes backwards.
function gio.monotonic()
  return tonumber(G().g_get_monotonic_time()) / 1e6
end

--- This process's id.
function gio.getpid()
  G()
  return ffi.C.getpid()
end

--- Is there a process with this id? (One owned by another user counts.)
function gio.pid_alive(pid)
  G()
  if ffi.C.kill(pid, 0) == 0 then return true end
  return ffi.errno() ~= 3                           -- ESRCH
end

--- What is waiting on file descriptor `fd`, at most 64 KiB; "" at end-of-file or on an error. Blocks
--- when nothing is there: call it when `watch_fd` says so.
function gio.read(fd)
  G()
  local buffer = ffi.new("char[?]", 65536)
  local n = tonumber(ffi.C.read(fd, buffer, 65536))
  if n <= 0 then return "" end
  return ffi.string(buffer, n)
end

--- True for text D-Bus can carry: valid UTF-8 with no NUL.
function gio.valid_string(text)
  return G().g_utf8_validate(text, #text, nil) ~= 0
end

-- -- GVariant --------------------------------------------------------------------------------------

-- The end (inclusive) of the complete type that starts at `at` in `signature`.
local function type_end(signature, at)
  local c = signature:sub(at, at)
  if c == "a" then return type_end(signature, at + 1) end
  if c == "(" or c == "{" then
    local close = c == "(" and ")" or "}"
    local i = at + 1
    while signature:sub(i, i) ~= close do
      assert(i <= #signature, "gio: unterminated type " .. signature)
      i = type_end(signature, i) + 1
    end
    return i
  end
  assert(c ~= "" and ("bynqiuxthdsogv"):find(c, 1, true), "gio: unknown type in signature " .. signature)
  return at
end

local function members(signature)
  local out, at = {}, 2
  while at < #signature do
    local stop = type_end(signature, at)
    out[#out + 1] = signature:sub(at, stop)
    at = stop + 1
  end
  return out
end

local types = {}          -- signature -> GVariantType, kept
local function variant_type(signature)
  local known = types[signature]
  if not known then
    known = G().g_variant_type_new(signature)
    types[signature] = known
  end
  return known
end

local RANGES = {
  y = { 0, 255 }, n = { -32768, 32767 }, q = { 0, 65535 }, i = { -2147483648, 2147483647 },
  u = { 0, 4294967295 }, x = { -2 ^ 53, 2 ^ 53 }, t = { 0, 2 ^ 53 }, h = { -2147483648, 2147483647 },
}
local INTEGERS = { y = "byte", n = "int16", q = "uint16", i = "int32", u = "uint32", x = "int64", t = "uint64",
  h = "handle" }

local build

local function string_of(value, what)
  assert(type(value) == "string", "gio: " .. what .. " wants a string, got " .. type(value))
  assert(gio.valid_string(value), "gio: " .. what .. " wants valid UTF-8 without NUL")
  return value
end

local function children_array(list)
  local array = ffi.new("GVariant *[?]", math.max(1, #list))
  for index, child in ipairs(list) do array[index - 1] = child end
  return array
end

-- The children `fill` puts into a list. When one of them cannot be built, those already built are
-- let go before the error goes on.
local function collect(fill)
  local list = {}
  local ok, why = pcall(fill, list)
  if not ok then
    for _, child in ipairs(list) do gio.drop(child) end
    error(why, 0)
  end
  return list
end

build = function(signature, value)
  local g, c = lib.gio, signature:sub(1, 1)
  if c == "b" then
    assert(type(value) == "boolean", "gio: b wants a boolean")
    return g.g_variant_new_boolean(value and 1 or 0)
  elseif INTEGERS[c] then
    local range = RANGES[c]
    assert(type(value) == "number" and value == math.floor(value) and value >= range[1] and value <= range[2],
      "gio: " .. c .. " wants a whole number in range, got " .. tostring(value))
    return g["g_variant_new_" .. INTEGERS[c]](value)
  elseif c == "d" then
    assert(type(value) == "number", "gio: d wants a number")
    return g.g_variant_new_double(value)
  elseif c == "s" then
    return g.g_variant_new_string(string_of(value, "s"))
  elseif c == "o" then
    string_of(value, "o")
    assert(g.g_variant_is_object_path(value) ~= 0, "gio: not an object path: " .. value)
    return g.g_variant_new_object_path(value)
  elseif c == "g" then
    string_of(value, "g")
    assert(g.g_variant_is_signature(value) ~= 0, "gio: not a signature: " .. value)
    return g.g_variant_new_signature(value)
  elseif c == "v" then
    assert(type(value) == "cdata", "gio: v wants a GVariant")
    return g.g_variant_new_variant(value)
  elseif c == "a" then
    local element = signature:sub(2)
    if element == "y" and type(value) == "string" then
      return g.g_variant_new_fixed_array(variant_type("y"), value, #value, 1)
    end
    assert(type(value) == "table", "gio: " .. signature .. " wants a table")
    local list = collect(function(list)
      if element:sub(1, 1) == "{" then
        local pair = members(element)
        local keys = {}
        for key in pairs(value) do keys[#keys + 1] = key end
        table.sort(keys)
        for _, key in ipairs(keys) do
          local k = build(pair[1], key)
          local ok, v = pcall(build, pair[2], value[key])
          if not ok then
            gio.drop(k)
            error(v, 0)
          end
          list[#list + 1] = g.g_variant_new_dict_entry(k, v)
        end
      else
        for index = 1, #value do list[index] = build(element, value[index]) end
      end
    end)
    return g.g_variant_new_array(variant_type(element), children_array(list), #list)
  elseif c == "(" then
    assert(type(value) == "table", "gio: " .. signature .. " wants a table")
    local list = collect(function(list)
      for index, member in ipairs(members(signature)) do
        assert(value[index] ~= nil, "gio: " .. signature .. " is missing member " .. index)
        list[index] = build(member, value[index])
      end
    end)
    return g.g_variant_new_tuple(children_array(list), #list)
  end
  error("gio: cannot build " .. signature)
end

--- A new floating GVariant of type `signature` from `value` (see the header). Raises on a value that
--- does not fit.
function gio.variant(signature, value)
  G()
  assert(type_end(signature, 1) == #signature, "gio: not one complete type: " .. signature)
  return build(signature, value)
end

-- Unpack a child that is ours to unref, whether or not unpacking it works.
local function take(child)
  local ok, value = pcall(gio.unpack, child)
  G().g_variant_unref(child)
  if not ok then error(value, 0) end
  return value
end

--- A GVariant as plain Lua: tuples and arrays are lists, `ay` a string, dictionaries tables.
function gio.unpack(variant)
  local g = G()
  local signature = ffi.string(g.g_variant_get_type_string(variant))
  local c = signature:sub(1, 1)
  if c == "b" then return g.g_variant_get_boolean(variant) ~= 0 end
  if INTEGERS[c] then return tonumber(g["g_variant_get_" .. INTEGERS[c]](variant)) end
  if c == "d" then return tonumber(g.g_variant_get_double(variant)) end
  if c == "s" or c == "o" or c == "g" then return ffi.string(g.g_variant_get_string(variant, nil)) end
  if c == "v" then return take(g.g_variant_get_variant(variant)) end
  if signature == "ay" then
    local n = ffi.new("size_t[1]")
    local data = g.g_variant_get_fixed_array(variant, n, 1)
    if tonumber(n[0]) == 0 then return "" end
    return ffi.string(data, n[0])
  end
  local out = {}
  local dictionary = signature:sub(1, 2) == "a{"
  for index = 0, tonumber(g.g_variant_n_children(variant)) - 1 do
    local value = take(g.g_variant_get_child_value(variant, index))
    if not dictionary then
      out[index + 1] = value
    elseif value[1] == value[1] then       -- a peer may send a NaN key, which a table cannot hold
      out[value[1]] = value[2]
    end
  end
  return out
end

--- The type string of a GVariant.
function gio.type_of(variant)
  return ffi.string(G().g_variant_get_type_string(variant))
end

--- Take a floating GVariant and let it go: for one that was built and will be handed to nobody.
function gio.drop(variant)
  local g = G()
  g.g_variant_unref(g.g_variant_ref_sink(variant))
end

-- -- callbacks -------------------------------------------------------------------------------------

local handlers = {}       -- id -> handler table
local next_id = 0
local casts = {}          -- the C callbacks, made once and never freed

local function remember(handler)
  next_id = next_id + 1
  handlers[next_id] = handler
  return next_id, ffi.cast("void *", ffi.cast("intptr_t", next_id))
end

local function handler_of(data)
  return handlers[tonumber(ffi.cast("intptr_t", data))]
end

local function text_of(pointer)
  if pointer == nil then return nil end
  return ffi.string(pointer)
end

local function callback(kind, make)
  local made = casts[kind]
  if not made then
    made = ffi.cast(kind, make())
    casts[kind] = made
  end
  return made
end

local function set_error(slot, message)
  lib.gio.g_set_error_literal(slot, lib.gio.g_dbus_error_quark(), DBUS_ERROR_FAILED,
    (tostring(message):gsub("[^\32-\126]", "?")))
end

-- A GSource callback that keeps running while the Lua function returns true. An error is reported and
-- keeps it: a timer or a watch must not vanish because one turn of it failed.
local function source_callback()
  return callback("ai_gio_source", function()
    return function(data)
      local handler = handler_of(data)
      if not handler then return 0 end
      local ok, keep = pcall(handler.fn)
      if not ok then report("a timer or signal", keep) return 1 end
      if keep then return 1 end
      handlers[handler.id] = nil
      return 0
    end
  end)
end

local function add_source(fn, start)
  local handler = { fn = fn }
  local id, data = remember(handler)
  handler.id = id
  return start(source_callback(), data)
end

--- Call `fn` every `ms` milliseconds while it returns true. Returns the source id.
function gio.every(ms, fn)
  local g = G()
  return add_source(fn, function(cb, data) return g.g_timeout_add(ms, cb, data) end)
end

--- Call `fn` when the process gets Unix signal `number`, while it returns true.
function gio.on_signal(number, fn)
  local g = G()
  return add_source(fn, function(cb, data) return g.g_unix_signal_add(number, cb, data) end)
end

--- Call `fn` whenever `fd` can be read or has closed, while it returns true.
function gio.watch_fd(fd, fn)
  local g = G()
  local handler = { fn = fn }
  local id, data = remember(handler)
  local cb = callback("ai_gio_fd_source", function()
    return function(_, _, user)
      local h = handler_of(user)
      if not h then return 0 end
      local ok, keep = pcall(h.fn)
      if not ok then report("an input watch", keep) return 1 end
      if keep then return 1 end
      handlers[h.id] = nil
      return 0
    end
  end)
  handler.id = id
  return g.g_unix_fd_add(fd, bit.bor(IO_IN, IO_HUP, IO_ERR, IO_NVAL), cb, data)
end

--- One turn of the main loop: dispatch what is ready; with `block`, wait for something first.
function gio.iterate(block)
  return G().g_main_context_iteration(nil, block and 1 or 0) ~= 0
end

-- -- D-Bus -----------------------------------------------------------------------------------------

--- The session bus, or nil and why.
function gio.session_bus()
  local g = G()
  local err = ffi.new("GError *[1]")
  local bus = g.g_bus_get_sync(SESSION_BUS, nil, err)
  if bus == nil then return nil, take_error(err) end
  return bus
end

--- A connection of its own to the message bus at `address`, or nil and why.
function gio.connect_bus(address)
  local g = G()
  local err = ffi.new("GError *[1]")
  local bus = g.g_dbus_connection_new_for_address_sync(address, AUTHENTICATION_CLIENT + MESSAGE_BUS_CONNECTION,
    nil, nil, err)
  if bus == nil then return nil, take_error(err) end
  return bus
end

--- The connection's unique name on its bus (":1.42").
function gio.unique_name(bus)
  return ffi.string(G().g_dbus_connection_get_unique_name(bus))
end

--- Send what is still queued on the connection (before the process ends).
function gio.flush(bus)
  local err = ffi.new("GError *[1]")
  if G().g_dbus_connection_flush_sync(bus, nil, err) == 0 then take_error(err) end
end

local function reply_value(result)
  local value = gio.unpack(result)
  lib.gio.g_variant_unref(result)
  return value
end

--- Call a method and wait. `call` is { name, path, interface, method, args (a tuple variant or nil),
--- reply (the expected signature or nil), timeout (ms) }. Returns the reply as a list, or nil and why.
function gio.call_sync(bus, call)
  local g = G()
  local err = ffi.new("GError *[1]")
  local result = g.g_dbus_connection_call_sync(bus, call.name, call.path, call.interface, call.method, call.args,
    call.reply and variant_type(call.reply) or nil, 0, call.timeout or -1, nil, err)
  if result == nil then return nil, take_error(err) end
  return reply_value(result)
end

--- `call_sync` without waiting: `done(reply)` or `done(nil, why)` is called from `iterate`.
function gio.call(bus, call, done)
  local g = G()
  local handler = { fn = done }
  local id, data = remember(handler)
  handler.id = id
  local cb = callback("ai_gio_async_ready", function()
    return function(source, result, user)
      local h = handler_of(user)
      if not h then return end
      handlers[h.id] = nil
      local ok, why = pcall(function()
        local err = ffi.new("GError *[1]")
        local reply = lib.gio.g_dbus_connection_call_finish(ffi.cast("GDBusConnection *", source), result, err)
        if reply == nil then h.fn(nil, take_error(err)) else h.fn(reply_value(reply)) end
      end)
      if not ok then report("a method reply", why) end
    end
  end)
  g.g_dbus_connection_call(bus, call.name, call.path, call.interface, call.method, call.args,
    call.reply and variant_type(call.reply) or nil, 0, call.timeout or -1, nil, cb, data)
end

--- Broadcast a signal. `args` is a tuple variant or nil. Returns true, or false and why.
function gio.emit(bus, path, interface, member, args)
  local g = G()
  local err = ffi.new("GError *[1]")
  if g.g_dbus_connection_emit_signal(bus, nil, path, interface, member, args, err) == 0 then
    return false, take_error(err)
  end
  return true
end

local nodes = {}          -- parsed introspection documents, kept alive for the registrations

--- Introspection XML (`<node>` with interfaces) -> { interface name = GDBusInterfaceInfo }. Raises.
function gio.interfaces(xml)
  local g = G()
  local err = ffi.new("GError *[1]")
  local node = g.g_dbus_node_info_new_for_xml(xml, err)
  if node == nil then error("gio: bad introspection XML: " .. take_error(err)) end
  nodes[#nodes + 1] = node
  local out, index = {}, 0
  while node.interfaces[index] ~= nil do
    out[ffi.string(node.interfaces[index].name)] = node.interfaces[index]
    index = index + 1
  end
  return out
end

--- Answer a method call: `value` is a tuple variant, or nil for an empty reply. Once per invocation.
function gio.reply(invocation, value)
  G().g_dbus_method_invocation_return_value(invocation, value)
end

--- Answer a method call with a D-Bus error. Once per invocation.
function gio.reply_error(invocation, name, message)
  message = tostring(message)
  if not gio.valid_string(message) then message = (message:gsub("[^\32-\126]", "?")) end
  G().g_dbus_method_invocation_return_dbus_error(invocation, name, message)
end

local vtable = nil

local function object_vtable()
  if vtable then return vtable end
  local method_call = callback("ai_gio_method_call", function()
    return function(_, sender, path, interface, method, parameters, invocation, data)
      -- `answered` guards the invocation: exactly one reply leaves it, whatever happens.
      local answered, deferred, fail = false, false, nil
      local ok, why = pcall(function()
        local object = handler_of(data)
        local call = { sender = text_of(sender), path = text_of(path), interface = text_of(interface),
          method = text_of(method), args = gio.unpack(parameters) }
        function call.answer(value)
          if answered then                       -- too late: the invocation is gone
            if value ~= nil then gio.drop(value) end
            return false
          end
          answered = true
          gio.reply(invocation, value)
          return true
        end
        function call.fail(name, message)
          if answered then return false end
          answered = true
          gio.reply_error(invocation, name, message)
          return true
        end
        function call.defer() deferred = true end
        fail = call.fail
        local value = object.call(call)
        if not answered and not deferred then call.answer(value) end
      end)
      if not ok then
        report("a method call", why)
        if fail then pcall(fail, "org.freedesktop.DBus.Error.Failed", why)
        else pcall(gio.reply_error, invocation, "org.freedesktop.DBus.Error.Failed", why) end
      end
    end
  end)
  local get_property = callback("ai_gio_get_property", function()
    return function(_, _, path, interface, property, error_slot, data)
      local ok, value = pcall(function()
        return handler_of(data).get(text_of(path), text_of(interface), text_of(property))
      end)
      if ok and value ~= nil then return value end
      if not ok then report("a property read", value) end
      pcall(set_error, error_slot, ok and "no such property here" or value)
      return nil
    end
  end)
  local set_property = callback("ai_gio_set_property", function()
    return function(_, _, path, interface, property, value, error_slot, data)
      local ok, accepted = pcall(function()
        local object = handler_of(data)
        return object.set and object.set(text_of(path), text_of(interface), text_of(property), gio.unpack(value))
      end)
      if ok and accepted then return 1 end
      if not ok then report("a property write", accepted) end
      pcall(set_error, error_slot, ok and "the property cannot be set" or accepted)
      return 0
    end
  end)
  vtable = ffi.new("ai_gio_vtable")
  vtable.method_call, vtable.get_property, vtable.set_property = method_call, get_property, set_property
  return vtable
end

local registrations = {}  -- registration id -> handler id

--- Export `interface` (from `interfaces`) at `path`. `object` is:
---   call(c) -> reply variant or nil; c = { sender, path, interface, method, args, answer(v),
---       fail(name, message), defer() }. After `defer()` the handler answers later with `answer` or
---       `fail`; only the first answer is sent. An error becomes a D-Bus error reply.
---   get(path, interface, property) -> variant, or nil for "no such property".
---   set(path, interface, property, value) -> true when accepted.
--- Returns the registration id, or nil and why.
function gio.register(bus, path, interface, object)
  local g = G()
  local id, data = remember(object)
  local err = ffi.new("GError *[1]")
  local registration = g.g_dbus_connection_register_object(bus, path, interface, object_vtable(), data, nil, err)
  if registration == 0 then
    handlers[id] = nil
    return nil, take_error(err)
  end
  registrations[registration] = id
  return registration
end

--- Withdraw an object registered with `register`.
function gio.unregister(bus, registration)
  G().g_dbus_connection_unregister_object(bus, registration)
  local id = registrations[registration]
  if id then
    handlers[id] = nil
    registrations[registration] = nil
  end
end

local function name_event(field)
  return function(_, _, data)
    local h = handler_of(data)
    if h and h[field] then
      local ok, why = pcall(h[field])
      if not ok then report("a bus name callback", why) end
    end
  end
end

local appeared_callback, vanished_callback, acquired_callback, lost_callback

--- Watch a bus name: `appeared(owner)` when it has an owner, `vanished()` when it has none.
function gio.watch_name(bus, name, appeared, vanished)
  local g = G()
  local _, data = remember({ appeared = appeared, vanished = vanished })
  appeared_callback = appeared_callback or ffi.cast("ai_gio_name_appeared", function(_, _, owner, user)
    local h = handler_of(user)
    if h and h.appeared then
      local ok, why = pcall(h.appeared, text_of(owner))
      if not ok then report("a bus name callback", why) end
    end
  end)
  vanished_callback = vanished_callback or ffi.cast("ai_gio_name_event", name_event("vanished"))
  return g.g_bus_watch_name_on_connection(bus, name, 0, appeared_callback, vanished_callback, data, nil)
end

local owned = {}          -- owner id -> handler id

--- Ask for a bus name; `acquired()` when it is ours, `lost()` if it cannot be. Returns the owner id.
function gio.own_name(bus, name, acquired, lost)
  local g = G()
  local id, data = remember({ acquired = acquired, lost = lost })
  acquired_callback = acquired_callback or ffi.cast("ai_gio_name_event", name_event("acquired"))
  lost_callback = lost_callback or ffi.cast("ai_gio_name_event", name_event("lost"))
  local owner = g.g_bus_own_name_on_connection(bus, name, 0, acquired_callback, lost_callback, data, nil)
  owned[owner] = id
  return owner
end

--- Give a name back.
function gio.unown_name(owner)
  G().g_bus_unown_name(owner)
  if owned[owner] then
    handlers[owned[owner]] = nil
    owned[owner] = nil
  end
end

return gio
