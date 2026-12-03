#!/usr/bin/env python3
"""ai_love tray helper for Linux: one tray icon with a menu, driven over stdin/stdout.

The program (modules/tray) starts this script and talks to it in JSON lines; the protocol is
in docs/TRAY.md. Commands arrive on stdin, events leave on stdout, one JSON object a line.
The helper exits on {"cmd":"quit"} and when stdin closes (the program quit or died).

Backends, in order:
  sni         a StatusNotifierItem with a com.canonical.dbusmenu menu, over D-Bus with Gio.
              What libappindicator does underneath; KDE Plasma, GNOME with the AppIndicator
              extension, XFCE, Cinnamon, MATE, waybar and most panels host it. Needs only
              python3-gi and a StatusNotifierWatcher on the session bus.
  statusicon  Gtk.StatusIcon (XEmbed, X11 only), when no watcher is on the bus.

  linux.py [--id PROGRAM_ID]   run
  linux.py --probe         print {"event":"probe","ok":...,"backend"|"reason"} and exit 0 or 1

Exit codes: 0 quit or stdin closed; 2 bad arguments; 3 no tray could be shown.
Only the standard library and gi (PyGObject).
"""
import json
import os
import sys
import warnings

warnings.filterwarnings("ignore", category=DeprecationWarning)   # Gtk.StatusIcon is deprecated, and works

PROTOCOL = 1
WATCHER = "org.kde.StatusNotifierWatcher"
WATCHER_PATH = "/StatusNotifierWatcher"
ITEM_PATH = "/StatusNotifierItem"
MENU_PATH = "/MenuBar"
EMBED_TIMEOUT_MS = 5000


def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":"), ensure_ascii=False) + "\n")
    sys.stdout.flush()


def fail(message, code=3):
    emit({"event": "error", "message": message, "fatal": True})
    sys.exit(code)


# ---------------------------------------------------------------- what this machine has

def load_gio():
    try:
        import gi
        gi.require_version("Gio", "2.0")
        from gi.repository import Gio, GLib
        return Gio, GLib
    except Exception as err:  # no PyGObject
        return None, err


def session_bus(Gio):
    try:
        return Gio.bus_get_sync(Gio.BusType.SESSION, None)
    except Exception:
        return None


def watcher_present(Gio, GLib, bus):
    try:
        reply = bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                              "NameHasOwner", GLib.Variant("(s)", (WATCHER,)), GLib.VariantType("(b)"),
                              Gio.DBusCallFlags.NONE, 2000, None)
        return reply.unpack()[0]
    except Exception:
        return False


def load_gtk():
    # XEmbed tray icons exist only on X11; under Wayland, XWayland and a proxy carry them.
    os.environ.setdefault("GDK_BACKEND", "x11")
    try:
        import gi
        gi.require_version("Gtk", "3.0")
        from gi.repository import Gtk
        ok = Gtk.init_check(sys.argv)
        ok = ok[0] if isinstance(ok, tuple) else ok
        return Gtk if ok and hasattr(Gtk, "StatusIcon") else None
    except Exception:
        return None


def choose_backend():
    """('sni' | 'statusicon', modules) or (None, reason)."""
    Gio, GLib = load_gio()
    if Gio is None:
        return None, "python3-gi (PyGObject) is not installed"
    bus = session_bus(Gio)
    if bus is not None and watcher_present(Gio, GLib, bus):
        return "sni", (Gio, GLib, bus)
    Gtk = load_gtk()
    if Gtk is not None:
        return "statusicon", (Gtk, GLib)
    if bus is None:
        return None, "no D-Bus session bus and no X11 display"
    return None, "no StatusNotifierWatcher on the session bus and no X11 display for a status icon"


# ---------------------------------------------------------------- the model both backends show

class Model:
    def __init__(self, program_id):
        self.program_id = program_id
        self.title = program_id
        self.tooltip = ""
        self.icon = "application-x-executable"
        self.items = []          # [{id, label, enabled, checked, separator}]
        self.visible = True


def clean_items(raw):
    items = []
    if not isinstance(raw, list):
        raise ValueError("menu items must be a list")
    for entry in raw:
        if not isinstance(entry, dict):
            raise ValueError("a menu item must be an object")
        if entry.get("separator"):
            items.append({"separator": True})
            continue
        item_id = entry.get("id")
        if not isinstance(item_id, str) or item_id == "":
            raise ValueError("a menu item needs an id")
        checked = entry.get("checked")
        items.append({
            "id": item_id,
            "label": str(entry.get("label", item_id)),
            "enabled": entry.get("enabled", True) is not False,
            "checked": checked if isinstance(checked, bool) else None,
        })
    return items


