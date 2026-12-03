-- tray.helpers.sni: the tray icon on D-Bus: a StatusNotifierItem with a com.canonical.dbusmenu menu,
-- which is what libappindicator does underneath. KDE Plasma, GNOME with the AppIndicator extension,
-- XFCE, Cinnamon, MATE, LXQt, waybar and most panels host it.
--
--   local Sni = require("modules.tray.helpers.sni")
--   local bus, why = Sni.available()               -- the session bus with a watcher on it, or nil, why
--   local tray = Sni.new(model, bus, emit)         -- model: tray.helpers.menu; emit(event table)
--   tray:start()
--   tray:changed("set" | "menu" | "visible")       -- after a command changed the model
--
-- Everything happens inside `gio.iterate`, on the helper's one thread.
--
-- Boundaries: an adapter in the helper process only (modules/core/gio.lua turns the JIT off).
local ffi = require("ffi")
local gio = require("modules.core.gio")
local Menu = require("modules.tray.helpers.menu")

local Sni = {}
Sni.__index = Sni

Sni.WATCHER = "org.kde.StatusNotifierWatcher"
Sni.WATCHER_PATH = "/StatusNotifierWatcher"
Sni.ITEM_PATH = "/StatusNotifierItem"
Sni.MENU_PATH = "/MenuBar"
Sni.ITEM = "org.kde.StatusNotifierItem"
Sni.MENU = "com.canonical.dbusmenu"

local ITEM_XML = [[<node><interface name="org.kde.StatusNotifierItem">
<property name="Category" type="s" access="read"/><property name="Id" type="s" access="read"/>
<property name="Title" type="s" access="read"/><property name="Status" type="s" access="read"/>
<property name="WindowId" type="i" access="read"/><property name="IconName" type="s" access="read"/>
<property name="IconThemePath" type="s" access="read"/><property name="IconPixmap" type="a(iiay)" access="read"/>
<property name="OverlayIconName" type="s" access="read"/><property name="AttentionIconName" type="s" access="read"/>
<property name="ToolTip" type="(sa(iiay)ss)" access="read"/><property name="ItemIsMenu" type="b" access="read"/>
<property name="Menu" type="o" access="read"/>
<method name="ContextMenu"><arg name="x" type="i" direction="in"/><arg name="y" type="i" direction="in"/></method>
<method name="Activate"><arg name="x" type="i" direction="in"/><arg name="y" type="i" direction="in"/></method>
<method name="SecondaryActivate"><arg name="x" type="i" direction="in"/><arg name="y" type="i" direction="in"/></method>
<method name="Scroll"><arg name="delta" type="i" direction="in"/><arg name="orientation" type="s" direction="in"/></method>
<signal name="NewTitle"/><signal name="NewIcon"/><signal name="NewAttentionIcon"/><signal name="NewOverlayIcon"/>
<signal name="NewToolTip"/><signal name="NewStatus"><arg name="status" type="s"/></signal>
</interface></node>]]

local MENU_XML = [[<node><interface name="com.canonical.dbusmenu">
<property name="Version" type="u" access="read"/><property name="TextDirection" type="s" access="read"/>
<property name="Status" type="s" access="read"/><property name="IconThemePath" type="as" access="read"/>
<method name="GetLayout"><arg type="i" name="parentId" direction="in"/><arg type="i" name="recursionDepth" direction="in"/>
<arg type="as" name="propertyNames" direction="in"/><arg type="u" name="revision" direction="out"/>
<arg type="(ia{sv}av)" name="layout" direction="out"/></method>
<method name="GetGroupProperties"><arg type="ai" name="ids" direction="in"/><arg type="as" name="propertyNames" direction="in"/>
<arg type="a(ia{sv})" name="properties" direction="out"/></method>
<method name="GetProperty"><arg type="i" name="id" direction="in"/><arg type="s" name="name" direction="in"/>
<arg type="v" name="value" direction="out"/></method>
<method name="Event"><arg type="i" name="id" direction="in"/><arg type="s" name="eventId" direction="in"/>
<arg type="v" name="data" direction="in"/><arg type="u" name="timestamp" direction="in"/></method>
<method name="EventGroup"><arg type="a(isvu)" name="events" direction="in"/><arg type="ai" name="idErrors" direction="out"/></method>
<method name="AboutToShow"><arg type="i" name="id" direction="in"/><arg type="b" name="needUpdate" direction="out"/></method>
<method name="AboutToShowGroup"><arg type="ai" name="ids" direction="in"/><arg type="ai" name="updatesNeeded" direction="out"/>
<arg type="ai" name="idErrors" direction="out"/></method>
<signal name="ItemsPropertiesUpdated"><arg type="a(ia{sv})" name="updatedProps"/><arg type="a(ias)" name="removedProps"/></signal>
<signal name="LayoutUpdated"><arg type="u" name="revision"/><arg type="i" name="parent"/></signal>
<signal name="ItemActivationRequested"><arg type="i" name="id"/><arg type="u" name="timestamp"/></signal>
</interface></node>]]

