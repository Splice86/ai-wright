-- The D-Bus edge of the AT-SPI2 adapter: one ai-wright window on the accessibility bus.
--
-- The window runs with `--a11y PREFIX` and publishes its semantic tree to `PREFIX.json`; this
-- process reads it, serves it as an AT-SPI application (application -> frame -> elements), announces
-- what changed, and turns AT-SPI actions into lines in `PREFIX.actions.jsonl`. The window's process
-- never touches D-Bus. The mapping is `model.lua`; `main.lua` runs this under LÖVE with no window.
--
--   Server.main(argv) -> exit code     0 stopped or the window exited; 2 bad arguments or no bus
--
-- Boundaries: an adapter in the helper process only (modules/core/gio.lua turns the JIT off).
local gio = require("modules.core.gio")
local json = require("modules.core.json")
local fileio = require("modules.core.fileio")
local Model = require("model")

local Server = {}

Server.USAGE = [[usage: love tools/a11y-atspi --prefix PREFIX [--name NAME] [--pid PID] [--origin X,Y]
                             [--poll MS] [--verbose]
       love tools/a11y-atspi --probe [--program NAME] [--press LABEL] [--events SECONDS]
  --prefix PREFIX   the window's `--a11y` prefix (required)
  --name NAME       the application's and the frame's name (default: ai-wright)
  --pid PID         exit when this process (the window) exits
  --origin X,Y      the window's position on screen, added to SCREEN coordinates (default 0,0)
  --poll MS         how often to look at the snapshot (default 50)
  --verbose         log every event and request on stderr]]

local INTROSPECTION = [[
<node>
  <interface name="org.a11y.atspi.Accessible">
    <property name="Name" type="s" access="read"/>
    <property name="Description" type="s" access="read"/>
    <property name="Parent" type="(so)" access="read"/>
    <property name="ChildCount" type="i" access="read"/>
    <property name="Locale" type="s" access="read"/>
    <property name="AccessibleId" type="s" access="read"/>
    <property name="HelpText" type="s" access="read"/>
    <method name="GetChildAtIndex"><arg direction="in" type="i"/><arg direction="out" type="(so)"/></method>
    <method name="GetChildren"><arg direction="out" type="a(so)"/></method>
    <method name="GetIndexInParent"><arg direction="out" type="i"/></method>
    <method name="GetRelationSet"><arg direction="out" type="a(ua(so))"/></method>
    <method name="GetRole"><arg direction="out" type="u"/></method>
    <method name="GetRoleName"><arg direction="out" type="s"/></method>
    <method name="GetLocalizedRoleName"><arg direction="out" type="s"/></method>
    <method name="GetState"><arg direction="out" type="au"/></method>
    <method name="GetAttributes"><arg direction="out" type="a{ss}"/></method>
    <method name="GetApplication"><arg direction="out" type="(so)"/></method>
    <method name="GetInterfaces"><arg direction="out" type="as"/></method>
  </interface>
  <interface name="org.a11y.atspi.Application">
    <property name="ToolkitName" type="s" access="read"/>
    <property name="Version" type="s" access="read"/>
    <property name="AtspiVersion" type="s" access="read"/>
    <property name="Id" type="i" access="readwrite"/>
    <method name="GetLocale"><arg direction="in" type="u"/><arg direction="out" type="s"/></method>
    <method name="RegisterEventListener"><arg direction="in" type="s"/></method>
    <method name="DeregisterEventListener"><arg direction="in" type="s"/></method>
  </interface>
  <interface name="org.a11y.atspi.Cache">
    <method name="GetItems"><arg direction="out" type="a((so)(so)(so)iiassusau)"/></method>
  </interface>
  <interface name="org.a11y.atspi.Component">
    <method name="Contains"><arg direction="in" type="i"/><arg direction="in" type="i"/><arg direction="in" type="u"/><arg direction="out" type="b"/></method>
    <method name="GetAccessibleAtPoint"><arg direction="in" type="i"/><arg direction="in" type="i"/><arg direction="in" type="u"/><arg direction="out" type="(so)"/></method>
    <method name="GetExtents"><arg direction="in" type="u"/><arg direction="out" type="(iiii)"/></method>
    <method name="GetPosition"><arg direction="in" type="u"/><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetSize"><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetLayer"><arg direction="out" type="u"/></method>
    <method name="GetMDIZOrder"><arg direction="out" type="n"/></method>
    <method name="GrabFocus"><arg direction="out" type="b"/></method>
    <method name="GetAlpha"><arg direction="out" type="d"/></method>
  </interface>
  <interface name="org.a11y.atspi.Action">
    <property name="NActions" type="i" access="read"/>
    <method name="GetDescription"><arg direction="in" type="i"/><arg direction="out" type="s"/></method>
    <method name="GetName"><arg direction="in" type="i"/><arg direction="out" type="s"/></method>
    <method name="GetLocalizedName"><arg direction="in" type="i"/><arg direction="out" type="s"/></method>
    <method name="GetKeyBinding"><arg direction="in" type="i"/><arg direction="out" type="s"/></method>
    <method name="GetActions"><arg direction="out" type="a(sss)"/></method>
    <method name="DoAction"><arg direction="in" type="i"/><arg direction="out" type="b"/></method>
  </interface>
  <interface name="org.a11y.atspi.Value">
    <property name="MinimumValue" type="d" access="read"/>
    <property name="MaximumValue" type="d" access="read"/>
    <property name="MinimumIncrement" type="d" access="read"/>
    <property name="CurrentValue" type="d" access="readwrite"/>
    <property name="Text" type="s" access="read"/>
  </interface>
  <interface name="org.a11y.atspi.Text">
    <property name="CharacterCount" type="i" access="read"/>
    <property name="CaretOffset" type="i" access="read"/>
    <method name="GetText"><arg direction="in" type="i"/><arg direction="in" type="i"/><arg direction="out" type="s"/></method>
    <method name="GetStringAtOffset"><arg direction="in" type="i"/><arg direction="in" type="u"/><arg direction="out" type="s"/><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetTextAtOffset"><arg direction="in" type="i"/><arg direction="in" type="u"/><arg direction="out" type="s"/><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetCharacterAtOffset"><arg direction="in" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetNSelections"><arg direction="out" type="i"/></method>
    <method name="GetSelection"><arg direction="in" type="i"/><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetAttributes"><arg direction="in" type="i"/><arg direction="out" type="a{ss}"/><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetAttributeRun"><arg direction="in" type="i"/><arg direction="in" type="b"/><arg direction="out" type="a{ss}"/><arg direction="out" type="i"/><arg direction="out" type="i"/></method>
    <method name="GetDefaultAttributes"><arg direction="out" type="a{ss}"/></method>
    <method name="GetDefaultAttributeSet"><arg direction="out" type="a{ss}"/></method>
  </interface>
</node>
]]

