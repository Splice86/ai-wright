#!/usr/bin/env python3
"""Read an AT-SPI application the way a screen reader does (libatspi, through gi.repository.Atspi).

    python3 tools/a11y-atspi/probe.py --program NAME [--press LABEL] [--events SECONDS]

Prints one JSON object per element (role, name, states, extents, actions, value), then, with
`--press`, runs the first action of the first element named LABEL and prints its result, and with
`--events`, every focus, state, property and children event the application sends for that long.
It is how `server.py` is checked against a real AT-SPI client; it changes nothing but what it presses.
"""

import argparse
import json
import warnings
import sys
import time

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, GLib  # noqa: E402

warnings.simplefilter("ignore", DeprecationWarning)   # the Action and Text getters are deprecated aliases


def find_program(name, wait):
    deadline = time.monotonic() + wait
    while True:
        desktop = Atspi.get_desktop(0)
        for i in range(desktop.get_child_count()):
            program = desktop.get_child_at_index(i)
            if program is not None and program.get_name() == name:
                return program
        if time.monotonic() > deadline:
            return None
        time.sleep(0.2)


def describe(acc, depth):
    states = acc.get_state_set().get_states()
    item = {"depth": depth, "role": acc.get_role_name(), "name": acc.get_name(),
            "states": sorted(s.value_nick for s in states)}
    iface = acc.get_interfaces()
    item["interfaces"] = iface
    if "Component" in iface:
        e = acc.get_extents(Atspi.CoordType.WINDOW)
        item["extents"] = [e.x, e.y, e.width, e.height]
    if "Action" in iface:
        item["actions"] = [Atspi.Action.get_action_name(acc, i) for i in range(Atspi.Action.get_n_actions(acc))]
    if "Value" in iface:
        item["value"] = [Atspi.Value.get_minimum_value(acc), Atspi.Value.get_current_value(acc),
                         Atspi.Value.get_maximum_value(acc)]
    if "Text" in iface:
        item["text"] = Atspi.Text.get_text(acc, 0, -1)
    return item


def walk(acc, depth, out):
    out.append((acc, describe(acc, depth)))
    for i in range(acc.get_child_count()):
        child = acc.get_child_at_index(i)
        if child is not None:
            walk(child, depth + 1, out)


def main(argv):
    parser = argparse.ArgumentParser()
    parser.add_argument("--program", "--app", dest="program", default="ai_love")  # --app: the deprecated name
    parser.add_argument("--press")
    parser.add_argument("--events", type=float, default=0)
    parser.add_argument("--wait", type=float, default=10)
    opts = parser.parse_args(argv)
    program = find_program(opts.program, opts.wait)
    if program is None:
        print(json.dumps({"error": "no application named " + opts.program}))
        return 1
    seen = []

    def on_event(ev):
        seen.append({"type": ev.type, "source": ev.source.get_name() if ev.source else None,
                     "detail1": ev.detail1})

    listener = Atspi.EventListener.new(on_event)
    for kind in ("object:state-changed:focused", "object:state-changed:checked", "object:children-changed",
                 "object:property-change:accessible-name", "object:property-change:accessible-value"):
        listener.register(kind)

    out = []
    walk(program, 0, out)
    for _, item in out:
        print(json.dumps(item, ensure_ascii=False))
    code = 0
    if opts.press:
        target = next((acc for acc, item in out if item["name"] == opts.press and item.get("actions")), None)
        if target is None:
            print(json.dumps({"error": "nothing named %r with an action" % opts.press}))
            code = 1
        else:
            action = Atspi.Action.get_action_name(target, 0)      # before: the press may remove the element
            ok = Atspi.Action.do_action(target, 0)
            print(json.dumps({"pressed": opts.press, "action": action, "result": ok}))
            code = 0 if ok else 1
    if opts.events > 0:
        end = time.monotonic() + opts.events
        context = GLib.MainContext.default()
        while time.monotonic() < end:
            context.iteration(False)
            time.sleep(0.01)
        for item in seen:
            print(json.dumps({"event": item}, ensure_ascii=False))
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