--- The session bus with a StatusNotifierWatcher on it, or nil and why no icon can be shown.
function Sni.available()
  local ok, why = gio.load()
  if not ok then return nil, why end
  local bus
  bus, why = gio.session_bus()
  if not bus then return nil, "no D-Bus session bus: " .. tostring(why) end
  local reply = gio.call_sync(bus, { name = "org.freedesktop.DBus", path = "/org/freedesktop/DBus",
    interface = "org.freedesktop.DBus", method = "NameHasOwner", args = gio.variant("(s)", { Sni.WATCHER }),
    reply = "(b)", timeout = 2000 })
  if not (reply and reply[1]) then return nil, "no StatusNotifierWatcher on the session bus" end
  return bus
end

-- -- the icon file ----------------------------------------------------------------------------------

local pixbuf = nil        -- the gdk-pixbuf library, false when this machine has none

local function load_pixbuf()
  if pixbuf == nil then
    local ok, library = pcall(ffi.load, "libgdk_pixbuf-2.0.so.0")
    if ok then
      pcall(ffi.cdef, [[
        typedef struct _GdkPixbuf GdkPixbuf;
        GdkPixbuf *gdk_pixbuf_new_from_file_at_size(const char *, int, int, GError **);
        int gdk_pixbuf_get_has_alpha(const GdkPixbuf *);
        GdkPixbuf *gdk_pixbuf_add_alpha(const GdkPixbuf *, int, unsigned char, unsigned char, unsigned char);
        int gdk_pixbuf_get_width(const GdkPixbuf *);
        int gdk_pixbuf_get_height(const GdkPixbuf *);
        int gdk_pixbuf_get_rowstride(const GdkPixbuf *);
        int gdk_pixbuf_get_n_channels(const GdkPixbuf *);
        unsigned char *gdk_pixbuf_get_pixels(const GdkPixbuf *);
      ]])
    end
    pixbuf = ok and library or false
  end
  return pixbuf or nil
end

--- The image at `path`, at most 64x64, as { width, height, ARGB32 bytes in network order }, or nil.
function Sni.pixmap(path)
  local library = load_pixbuf()
  if not library then return nil end
  local glib = ffi.load("libgobject-2.0.so.0")
  local err = ffi.new("GError *[1]")
  local image = library.gdk_pixbuf_new_from_file_at_size(path, 64, 64, err)
  if image == nil then
    if err[0] ~= nil then ffi.load("libglib-2.0.so.0").g_error_free(err[0]) end
    return nil
  end
  if library.gdk_pixbuf_get_has_alpha(image) == 0 then
    local with_alpha = library.gdk_pixbuf_add_alpha(image, 0, 0, 0, 0)
    glib.g_object_unref(image)
    if with_alpha == nil then return nil end
    image = with_alpha
  end
  local result = nil
  if library.gdk_pixbuf_get_n_channels(image) == 4 then
    local width, height = library.gdk_pixbuf_get_width(image), library.gdk_pixbuf_get_height(image)
    local stride = library.gdk_pixbuf_get_rowstride(image)
    local pixels = library.gdk_pixbuf_get_pixels(image)
    local size = width * height * 4
    local out = ffi.new("uint8_t[?]", size)
    local at = 0
    for y = 0, height - 1 do
      local row = pixels + y * stride
      for x = 0, width * 4 - 4, 4 do
        out[at], out[at + 1], out[at + 2], out[at + 3] = row[x + 3], row[x], row[x + 1], row[x + 2]
        at = at + 4
      end
    end
    result = { width, height, ffi.string(out, size) }
  end
  glib.g_object_unref(image)
  return result