# ---------------------------------------------------------------- StatusNotifierItem + dbusmenu

ITEM_XML = """<node><interface name="org.kde.StatusNotifierItem">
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
</interface></node>"""

MENU_XML = """<node><interface name="com.canonical.dbusmenu">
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
</interface></node>"""


class SniTray:
    def __init__(self, model, Gio, GLib, bus):
        self.model, self.Gio, self.GLib, self.bus = model, Gio, GLib, bus
        self.revision = 1
        self.name = "org.kde.StatusNotifierItem-%d-1" % os.getpid()
        self.owner_id = None
        self.ready_sent = False
        item_info = Gio.DBusNodeInfo.new_for_xml(ITEM_XML).interfaces[0]
        menu_info = Gio.DBusNodeInfo.new_for_xml(MENU_XML).interfaces[0]
        self.item_iface, self.menu_iface = item_info.name, menu_info.name
        bus.register_object(ITEM_PATH, item_info, self.on_item_call, self.on_item_property, None)
        bus.register_object(MENU_PATH, menu_info, self.on_menu_call, self.on_menu_property, None)
        Gio.bus_watch_name_on_connection(bus, WATCHER, Gio.BusNameWatcherFlags.NONE,
                                         self.on_watcher_appeared, self.on_watcher_vanished)

    # -- names and registration
    def own(self):
        if self.owner_id is None:
            self.owner_id = self.Gio.bus_own_name_on_connection(
                self.bus, self.name, self.Gio.BusNameOwnerFlags.NONE, self.on_name_acquired, None)

    def disown(self):
        if self.owner_id is not None:
            self.Gio.bus_unown_name(self.owner_id)
            self.owner_id = None

    def on_name_acquired(self, _bus, _name):
        self.register()

    def register(self):
        if not self.model.visible or self.owner_id is None:
            return
        self.bus.call(WATCHER, WATCHER_PATH, WATCHER, "RegisterStatusNotifierItem",
                      self.GLib.Variant("(s)", (self.name,)), None, self.Gio.DBusCallFlags.NONE, 5000, None,
                      self.on_registered)

    def on_registered(self, bus, result):
        try:
            bus.call_finish(result)
        except Exception as err:
            emit({"event": "error", "message": "the tray host refused the icon: %s" % err})
            return
        if not self.ready_sent:
            self.ready_sent = True
            emit({"event": "ready", "backend": "sni", "pid": os.getpid(), "protocol": PROTOCOL,
                  "name": self.name})

    def on_watcher_appeared(self, _bus, _name, _owner):
        if self.model.visible:
            if self.owner_id is None:
                self.own()
            else:
                self.register()

    def on_watcher_vanished(self, _bus, _name):
        if self.ready_sent:
            emit({"event": "error", "message": "the tray host went away; the icon returns when it does"})

    # -- signals
    def signal(self, path, iface, name, params=None):
        try:
            self.bus.emit_signal(None, path, iface, name, params)
        except Exception:
            pass

    # -- the item
    def icon_props(self):
        icon = self.model.icon
        if icon.startswith("/"):
            directory, base = os.path.split(icon)
            return os.path.splitext(base)[0], directory, self.pixmap(icon)
        return icon, "", []

    def pixmap(self, path):
        try:
            import gi
            gi.require_version("GdkPixbuf", "2.0")
            from gi.repository import GdkPixbuf
            pix = GdkPixbuf.Pixbuf.new_from_file_at_size(path, 64, 64)
            if not pix.get_has_alpha():
                pix = pix.add_alpha(False, 0, 0, 0)
            w, h, stride = pix.get_width(), pix.get_height(), pix.get_rowstride()
            data = pix.get_pixels()
            out = bytearray()
            for y in range(h):
                row = data[y * stride:y * stride + w * 4]
                for x in range(0, w * 4, 4):
                    r, g, b, a = row[x], row[x + 1], row[x + 2], row[x + 3]
                    out += bytes((a, r, g, b))      # ARGB32, network byte order
            return [(w, h, bytes(out))]
        except Exception:
            return []

    def on_item_property(self, _conn, _sender, _path, _iface, prop):
        V, m = self.GLib.Variant, self.model
        name, theme_path, pixmap = self.icon_props()
        values = {
            "Category": V("s", "ApplicationStatus"), "Id": V("s", m.program_id), "Title": V("s", m.title),
            "Status": V("s", "Active"), "WindowId": V("i", 0), "IconName": V("s", name),
            "IconThemePath": V("s", theme_path), "IconPixmap": V("a(iiay)", pixmap),
            "OverlayIconName": V("s", ""), "AttentionIconName": V("s", ""),
            "ToolTip": V("(sa(iiay)ss)", (name, [], m.title, m.tooltip)), "ItemIsMenu": V("b", False),
            "Menu": V("o", MENU_PATH),
        }
        return values.get(prop)

    def on_item_call(self, _conn, _sender, _path, _iface, method, _params, invocation):
        if method == "Activate":
            emit({"event": "activated"})
        invocation.return_value(None)

    # -- the menu
    def item_props(self, index):
        V = self.GLib.Variant
        if index == 0:
            return {"children-display": V("s", "submenu")}
        item = self.model.items[index - 1]
        if item.get("separator"):
            return {"type": V("s", "separator")}
        props = {"label": V("s", item["label"]), "enabled": V("b", item["enabled"]), "visible": V("b", True)}
        if item["checked"] is not None:
            props["toggle-type"] = V("s", "checkmark")
            props["toggle-state"] = V("i", 1 if item["checked"] else 0)
        return props

    def layout(self):
        V = self.GLib.Variant
        children = [V("(ia{sv}av)", (i, self.item_props(i), [])) for i in range(1, len(self.model.items) + 1)]
        return (0, self.item_props(0), children)

    def on_menu_property(self, _conn, _sender, _path, _iface, prop):
        V = self.GLib.Variant
        return {"Version": V("u", 3), "TextDirection": V("s", "ltr"), "Status": V("s", "normal"),
                "IconThemePath": V("as", [])}.get(prop)

    def on_menu_call(self, _conn, _sender, _path, _iface, method, params, invocation):
        V = self.GLib.Variant
        count = len(self.model.items)
        if method == "GetLayout":
            invocation.return_value(V("(u(ia{sv}av))", (self.revision, self.layout())))
        elif method == "GetGroupProperties":
            ids = params.unpack()[0]
            out = [(i, self.item_props(i)) for i in ids if 0 <= i <= count]
            invocation.return_value(V("(a(ia{sv}))", (out,)))
        elif method == "GetProperty":
            index, name = params.unpack()
            value = self.item_props(index).get(name) if 0 <= index <= count else None
            invocation.return_value(V("(v)", (value if value is not None else V("s", ""),)))
        elif method == "Event":
            index, event_id = params.unpack()[0], params.unpack()[1]
            self.menu_event(index, event_id)
            invocation.return_value(None)
        elif method == "EventGroup":
            errors = []
            for index, event_id, _data, _ts in params.unpack()[0]:
                if not self.menu_event(index, event_id):
                    errors.append(index)
            invocation.return_value(V("(ai)", (errors,)))
        elif method == "AboutToShow":
            invocation.return_value(V("(b)", (False,)))
        elif method == "AboutToShowGroup":
            invocation.return_value(V("(aiai)", ([], [])))
        else:
            invocation.return_value(None)

    def menu_event(self, index, event_id):
        if not (1 <= index <= len(self.model.items)):
            return False
        item = self.model.items[index - 1]
        if event_id == "clicked" and not item.get("separator") and item["enabled"]:
            emit({"event": "chosen", "id": item["id"]})
        return True

    # -- what the model changed
    def changed(self, what):
        if what == "set":
            for name in ("NewTitle", "NewIcon", "NewToolTip"):
                self.signal(ITEM_PATH, self.item_iface, name)
        elif what == "menu":
            self.revision += 1
            self.signal(MENU_PATH, self.menu_iface, "LayoutUpdated", self.GLib.Variant("(ui)", (self.revision, 0)))
        elif what == "visible":
            if self.model.visible:
                self.own()
            else:
                self.disown()

    def start(self):
        if self.model.visible:
            self.own()