local ACCESSIBLE, APPLICATION = "org.a11y.atspi.Accessible", "org.a11y.atspi.Application"
local COMPONENT, ACTION = "org.a11y.atspi.Component", "org.a11y.atspi.Action"
local VALUE, TEXT = "org.a11y.atspi.Value", "org.a11y.atspi.Text"
local CACHE, CACHE_PATH = "org.a11y.atspi.Cache", "/org/a11y/atspi/cache"
local REGISTRY = "org.a11y.atspi.Registry"
local ROOT, FRAME, NULL = Model.ROOT, Model.FRAME, Model.NULL
local TOOLKIT_VERSION = "1"
local SIGINT, SIGTERM = 2, 15

local function log(fields)
  io.stderr:write(json.encode(fields), "\n")
  io.stderr:flush()
end

--- argv -> options { prefix, name, pid, origin = { x, y }, poll, verbose, help }, or nil and why.
function Server.parse(argv)
  local out = { name = "ai-wright", pid = 0, origin = { 0, 0 }, poll = 50, verbose = false }
  local takes = { prefix = true, name = true, pid = true, origin = true, poll = true }
  local index = 1
  local function whole(text) return text:match("^%s*[-+]?%d+%s*$") and tonumber(text) end
  while index <= #argv do
    local word = argv[index]
    local key, value = word:match("^%-%-([%w]+)=(.*)$")
    key = key or word:match("^%-%-([%w]+)$")
    if key == "verbose" and not value then
      out.verbose = true
    elseif (key == "help" and not value) or word == "-h" then
      out.help = true
    elseif key and takes[key] then
      if not value then
        index = index + 1
        value = argv[index]
        if value == nil then return nil, "missing a value after " .. word end
      end
      if key == "pid" or key == "poll" then
        out[key] = whole(value)
        if not out[key] then return nil, "--" .. key .. " wants a whole number: " .. value end
      elseif key == "origin" then
        local x, y = value:match("^([^,]*),?(.*)$")
        out.origin = { x == "" and 0 or whole(x), y == "" and 0 or whole(y) }
        if not (out.origin[1] and out.origin[2]) then return nil, "--origin wants X,Y: " .. value end
      else
        out[key] = value
      end
    else
      return nil, "unknown argument: " .. word
    end
    index = index + 1
  end
  if not out.prefix and not out.help then return nil, "--prefix is required" end
  out.poll = math.max(1, out.poll)
  return out