end

-- -- the item and the menu ---------------------------------------------------------------------------

--- A tray for `model` on `bus`; `emit(event)` sends the program an event. Registers both objects
--- and watches for the tray host. Raises when the bus refuses the objects.
function Sni.new(model, bus, emit)
  local self = setmetatable({
    model = model, bus = bus, emit = emit, revision = 1,
    name = "org.kde.StatusNotifierItem-" .. gio.getpid() .. "-1",
    owner = nil, ready_sent = false, pixmaps = {},
  }, Sni)
  local item = gio.interfaces(ITEM_XML)[Sni.ITEM]
  local menu = gio.interfaces(MENU_XML)[Sni.MENU]
  assert(gio.register(bus, Sni.ITEM_PATH, item, {
    call = function(call) return self:item_call(call) end,
    get = function(_, _, property) return self:item_property(property) end,
  }))
  assert(gio.register(bus, Sni.MENU_PATH, menu, {
    call = function(call) return self:menu_call(call) end,
    get = function(_, _, property) return self:menu_property(property) end,
  }))
  gio.watch_name(bus, Sni.WATCHER, function() self:watcher_appeared() end, function() self:watcher_vanished() end)
  return self
end

--- Take the item's bus name, which then registers it with the watcher.
function Sni:own()
  if not self.owner then
    self.owner = gio.own_name(self.bus, self.name, function() self:register() end)
  end
end

--- Release the name: the tray host removes the icon.
function Sni:disown()
  if self.owner then
    gio.unown_name(self.owner)
    self.owner = nil
  end
end

--- Ask the watcher to show the item. The first success is the `ready` event.
function Sni:register()
  if not self.model.visible or not self.owner then return end
  gio.call(self.bus, { name = Sni.WATCHER, path = Sni.WATCHER_PATH, interface = Sni.WATCHER,
    method = "RegisterStatusNotifierItem", args = gio.variant("(s)", { self.name }), timeout = 5000 },
    function(reply, why)
      if not reply then
        self.emit({ event = "error", message = "the tray host refused the icon: " .. tostring(why) })
        return
      end
      if not self.ready_sent then
        self.ready_sent = true
        self.emit({ event = "ready", backend = "sni", pid = gio.getpid(), protocol = Menu.PROTOCOL, name = self.name })
      end
    end)
end

--- A tray host is (again) on the bus.
function Sni:watcher_appeared()
  if not self.model.visible then return end
  if not self.owner then self:own() else self:register() end
end

--- The tray host left the bus.
function Sni:watcher_vanished()
  if self.ready_sent then
    self.emit({ event = "error", message = "the tray host went away; the icon returns when it does" })
  end
end

local function signal(self, path, interface, member, args)
  gio.emit(self.bus, path, interface, member, args)
end

-- The icon's name, theme path and pixels. The file is read once per `set`, not once per property.
local function icon_of(self)
  local name, directory, path = Menu.icon(self.model.icon)
  local pixels = {}
  if path then
    local known = self.pixmaps[path]
    if known == nil then
      known = Sni.pixmap(path) or false
      self.pixmaps[path] = known
    end
    if known then pixels = { known } end
  end
  return name, directory, pixels
end

