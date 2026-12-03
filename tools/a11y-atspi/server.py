#!/usr/bin/env python3
"""Expose one ai_love window to Linux screen readers (Orca) through AT-SPI2.

    python3 tools/a11y-atspi/server.py --prefix PREFIX [--name NAME] [--pid PID] [--origin X,Y]

The window runs with `--a11y PREFIX` and publishes its semantic tree to `PREFIX.json`; this process
reads it, serves it on the accessibility bus as an AT-SPI application (application -> frame ->
elements), announces what changed, and turns AT-SPI actions into lines in `PREFIX.actions.jsonl`.
The LÖVE process never touches D-Bus. The mapping is `model.py`; this file is only the D-Bus edge.

Options:
  --prefix PREFIX   the window's `--a11y` prefix (required)
  --name NAME       the application's and the frame's name (default: ai_love)
  --pid PID         exit when this process (the window) exits
  --origin X,Y      the window's position on screen, added to SCREEN coordinates (default 0,0)
  --poll MS         how often to look at the snapshot (default 50)
  --verbose         log every event and request on stderr
"""

import argparse
import json
import os
import signal
import sys
import time

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import model  # noqa: E402

INTROSPECTION = """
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
"""

INFO = {iface.name: iface for iface in Gio.DBusNodeInfo.new_for_xml(INTROSPECTION).interfaces}
ACCESSIBLE, APPLICATION, COMPONENT = "org.a11y.atspi.Accessible", "org.a11y.atspi.Application", "org.a11y.atspi.Component"
ACTION, VALUE, TEXT = "org.a11y.atspi.Action", "org.a11y.atspi.Value", "org.a11y.atspi.Text"
CACHE, CACHE_PATH = "org.a11y.atspi.Cache", "/org/a11y/atspi/cache"
REGISTRY = "org.a11y.atspi.Registry"
TOOLKIT_VERSION = "1"


def log(fields):
    sys.stderr.write(json.dumps(fields, ensure_ascii=False) + "\n")
    sys.stderr.flush()


def a11y_bus_address():
    session = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    reply = session.call_sync("org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress", None,
                              GLib.VariantType.new("(s)"), Gio.DBusCallFlags.NONE, 5000, None)
    return reply.unpack()[0]