end

local Adapter = {}
Adapter.__index = Adapter

local function a11y_bus()
  local session, why = gio.session_bus()
  if not session then error(why, 0) end
  local reply
  reply, why = gio.call_sync(session, { name = "org.a11y.Bus", path = "/org/a11y/bus", interface = "org.a11y.Bus",
    method = "GetAddress", reply = "(s)", timeout = 5000 })
  if not reply then error(why, 0) end
  local bus
  bus, why = gio.connect_bus(reply[1])
  if not bus then error(why, 0) end
  return bus
end

-- The window on the accessibility bus: the current model, the registrations, the requests.
local function new_adapter(options)
  local bus = a11y_bus()
  local locale = nil
  for _, name in ipairs({ "LC_ALL", "LC_MESSAGES", "LANG" }) do
    local value = os.getenv(name)
    if value and value ~= "" then locale = value break end
  end
  locale = (locale or "C"):match("^[^%.]*")
  if not gio.valid_string(locale) or not gio.valid_string(options.name) then error("the name or locale is not UTF-8", 0) end
  local self = setmetatable({
    options = options, bus = bus, name = gio.unique_name(bus), locale = locale,
    paths = { json = options.prefix .. ".json", actions = options.prefix .. ".actions.jsonl" },
    model = Model.EMPTY, payload = nil, registered = {}, program_id = 0,
    desktop = { REGISTRY, ROOT }, requests = nil, running = true,
    interfaces = gio.interfaces(INTROSPECTION),
  }, Adapter)
  self.object = {
    call = function(call) return self:on_call(call) end,
    get = function(path, interface, property) return self:on_get(path, interface, property) end,
    set = function(path, interface, property, value) return self:on_set(path, interface, property, value) end,
  }
  return self
end

function Adapter:ref(path)
  if path == NULL then return { "", NULL } end
  return { self.name, path }
end

-- -- registration ----------------------------------------------------------------------------------

function Adapter:register(path, interfaces)
  local have = self.registered[path]
  if not have then
    have = {}
    self.registered[path] = have
  end
  local wanted = {}
  for _, name in ipairs(interfaces) do wanted[name] = true end
  for name, registration in pairs(have) do
    if not wanted[name] then
      gio.unregister(self.bus, registration)
      have[name] = nil
    end
  end
  for _, name in ipairs(interfaces) do
    if not have[name] then
      local registration, why = gio.register(self.bus, path, self.interfaces[name], self.object)
      if not registration then error("could not export " .. name .. ": " .. tostring(why), 0) end
      have[name] = registration
    end
  end
end

function Adapter:unregister(path)
  for _, registration in pairs(self.registered[path] or {}) do gio.unregister(self.bus, registration) end
  self.registered[path] = nil
end

function Adapter:start()
  self:register(ROOT, { ACCESSIBLE, APPLICATION })
  self:register(FRAME, { ACCESSIBLE, COMPONENT })
  -- libatspi asks every new application for its cache. An empty one means "ask me": every property
  -- is then read on demand and kept current by the events, so nothing here can go stale.
  self:register(CACHE_PATH, { CACHE })
  local reply, why = gio.call_sync(self.bus, { name = REGISTRY, path = ROOT, interface = "org.a11y.atspi.Socket",
    method = "Embed", args = gio.variant("((so))", { { self.name, ROOT } }), reply = "((so))", timeout = 5000 })
  if not reply then error(why, 0) end
  self.desktop = reply[1]
  log({ kind = "atspi", name = "embedded", bus_name = self.name, desktop = self.desktop })
  self:emit(Model.event(FRAME, "Activate", "", 0, 0, nil, "org.a11y.atspi.Event.Window"))
end

-- -- the snapshot ----------------------------------------------------------------------------------