local ITEM_VALUES = {
  Category = function() return "s", "ApplicationStatus" end,
  Id = function(self) return "s", self.model.program_id end,
  Title = function(self) return "s", self.model.title end,
  Status = function() return "s", "Active" end,
  WindowId = function() return "i", 0 end,
  IconName = function(self) return "s", (Menu.icon(self.model.icon)) end,
  IconThemePath = function(self) local _, directory = Menu.icon(self.model.icon) return "s", directory end,
  IconPixmap = function(self) local _, _, pixels = icon_of(self) return "a(iiay)", pixels end,
  OverlayIconName = function() return "s", "" end,
  AttentionIconName = function() return "s", "" end,
  ToolTip = function(self)
    return "(sa(iiay)ss)", { (Menu.icon(self.model.icon)), {}, self.model.title, self.model.tooltip }
  end,
  ItemIsMenu = function() return "b", false end,
  Menu = function() return "o", Sni.MENU_PATH end,
}

--- One StatusNotifierItem property as a variant.
function Sni:item_property(property)
  local value = ITEM_VALUES[property]
  if value then return gio.variant(value(self)) end
end

--- A method on the item: a click is `activated`; every method answers empty.
function Sni:item_call(call)
  if call.method == "Activate" then self.emit({ event = "activated" }) end
  return nil
end

-- Item `index`'s properties as the `a{sv}` table.
local function properties(self, index)
  local out = {}
  for name, value in pairs(Menu.properties(self.model, index) or {}) do out[name] = gio.variant(value[1], value[2]) end
  return out
end

local MENU_VALUES = {
  Version = { "u", 3 }, TextDirection = { "s", "ltr" }, Status = { "s", "normal" }, IconThemePath = { "as", {} },
}

--- One dbusmenu property as a variant.
function Sni:menu_property(property)
  local value = MENU_VALUES[property]
  if value then return gio.variant(value[1], value[2]) end
end

local function menu_event(self, index, event_id)
  local known, event = Menu.clicked(self.model, index, event_id)
  if event then self.emit(event) end
  return known
end

--- A com.canonical.dbusmenu method.
function Sni:menu_call(call)
  local method, args, count = call.method, call.args, #self.model.items
  if method == "GetLayout" then
    local children = {}
    for index = 1, count do
      children[index] = gio.variant("(ia{sv}av)", { index, properties(self, index), {} })
    end
    return gio.variant("(u(ia{sv}av))", { self.revision, { 0, properties(self, 0), children } })
  elseif method == "GetGroupProperties" then
    local out = {}
    for _, index in ipairs(args[1]) do
      if index >= 0 and index <= count then out[#out + 1] = { index, properties(self, index) } end
    end
    return gio.variant("(a(ia{sv}))", { out })
  elseif method == "GetProperty" then
    local value = (Menu.properties(self.model, args[1]) or {})[args[2]]
    value = value and gio.variant(value[1], value[2]) or gio.variant("s", "")
    return gio.variant("(v)", { value })
  elseif method == "Event" then
    menu_event(self, args[1], args[2])
    return nil
  elseif method == "EventGroup" then
    local errors = {}
    for _, event in ipairs(args[1]) do
      if not menu_event(self, event[1], event[2]) then errors[#errors + 1] = event[1] end
    end
    return gio.variant("(ai)", { errors })
  elseif method == "AboutToShow" then
    return gio.variant("(b)", { false })
  elseif method == "AboutToShowGroup" then
    return gio.variant("(aiai)", { {}, {} })
  end
  return nil
end

--- Tell the host what a command changed.
function Sni:changed(what)
  if what == "set" then
    self.pixmaps = {}
    for _, member in ipairs({ "NewTitle", "NewIcon", "NewToolTip" }) do signal(self, Sni.ITEM_PATH, Sni.ITEM, member) end
  elseif what == "menu" then
    self.revision = self.revision + 1
    signal(self, Sni.MENU_PATH, Sni.MENU, "LayoutUpdated", gio.variant("(ui)", { self.revision, 0 }))
  elseif what == "visible" then
    if self.model.visible then self:own() else self:disown() end
  end
end

--- Show the icon, if the model says so.
function Sni:start()
  if self.model.visible then self:own() end
end

return Sni