# ---------------------------------------------------------------- Gtk.StatusIcon (X11)

class StatusIconTray:
    def __init__(self, model, Gtk, GLib):
        self.model, self.Gtk, self.GLib = model, Gtk, GLib
        self.icon = Gtk.StatusIcon()
        self.ready_sent = False
        self.icon.connect("activate", lambda *_: emit({"event": "activated"}))
        self.icon.connect("popup-menu", self.on_popup)
        self.icon.connect("notify::embedded", self.on_embedded)
        self.menu = None

    def on_embedded(self, *_):
        if self.icon.is_embedded() and not self.ready_sent:
            self.ready_sent = True
            emit({"event": "ready", "backend": "statusicon", "pid": os.getpid(), "protocol": PROTOCOL})

    def on_timeout(self):
        if not self.ready_sent:
            fail("no system tray accepted the status icon in %d s" % (EMBED_TIMEOUT_MS // 1000))
        return False

    def on_popup(self, icon, button, time):
        Gtk = self.Gtk
        self.menu = Gtk.Menu()
        for item in self.model.items:
            if item.get("separator"):
                self.menu.append(Gtk.SeparatorMenuItem())
                continue
            if item["checked"] is not None:
                widget = Gtk.CheckMenuItem(label=item["label"])
                widget.set_active(item["checked"])
            else:
                widget = Gtk.MenuItem(label=item["label"])
            widget.set_sensitive(item["enabled"])
            widget.connect("activate", lambda _w, i=item["id"]: emit({"event": "chosen", "id": i}))
            self.menu.append(widget)
        self.menu.show_all()
        self.menu.popup(None, None, Gtk.StatusIcon.position_menu, icon, button, time)

    def changed(self, what):
        m = self.model
        if what == "set":
            if m.icon.startswith("/"):
                self.icon.set_from_file(m.icon)
            else:
                self.icon.set_from_icon_name(m.icon)
            self.icon.set_title(m.title)
            self.icon.set_tooltip_text(m.tooltip or m.title)
        elif what == "visible":
            self.icon.set_visible(m.visible)

    def start(self):
        self.changed("set")
        self.icon.set_visible(self.model.visible)
        self.GLib.timeout_add(EMBED_TIMEOUT_MS, self.on_timeout)


# ---------------------------------------------------------------- stdin commands

class Commands:
    def __init__(self, model, tray, loop_quit):
        self.model, self.tray, self.loop_quit = model, tray, loop_quit
        self.pending = b""

    def on_input(self, *_):
        try:
            chunk = os.read(0, 65536)
        except OSError:
            chunk = b""
        if not chunk:
            self.loop_quit()                 # stdin closed: the program is gone
            return False
        self.pending += chunk
        while b"\n" in self.pending:
            line, self.pending = self.pending.split(b"\n", 1)
            if line.strip():
                self.handle(line)
        return True

    def handle(self, line):
        try:
            cmd = json.loads(line.decode("utf-8"))
            if not isinstance(cmd, dict) or not isinstance(cmd.get("cmd"), str):
                raise ValueError("not a command object")
        except Exception as err:
            emit({"event": "error", "message": "bad command line: %s" % err})
            return
        name, m = cmd["cmd"], self.model
        try:
            if name == "set":
                for key in ("icon", "tooltip", "title"):
                    if isinstance(cmd.get(key), str):
                        setattr(m, key, cmd[key])
                self.tray.changed("set")
                emit({"event": "applied", "cmd": "set"})
            elif name == "menu":
                m.items = clean_items(cmd.get("items"))
                self.tray.changed("menu")
                emit({"event": "applied", "cmd": "menu", "items": len(m.items)})
            elif name in ("show", "hide"):
                m.visible = name == "show"
                self.tray.changed("visible")
                emit({"event": "applied", "cmd": name})
            elif name == "quit":
                self.loop_quit()
            else:
                emit({"event": "error", "message": "unknown command: %s" % name})
        except Exception as err:
            emit({"event": "error", "message": "%s failed: %s" % (name, err)})


def main(argv):
    program_id = "ai_love"
    probe = False
    i = 0
    while i < len(argv):
        if argv[i] == "--probe":
            probe = True
        elif argv[i] == "--id" and i + 1 < len(argv):
            i += 1
            program_id = argv[i]
        else:
            sys.stderr.write("usage: linux.py [--probe] [--id PROGRAM_ID]\n")
            return 2
        i += 1

    backend, extra = choose_backend()
    if probe:
        if backend:
            emit({"event": "probe", "ok": True, "backend": backend, "protocol": PROTOCOL})
            return 0
        emit({"event": "probe", "ok": False, "reason": extra})
        return 1
    if not backend:
        fail(extra)

    model = Model(program_id)
    if backend == "sni":
        Gio, GLib, bus = extra
        tray = SniTray(model, Gio, GLib, bus)
        loop = GLib.MainLoop()
        quit_loop = loop.quit
        run = loop.run
    else:
        Gtk, GLib = extra
        tray = StatusIconTray(model, Gtk, GLib)
        quit_loop = Gtk.main_quit
        run = Gtk.main
    commands = Commands(model, tray, quit_loop)
    GLib.io_add_watch(GLib.IOChannel.unix_new(0), GLib.PRIORITY_DEFAULT,
                      GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR, commands.on_input)
    tray.start()
    run()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