class Adapter:
    """The window on the accessibility bus. Holds the current Model, the registrations, the requests."""

    def __init__(self, opts):
        self.opts = opts
        self.paths = {"json": opts.prefix + ".json", "actions": opts.prefix + ".actions.jsonl"}
        self.model = model.EMPTY
        self.stamp = None
        self.registered = {}            # path -> {interface: registration id}
        self.program_id = 0
        self.desktop = (REGISTRY, model.ROOT)
        self.requests = None
        flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        self.bus = Gio.DBusConnection.new_for_address_sync(a11y_bus_address(), flags, None, None)
        self.name = self.bus.get_unique_name()
        self.locale = (os.environ.get("LC_ALL") or os.environ.get("LC_MESSAGES") or os.environ.get("LANG")
                       or "C").split(".")[0]

    # -- registration ------------------------------------------------------------------------------

    def ref(self, path):
        return (self.name, path) if path != model.NULL else ("", model.NULL)

    def register(self, path, interfaces):
        have = self.registered.setdefault(path, {})
        for iface in list(have):
            if iface not in interfaces:
                self.bus.unregister_object(have.pop(iface))
        for iface in interfaces:
            if iface not in have:
                have[iface] = self.bus.register_object(path, INFO[iface], self.on_call, self.on_get, self.on_set)

    def unregister(self, path):
        for registration in self.registered.pop(path, {}).values():
            self.bus.unregister_object(registration)

    def start(self):
        self.register(model.ROOT, [ACCESSIBLE, APPLICATION])
        self.register(model.FRAME, [ACCESSIBLE, COMPONENT])
        # libatspi asks every new application for its cache. An empty one means "ask me": every property
        # is then read on demand and kept current by the events, so nothing here can go stale.
        self.register(CACHE_PATH, [CACHE])
        reply = self.bus.call_sync(REGISTRY, model.ROOT, "org.a11y.atspi.Socket", "Embed",
                                   GLib.Variant("((so))", ((self.name, model.ROOT),)),
                                   GLib.VariantType.new("((so))"), Gio.DBusCallFlags.NONE, 5000, None)
        self.desktop = tuple(reply.unpack()[0])
        log({"kind": "atspi", "name": "embedded", "bus_name": self.name, "desktop": list(self.desktop)})
        self.emit(model.event(model.FRAME, "Activate", interface="org.a11y.atspi.Event.Window"))

    # -- the snapshot ------------------------------------------------------------------------------

    def poll(self):
        try:
            st = os.stat(self.paths["json"])
            stamp = (st.st_mtime_ns, st.st_size, st.st_ino)
        except OSError:
            stamp = None
        if stamp is not None and stamp != self.stamp:
            try:
                with open(self.paths["json"], encoding="utf-8") as handle:
                    snapshot = json.load(handle)
            except (OSError, ValueError):
                snapshot = None          # writes are atomic renames; a file that vanished is read next poll
            if snapshot is not None:
                self.stamp = stamp
                self.apply(snapshot)
        self.settle()
        if self.opts.pid and not pid_alive(self.opts.pid):
            log({"kind": "atspi", "name": "window_exited", "pid": self.opts.pid})
            self.loop.quit()
            return False
        return True

    def apply(self, snapshot):
        if self.requests is None:
            self.requests = model.Requests(model.first_seq(snapshot))
        new = model.build(snapshot)
        old = self.model
        for node in old.nodes:
            if node.path not in new.by_path:
                self.unregister(node.path)
        for node in new.nodes:
            self.register(node.path, node.interfaces)
        self.model = new
        for item in model.diff(old, new):
            self.emit(item)

    def emit(self, item):
        kind, data = item["data"]
        if kind == "ref":
            any_data = GLib.Variant("(so)", self.ref(data))
        elif kind == "s":
            any_data = GLib.Variant("s", data)
        elif kind == "d":
            any_data = GLib.Variant("d", data)
        else:
            any_data = GLib.Variant("i", data)
        params = GLib.Variant("(siiva{sv})", (item["detail"], item["detail1"], item["detail2"], any_data, {}))
        self.bus.emit_signal(None, item["path"], item["interface"], item["member"], params)
        if self.opts.verbose:
            log({"kind": "atspi", "name": "event", "member": item["member"], "detail": item["detail"],
                 "detail1": item["detail1"], "path": item["path"]})

    # -- requests ----------------------------------------------------------------------------------

    def request(self, node, action, value=None, invocation=None, reply=None):
        """Queue an action line; `reply(ok)` answers the D-Bus call when the window acknowledges it."""
        if self.requests is None:
            self.requests = model.Requests(1)
        for line in self.requests.submit(node.id, action, value, (invocation, reply), time.monotonic()):
            self.write(line)

    def write(self, line):
        with open(self.paths["actions"], "a", encoding="utf-8") as handle:
            handle.write(line + "\n")
        if self.opts.verbose:
            log({"kind": "atspi", "name": "request", "line": line})

    def settle(self):
        if self.requests is None:
            return
        finished, lines = self.requests.settle(self.model.ack, time.monotonic())
        for (invocation, reply), ok, error in finished:
            if not ok:
                log({"kind": "atspi", "name": "refused", "error": error})
            if invocation is not None and reply is not None:
                reply(invocation, ok)
        for line in lines:
            self.write(line)

    # -- D-Bus ---------------------------------------------------------------------------------------

    def node(self, path):
        return self.model.by_path.get(path)

    def on_get(self, _conn, _sender, path, iface, prop):
        node = self.node(path)
        if iface == APPLICATION:
            return {"ToolkitName": GLib.Variant("s", "ai_love"), "Version": GLib.Variant("s", TOOLKIT_VERSION),
                    "AtspiVersion": GLib.Variant("s", "2.1"), "Id": GLib.Variant("i", self.program_id)}[prop]
        if iface == ACCESSIBLE:
            if path == model.ROOT:
                name, parent, count, ident = self.opts.name, self.desktop, 1, ""
            elif path == model.FRAME:
                name, parent, count, ident = self.opts.name, self.ref(model.ROOT), len(self.model.nodes), ""
            elif node is not None:
                name, parent, count = node.name, self.ref(model.FRAME), 0
                ident = node.id if isinstance(node.id, str) else json.dumps(node.id)
            else:
                return None
            return {"Name": GLib.Variant("s", name), "Description": GLib.Variant("s", ""),
                    "Parent": GLib.Variant("(so)", parent), "ChildCount": GLib.Variant("i", count),
                    "Locale": GLib.Variant("s", self.locale), "AccessibleId": GLib.Variant("s", ident),
                    "HelpText": GLib.Variant("s", "")}[prop]
        if node is None:
            return None
        if iface == ACTION and prop == "NActions":
            return GLib.Variant("i", len(node.actions))
        if iface == VALUE:
            text = "" if node.value is None else ("%g" % node.value)
            return {"MinimumValue": GLib.Variant("d", node.minimum), "MaximumValue": GLib.Variant("d", node.maximum),
                    "MinimumIncrement": GLib.Variant("d", node.increment),
                    "CurrentValue": GLib.Variant("d", node.value or 0.0), "Text": GLib.Variant("s", text)}[prop]
        if iface == TEXT:
            return {"CharacterCount": GLib.Variant("i", len(node.text or "")),
                    "CaretOffset": GLib.Variant("i", 0)}[prop]
        return None

    def on_set(self, _conn, _sender, path, iface, prop, value):
        if iface == APPLICATION and prop == "Id":
            self.program_id = value.unpack()
            return True
        node = self.node(path)
        if iface == VALUE and prop == "CurrentValue" and node is not None:
            if node.settable:
                self.request(node, "set_value", value.unpack())
            else:
                # Only an element that lists `set_value` takes a value; a slider or a stepper moves by
                # increment/decrement. The set is still answered without an error: libatspi 2.56 aborts the
                # client (dbus_message_unref(NULL)) on an error reply to Properties.Set, and that client is Orca.
                log({"kind": "atspi", "name": "refused", "error": "element takes no value", "id": node.id})
            return True
        return False

    def on_call(self, _conn, _sender, path, iface, method, params, invocation):
        try:
            result = self.call(path, iface, method, params.unpack(), invocation)
        except Exception as err:  # a bad call must not end the adapter
            log({"kind": "atspi", "name": "call_failed", "method": method, "error": repr(err)})
            invocation.return_dbus_error("org.a11y.atspi.Error.Failed", str(err))
            return
        if result is not None:
            signature, values = result
            invocation.return_value(GLib.Variant(signature, values))

    def call(self, path, iface, method, args, invocation):
        node = self.node(path)
        if iface == CACHE:
            return "(a((so)(so)(so)iiassusau))", ([],)
        if iface == ACCESSIBLE:
            return self.accessible(path, node, method, args)
        if iface == APPLICATION:
            if method == "GetLocale":
                return "(s)", (self.locale,)
            return "()", ()
        if path == model.FRAME:
            rect, layer = self.model.extents, 0
        elif node is not None:
            rect, layer = node.rect, node.layer
        else:
            raise LookupError("no element at " + path)
        origin = self.opts.origin
        if iface == COMPONENT:
            if method == "Contains":
                x, y = model.to_window(args[0], args[1], args[2], origin)
                return "(b)", (model.contains(rect, x, y),)
            if method == "GetAccessibleAtPoint":
                x, y = model.to_window(args[0], args[1], args[2], origin)
                hit = model.node_at(self.model, x, y) if path == model.FRAME else None
                return "((so))", (self.ref(hit.path if hit else model.NULL),)
            if method == "GetExtents":
                return "((iiii))", (model.extents(rect, args[0], origin),)
            if method == "GetPosition":
                x, y, _, _ = model.extents(rect, args[0], origin)
                return "(ii)", (x, y)
            if method == "GetSize":
                return "(ii)", (rect[2], rect[3])
            if method == "GetLayer":
                return "(u)", (7 if path == model.FRAME else 3,)      # ATSPI_LAYER_WINDOW / WIDGET
            if method == "GetMDIZOrder":
                return "(n)", (layer,)
            if method == "GetAlpha":
                return "(d)", (1.0,)
            if method == "GrabFocus":
                if node is None or "focus" not in node.actions:
                    return "(b)", (False,)
                self.request(node, "focus", None, invocation, answer)
                return None
        if iface == ACTION:
            index = args[0] if args else 0
            if method == "GetActions":
                return "(a(sss))", ([(name, model.ACTION_DESCRIPTIONS[name], "") for name in node.actions],)
            if not 0 <= index < len(node.actions):
                if method == "DoAction":
                    return "(b)", (False,)
                return "(s)", ("",)
            name = node.actions[index]
            if method in ("GetName", "GetLocalizedName"):
                return "(s)", (name,)
            if method == "GetDescription":
                return "(s)", (model.ACTION_DESCRIPTIONS[name],)
            if method == "GetKeyBinding":
                return "(s)", ("",)
            if method == "DoAction":
                self.request(node, name, None, invocation, answer)
                return None
        if iface == TEXT:
            text = node.text or ""
            if method == "GetText":
                return "(s)", (model.substring(text, args[0], args[1]),)
            if method in ("GetStringAtOffset", "GetTextAtOffset"):
                return "(sii)", model.text_at(text, args[0], args[1])
            if method == "GetCharacterAtOffset":
                return "(i)", (ord(text[args[0]]) if 0 <= args[0] < len(text) else 0,)
            if method == "GetNSelections":
                return "(i)", (0,)
            if method == "GetSelection":
                return "(ii)", (0, 0)
            if method in ("GetAttributes", "GetAttributeRun"):
                return "(a{ss}ii)", ({}, 0, len(text))
            if method in ("GetDefaultAttributes", "GetDefaultAttributeSet"):
                return "(a{ss})", ({},)
        raise NotImplementedError(iface + "." + method)

    def accessible(self, path, node, method, args):
        if path == model.ROOT:
            role, states, children, index = model.ROLE["APPLICATION"], set(), [model.FRAME], -1
            attributes = {"toolkit": "ai_love"}
            interfaces = [ACCESSIBLE, APPLICATION]
        elif path == model.FRAME:
            role, states, index = model.ROLE["FRAME"], model.frame_states(), 0
            children = [n.path for n in self.model.nodes]
            attributes, interfaces = {}, [ACCESSIBLE, COMPONENT]
        elif node is not None:
            role, states, children, index = node.role, node.states, [], node.index
            attributes = {"toolkit-role": node.toolkit_role,
                          "id": node.id if isinstance(node.id, str) else json.dumps(node.id)}
            interfaces = node.interfaces
        else:
            raise LookupError("no element at " + path)
        if method == "GetChildAtIndex":
            i = args[0]
            return "((so))", (self.ref(children[i] if 0 <= i < len(children) else model.NULL),)
        if method == "GetChildren":
            return "(a(so))", ([self.ref(child) for child in children],)
        if method == "GetIndexInParent":
            return "(i)", (index,)
        if method == "GetRelationSet":
            return "(a(ua(so)))", ([],)
        if method == "GetRole":
            return "(u)", (role,)
        if method in ("GetRoleName", "GetLocalizedRoleName"):
            return "(s)", (model.ROLE_NAMES.get(role, "unknown"),)
        if method == "GetState":
            return "(au)", (model.state_words(states),)
        if method == "GetAttributes":
            return "(a{ss})", (attributes,)
        if method == "GetApplication":
            return "((so))", (self.ref(model.ROOT),)
        if method == "GetInterfaces":
            return "(as)", (interfaces,)
        raise NotImplementedError(ACCESSIBLE + "." + method)


def answer(invocation, ok):
    invocation.return_value(GLib.Variant("(b)", (ok,)))


def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def parse(argv):
    parser = argparse.ArgumentParser(description="Expose an ai_love window (--a11y PREFIX) through AT-SPI2.")
    parser.add_argument("--prefix", required=True)
    parser.add_argument("--name", default="ai_love")
    parser.add_argument("--pid", type=int, default=0)
    parser.add_argument("--origin", default="0,0")
    parser.add_argument("--poll", type=int, default=50)
    parser.add_argument("--verbose", action="store_true")
    opts = parser.parse_args(argv)
    x, _, y = opts.origin.partition(",")
    opts.origin = (int(x or 0), int(y or 0))
    return opts


def main(argv):
    opts = parse(argv)
    try:
        adapter = Adapter(opts)
        adapter.loop = GLib.MainLoop()
        adapter.start()
    except GLib.Error as err:
        log({"kind": "atspi", "name": "no_bus", "error": err.message})
        return 2
    adapter.poll()
    GLib.timeout_add(opts.poll, adapter.poll)
    for number in (signal.SIGINT, signal.SIGTERM):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, number, adapter.loop.quit)
    adapter.loop.run()
    log({"kind": "atspi", "name": "exit"})
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