function Adapter:poll()
  -- Writes are atomic renames; a file that is missing or not yet whole is read on a later turn.
  local payload = fileio.read_all(self.paths.json)
  if payload and payload ~= self.payload and gio.valid_string(payload) then
    local ok, snapshot = pcall(json.decode, payload)
    if ok and snapshot ~= nil then
      self.payload = payload
      self:apply(snapshot)
    end
  end
  self:settle()
  if self.options.pid ~= 0 and not gio.pid_alive(self.options.pid) then
    log({ kind = "atspi", name = "window_exited", pid = self.options.pid })
    self.running = false
  end
end

function Adapter:apply(snapshot)
  if not self.requests then self.requests = Model.requests(Model.first_seq(snapshot)) end
  local new, old = Model.build(snapshot), self.model
  for _, node in ipairs(old.nodes) do
    if not new.by_path[node.path] then self:unregister(node.path) end
  end
  for _, node in ipairs(new.nodes) do self:register(node.path, node.interfaces) end
  self.model = new
  for _, item in ipairs(Model.diff(old, new)) do self:emit(item) end
end

-- One event signal. One that cannot be sent (a name that is not valid text) is logged and skipped.
function Adapter:emit(item)
  local ok, why = pcall(function()
    local kind, data = item.data[1], item.data[2]
    local value
    if kind == "ref" then value = gio.variant("(so)", self:ref(data)) else value = gio.variant(kind, data) end
    assert(gio.emit(self.bus, item.path, item.interface, item.member,
      gio.variant("(siiva{sv})", { item.detail, item.detail1, item.detail2, value, {} })))
  end)
  if not ok then log({ kind = "atspi", name = "event_failed", member = item.member, error = tostring(why) }) end
  if ok and self.options.verbose then
    log({ kind = "atspi", name = "event", member = item.member, detail = item.detail,
      detail1 = item.detail1, path = item.path })
  end
end

-- -- requests --------------------------------------------------------------------------------------

function Adapter:write(line)
  if not fileio.append_line(self.paths.actions, line) then
    error("cannot write " .. self.paths.actions, 0)
  end
  if self.options.verbose then log({ kind = "atspi", name = "request", line = line }) end
end

-- Queue an action line; `answer(ok)` replies to the D-Bus call when the window acknowledges it.
function Adapter:request(node, action, value, answer)
  if not self.requests then self.requests = Model.requests(1) end
  for _, line in ipairs(self.requests:submit(node.id, action, value, answer, gio.monotonic())) do self:write(line) end
end

function Adapter:settle()
  if not self.requests then return end
  local finished, lines = self.requests:settle(self.model.ack, gio.monotonic())
  for _, done in ipairs(finished) do
    if not done.ok then log({ kind = "atspi", name = "refused", error = done.error }) end
    if done.token then done.token(done.ok) end
  end
  for _, line in ipairs(lines) do self:write(line) end
end

-- -- D-Bus -----------------------------------------------------------------------------------------

function Adapter:on_get(path, interface, property)
  local node = self.model.by_path[path]
  local V = gio.variant
  if interface == APPLICATION then
    if property == "ToolkitName" then return V("s", "ai-wright") end
    if property == "Version" then return V("s", TOOLKIT_VERSION) end
    if property == "AtspiVersion" then return V("s", "2.1") end
    if property == "Id" then return V("i", self.program_id) end
  elseif interface == ACCESSIBLE then
    local name, parent, count, id
    if path == ROOT then
      name, parent, count, id = self.options.name, self.desktop, 1, ""
    elseif path == FRAME then
      name, parent, count, id = self.options.name, self:ref(ROOT), #self.model.nodes, ""
    elseif node then
      name, parent, count, id = node.name, self:ref(FRAME), 0, Model.id_text(node.id)
    else
      return nil
    end
    if property == "Name" then return V("s", name) end
    if property == "Description" or property == "HelpText" then return V("s", "") end
    if property == "Parent" then return V("(so)", parent) end
    if property == "ChildCount" then return V("i", count) end
    if property == "Locale" then return V("s", self.locale) end
    if property == "AccessibleId" then return V("s", id) end
  elseif node then
    if interface == ACTION and property == "NActions" then return V("i", #node.actions) end
    if interface == VALUE then
      if property == "MinimumValue" then return V("d", node.minimum) end
      if property == "MaximumValue" then return V("d", node.maximum) end
      if property == "MinimumIncrement" then return V("d", node.increment) end
      if property == "CurrentValue" then return V("d", node.value or 0) end
      if property == "Text" then return V("s", node.value and string.format("%g", node.value) or "") end
    elseif interface == TEXT then
      if property == "CharacterCount" then return V("i", Model.length(node.text or "")) end
      if property == "CaretOffset" then return V("i", 0) end
    end
  end
  return nil
end

function Adapter:on_set(path, interface, property, value)
  if interface == APPLICATION and property == "Id" then
    self.program_id = value
    return true
  end
  if not (interface == VALUE and property == "CurrentValue") then return false end
  -- Whatever happens, the set is answered without an error: libatspi 2.56 aborts the client
  -- (dbus_message_unref(NULL)) on an error reply to Properties.Set, and that client is Orca.
  -- Only an element that lists `set_value` takes a value; a slider or a stepper moves by
  -- increment/decrement.
  local node = self.model.by_path[path]
  local finite = value == value and value ~= math.huge and value ~= -math.huge
  if not (node and node.settable and finite) then
    log({ kind = "atspi", name = "refused", error = finite and "element takes no value" or "not a finite number",
      id = node and node.id })
    return true
  end
  local ok, why = pcall(self.request, self, node, "set_value", value)
  if not ok then log({ kind = "atspi", name = "refused", error = tostring(why), id = node.id }) end
  return true
end

function Adapter:on_call(call)
  local ok, result = pcall(self.dispatch, self, call)
  if ok then return result end
  -- a bad call must not end the adapter
  log({ kind = "atspi", name = "call_failed", method = call.method, error = tostring(result) })
  call.fail("org.a11y.atspi.Error.Failed", tostring(result))
  return nil
end

-- Queue `action` for the call: the reply, a boolean, waits for the window's acknowledgement.
local function deferred(self, call, node, action)
  self:request(node, action, nil, function(ok) call.answer(gio.variant("(b)", { ok })) end)
  call.defer()
end

function Adapter:dispatch(call)
  local path, interface, method, args = call.path, call.interface, call.method, call.args
  local node = self.model.by_path[path]
  local V = gio.variant
  if interface == CACHE then return V("(a((so)(so)(so)iiassusau))", { {} }) end
  if interface == ACCESSIBLE then return self:accessible(path, node, method, args) end
  if interface == APPLICATION then
    if method == "GetLocale" then return V("(s)", { self.locale }) end
    return nil
  end
  local rect, layer
  if path == FRAME then
    rect, layer = self.model.extents, 0
  elseif node then
    rect, layer = node.rect, node.layer
  else
    error("no element at " .. path, 0)
  end
  local origin = self.options.origin
  if interface == COMPONENT then
    if method == "Contains" then
      local x, y = Model.to_window(args[1], args[2], args[3], origin)
      return V("(b)", { Model.contains(rect, x, y) })
    elseif method == "GetAccessibleAtPoint" then
      local x, y = Model.to_window(args[1], args[2], args[3], origin)
      local hit = path == FRAME and Model.node_at(self.model, x, y) or nil
      return V("((so))", { self:ref(hit and hit.path or NULL) })
    elseif method == "GetExtents" then
      return V("((iiii))", { Model.extents(rect, args[1], origin) })
    elseif method == "GetPosition" then
      local e = Model.extents(rect, args[1], origin)
      return V("(ii)", { e[1], e[2] })
    elseif method == "GetSize" then
      return V("(ii)", { rect[3], rect[4] })
    elseif method == "GetLayer" then
      return V("(u)", { path == FRAME and 7 or 3 })      -- ATSPI_LAYER_WINDOW / WIDGET
    elseif method == "GetMDIZOrder" then
      return V("(n)", { layer })
    elseif method == "GetAlpha" then
      return V("(d)", { 1 })
    elseif method == "GrabFocus" then
      local can = false
      for _, name in ipairs(node and node.actions or {}) do
        if name == "focus" then can = true end
      end
      if not can then return V("(b)", { false }) end
      deferred(self, call, node, "focus")
      return nil
    end
  elseif interface == ACTION and node then
    if method == "GetActions" then
      local out = {}
      for index, name in ipairs(node.actions) do out[index] = { name, Model.ACTION_DESCRIPTIONS[name], "" } end
      return V("(a(sss))", { out })
    end
    local name = args[1] >= 0 and node.actions[args[1] + 1] or nil
    if not name then
      if method == "DoAction" then return V("(b)", { false }) end
      return V("(s)", { "" })
    end
    if method == "GetName" or method == "GetLocalizedName" then return V("(s)", { name }) end
    if method == "GetDescription" then return V("(s)", { Model.ACTION_DESCRIPTIONS[name] }) end
    if method == "GetKeyBinding" then return V("(s)", { "" }) end
    if method == "DoAction" then
      deferred(self, call, node, name)
      return nil
    end
  elseif interface == TEXT and node then
    local text = node.text or ""
    if method == "GetText" then
      return V("(s)", { Model.substring(text, args[1], args[2]) })
    elseif method == "GetStringAtOffset" or method == "GetTextAtOffset" then
      return V("(sii)", { Model.text_at(text, args[1], args[2]) })
    elseif method == "GetCharacterAtOffset" then
      return V("(i)", { Model.character_at(text, args[1]) })
    elseif method == "GetNSelections" then
      return V("(i)", { 0 })
    elseif method == "GetSelection" then
      return V("(ii)", { 0, 0 })
    elseif method == "GetAttributes" or method == "GetAttributeRun" then
      return V("(a{ss}ii)", { {}, 0, Model.length(text) })
    elseif method == "GetDefaultAttributes" or method == "GetDefaultAttributeSet" then
      return V("(a{ss})", { {} })
    end
  end
  error("not implemented: " .. interface .. "." .. method, 0)
end

function Adapter:accessible(path, node, method, args)
  local V = gio.variant
  local role, states, children, index, attributes, interfaces
  if path == ROOT then
    role, states, children, index = Model.ROLE.APPLICATION, {}, { FRAME }, -1
    attributes, interfaces = { toolkit = "ai-wright" }, { ACCESSIBLE, APPLICATION }
  elseif path == FRAME then
    role, states, index = Model.ROLE.FRAME, Model.frame_states(), 0
    children = {}
    for i, child in ipairs(self.model.nodes) do children[i] = child.path end
    attributes, interfaces = {}, { ACCESSIBLE, COMPONENT }
  elseif node then
    role, states, children, index = node.role, node.states, {}, node.index
    attributes = { ["toolkit-role"] = node.toolkit_role, id = Model.id_text(node.id) }
    interfaces = node.interfaces
  else
    error("no element at " .. path, 0)
  end
  if method == "GetChildAtIndex" then
    local child = args[1] >= 0 and children[args[1] + 1] or NULL
    return V("((so))", { self:ref(child) })
  elseif method == "GetChildren" then
    local out = {}
    for i, child in ipairs(children) do out[i] = self:ref(child) end
    return V("(a(so))", { out })
  elseif method == "GetIndexInParent" then
    return V("(i)", { index })
  elseif method == "GetRelationSet" then
    return V("(a(ua(so)))", { {} })
  elseif method == "GetRole" then
    return V("(u)", { role })
  elseif method == "GetRoleName" or method == "GetLocalizedRoleName" then
    return V("(s)", { Model.ROLE_NAMES[role] or "unknown" })
  elseif method == "GetState" then
    return V("(au)", { Model.state_words(states) })
  elseif method == "GetAttributes" then
    return V("(a{ss})", { attributes })
  elseif method == "GetApplication" then
    return V("((so))", { self:ref(ROOT) })
  elseif method == "GetInterfaces" then
    return V("(as)", { interfaces })
  end
  error("not implemented: " .. ACCESSIBLE .. "." .. method, 0)
end

--- Run the adapter until the window exits or the process is told to stop. Returns the exit code.
function Server.main(argv)
  local options, why = Server.parse(argv)
  if not options then
    io.stderr:write(why, "\n", Server.USAGE, "\n")
    return 2
  end
  if options.help then
    print(Server.USAGE)
    return 0
  end
  local loaded
  loaded, why = gio.load()
  local adapter
  if loaded then
    gio.on_error = function(where, message)
      log({ kind = "atspi", name = "error", where = where, error = tostring(message) })
    end
    loaded, why = pcall(function()
      adapter = new_adapter(options)
      adapter:start()
    end)
  end
  if not loaded then
    log({ kind = "atspi", name = "no_bus", error = tostring(why) })
    return 2
  end
  local function stop() adapter.running = false return false end
  gio.on_signal(SIGINT, stop)
  gio.on_signal(SIGTERM, stop)
  local ok, problem = pcall(adapter.poll, adapter)
  if not ok then log({ kind = "atspi", name = "poll_failed", error = tostring(problem) }) end
  gio.every(options.poll, function()
    adapter:poll()
    return true
  end)
  while adapter.running do gio.iterate(true) end
  gio.flush(adapter.bus)
  log({ kind = "atspi", name = "exit" })
  return 0
end

return Server
