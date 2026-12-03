"""The mapping from ai_love's snapshot to AT-SPI, without a bus: `python3 -m unittest` in this directory."""

import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import model  # noqa: E402

S = model.STATE
R = model.ROLE


def snap(nodes, focus=None, ack=None):
    document = {"version": 1, "focus": focus, "nodes": nodes}
    if ack is not None:
        document["ack"] = ack
    return document


def button(node_id="save", label="Save", **extra):
    node = {"id": node_id, "role": "button", "label": label, "rect": {"x": 10, "y": 20, "w": 80, "h": 24},
            "layer": 0, "focusable": True, "focused": False, "disabled": False, "actions": ["focus", "press"]}
    node.update(extra)
    return node


class Roles(unittest.TestCase):
    def test_common_roles(self):
        cases = {"button": "PUSH_BUTTON", "checkbox": "CHECK_BOX", "switch": "TOGGLE_BUTTON",
                 "radio": "RADIO_BUTTON", "tab": "PAGE_TAB", "slider": "SLIDER", "textbox": "ENTRY",
                 "combobox": "COMBO_BOX", "menuitem": "MENU_ITEM", "row": "TABLE_ROW", "treeitem": "TREE_ITEM",
                 "progressbar": "PROGRESS_BAR", "dialog": "DIALOG", "text": "LABEL", "heading": "HEADING"}
        for role, name in cases.items():
            self.assertEqual(model.role_of({"role": role}), R[name], role)

    def test_secret_textbox_is_password_text(self):
        self.assertEqual(model.role_of({"role": "textbox", "secret": True}), R["PASSWORD_TEXT"])

    def test_unknown_role_falls_back_on_what_it_does(self):
        self.assertEqual(model.role_of({"role": "gizmo", "actions": ["press"]}), R["PUSH_BUTTON"])
        self.assertEqual(model.role_of({"role": "gizmo", "actions": {}}), R["UNKNOWN"])

    def test_every_mapped_name_exists(self):
        for name in model.ROLE_MAP.values():
            self.assertIn(name, R)

    def test_constants_match_libatspi(self):
        try:
            import gi
            gi.require_version("Atspi", "2.0")
            from gi.repository import Atspi
        except (ImportError, ValueError):
            self.skipTest("no gi.repository.Atspi here")
        for name, number in R.items():
            self.assertEqual(int(getattr(Atspi.Role, name)), number, name)
        for name, number in S.items():
            self.assertEqual(int(getattr(Atspi.StateType, name)), number, name)


class States(unittest.TestCase):
    def test_button(self):
        states = model.states_of(button(), None)
        for name in ("ENABLED", "SENSITIVE", "SHOWING", "VISIBLE", "FOCUSABLE"):
            self.assertIn(S[name], states, name)
        self.assertNotIn(S["FOCUSED"], states)

    def test_focus_from_node_or_document(self):
        self.assertIn(S["FOCUSED"], model.states_of(button(focused=True), None))
        self.assertIn(S["FOCUSED"], model.states_of(button(), "save"))

    def test_disabled(self):
        states = model.states_of(button(disabled=True), None)
        self.assertNotIn(S["ENABLED"], states)
        self.assertNotIn(S["SENSITIVE"], states)

    def test_checked(self):
        self.assertIn(S["CHECKED"], model.states_of({"role": "checkbox", "value": True}, None))
        self.assertNotIn(S["CHECKED"], model.states_of({"role": "checkbox", "value": False}, None))
        self.assertIn(S["CHECKABLE"], model.states_of({"role": "checkbox", "value": False}, None))
        self.assertIn(S["PRESSED"], model.states_of({"role": "switch", "value": True}, None))
        self.assertIn(S["CHECKED"], model.states_of({"role": "radio", "selected": True}, None))

    def test_selected(self):
        states = model.states_of({"role": "option", "selected": True}, None)
        self.assertIn(S["SELECTED"], states)
        self.assertIn(S["SELECTABLE"], states)

    def test_words(self):
        self.assertEqual(model.state_words({S["ENABLED"], S["CHECKABLE"]}), [1 << 8, 1 << (41 - 32)])


class Build(unittest.TestCase):
    def test_tree(self):
        m = model.build(snap([button(), button("quit", "Quit", rect={"x": 100, "y": 20, "w": 60, "h": 24})],
                             focus="quit"))
        self.assertEqual([n.name for n in m.nodes], ["Save", "Quit"])
        self.assertEqual([n.index for n in m.nodes], [0, 1])
        self.assertEqual(m.focus, model.node_path("quit"))
        self.assertEqual(m.nodes[0].rect, (10, 20, 80, 24))
        self.assertEqual(m.extents, (0, 0, 160, 44))
        self.assertEqual(m.nodes[0].actions, ["press", "focus"], "the default action is index 0")
        self.assertIn("org.a11y.atspi.Action", m.nodes[0].interfaces)

    def test_paths_are_stable_and_distinct(self):
        self.assertEqual(model.node_path("a"), model.node_path("a"))
        self.assertNotEqual(model.node_path(1), model.node_path("1"))
        self.assertRegex(model.node_path("menu:File>New é"), r"^/org/a11y/atspi/accessible/n[0-9a-f]+$")

    def test_duplicates_and_junk_are_dropped(self):
        m = model.build(snap([button(), button(label="Again"), {"role": "button"}, "junk"]))
        self.assertEqual([n.name for n in m.nodes], ["Save"])
        self.assertEqual(model.build(None).nodes, [])

    def test_slider_has_value(self):
        m = model.build(snap([{"id": "vol", "role": "slider", "label": "Volume", "value": 0.25, "min": 0,
                               "max": 2, "step": 0.1, "actions": ["focus", "increment", "decrement"]}]))
        node = m.nodes[0]
        self.assertIn("org.a11y.atspi.Value", node.interfaces)
        self.assertEqual((node.value, node.minimum, node.maximum, node.increment), (0.25, 0.0, 2.0, 0.1))
        self.assertFalse(node.settable)

    def test_slider_without_range_reports_its_value_as_both_ends(self):
        node = model.build(snap([{"id": "s", "role": "slider", "value": 3}])).nodes[0]
        self.assertEqual((node.minimum, node.maximum), (3.0, 3.0))

    def test_progress_is_a_ratio(self):
        node = model.build(snap([{"id": "p", "role": "progressbar", "value": 0.5}])).nodes[0]
        self.assertEqual((node.minimum, node.maximum), (0.0, 1.0))

    def test_textbox_text_and_secret(self):
        field = {"id": "f", "role": "textbox", "label": "Name", "value": "Ada", "actions": ["focus", "set_value"]}
        node = model.build(snap([field])).nodes[0]
        self.assertEqual(node.text, "Ada")
        self.assertTrue(node.settable)
        self.assertIn("org.a11y.atspi.Text", node.interfaces)
        self.assertNotIn("set_value", node.actions)
        secret = model.build(snap([dict(field, secret=True)])).nodes[0]
        self.assertEqual(secret.text, "")

    def test_ack(self):
        self.assertEqual(model.build(snap([], ack={"seq": 4, "ok": True})).ack, {"seq": 4, "ok": True})


class Diff(unittest.TestCase):
    def members(self, events):
        return [(e["member"], e["detail"], e["detail1"]) for e in events]

    def test_nothing_changed(self):
        m = model.build(snap([button()]))
        self.assertEqual(model.diff(m, model.build(snap([button()]))), [])

    def test_children(self):
        old = model.build(snap([button(), button("quit", "Quit")]))
        new = model.build(snap([button(), button("open", "Open")]))
        events = model.diff(old, new)
        self.assertEqual(self.members(events), [("ChildrenChanged", "remove", 1), ("ChildrenChanged", "add", 1)])
        self.assertEqual(events[0]["data"], ("ref", model.node_path("quit")))
        self.assertEqual(events[1]["path"], model.FRAME)

    def test_name_value_and_state(self):
        old = model.build(snap([button(), {"id": "c", "role": "checkbox", "label": "Wrap", "value": False}]))
        new = model.build(snap([button(label="Save as"), {"id": "c", "role": "checkbox", "label": "Wrap", "value": True}]))
        self.assertEqual(self.members(model.diff(old, new)),
                         [("PropertyChange", "accessible-name", 0), ("StateChanged", "checked", 1)])

    def test_value_change(self):
        old = model.build(snap([{"id": "v", "role": "slider", "value": 0.1}]))
        new = model.build(snap([{"id": "v", "role": "slider", "value": 0.2}]))
        events = model.diff(old, new)
        self.assertEqual(self.members(events), [("PropertyChange", "accessible-value", 0)])
        self.assertEqual(events[0]["data"], ("d", 0.2))

    def test_focus_moves_loss_first(self):
        old = model.build(snap([button(), button("quit", "Quit")], focus="save"))
        new = model.build(snap([button(), button("quit", "Quit")], focus="quit"))
        events = model.diff(old, new)
        self.assertEqual(self.members(events), [("StateChanged", "focused", 0), ("StateChanged", "focused", 1),
                                                ("Focus", "", 0)])
        self.assertEqual(events[0]["path"], model.node_path("save"))
        self.assertEqual(events[1]["path"], model.node_path("quit"))
        self.assertEqual(events[2]["interface"], "org.a11y.atspi.Event.Focus")

    def test_first_snapshot_announces_children_and_focus(self):
        events = model.diff(model.EMPTY, model.build(snap([button()], focus="save")))
        self.assertEqual(self.members(events), [("ChildrenChanged", "add", 0), ("StateChanged", "focused", 1),
                                                ("Focus", "", 0)])

    def test_text_change(self):
        old = model.build(snap([{"id": "f", "role": "textbox", "value": "ab"}]))
        new = model.build(snap([{"id": "f", "role": "textbox", "value": "abc"}]))
        self.assertEqual(self.members(model.diff(old, new)), [("TextChanged", "delete", 0), ("TextChanged", "insert", 0)])


class Geometry(unittest.TestCase):
    def test_extents(self):
        self.assertEqual(model.extents((10, 20, 30, 40), model.COORD_WINDOW), (10, 20, 30, 40))
        self.assertEqual(model.extents((10, 20, 30, 40), model.COORD_PARENT), (10, 20, 30, 40))
        self.assertEqual(model.extents((10, 20, 30, 40), model.COORD_SCREEN, (100, 200)), (110, 220, 30, 40))
        self.assertEqual(model.to_window(110, 220, model.COORD_SCREEN, (100, 200)), (10, 20))

    def test_hit_prefers_the_top_layer_then_the_last_drawn(self):
        panel = {"id": "p", "role": "group", "rect": {"x": 0, "y": 0, "w": 200, "h": 200}, "layer": 0}
        under = button("a", rect={"x": 10, "y": 10, "w": 50, "h": 50}, layer=1)
        over = button("b", rect={"x": 10, "y": 10, "w": 50, "h": 50}, layer=1)
        m = model.build(snap([panel, under, over]))
        self.assertEqual(model.node_at(m, 20, 20).id, "b")
        self.assertEqual(model.node_at(m, 150, 150).id, "p")
        self.assertIsNone(model.node_at(m, 500, 5))


class Text(unittest.TestCase):
    def test_granularities(self):
        self.assertEqual(model.text_at("hello world", 1, model.GRANULARITY_CHAR), ("e", 1, 2))
        self.assertEqual(model.text_at("hello world", 2, model.GRANULARITY_WORD), ("hello ", 0, 6))
        self.assertEqual(model.text_at("hello world", 8, model.GRANULARITY_WORD), ("world", 6, 11))
        self.assertEqual(model.text_at("hello world", 3, model.GRANULARITY_LINE), ("hello world", 0, 11))
        self.assertEqual(model.text_at("", 0, model.GRANULARITY_CHAR), ("", 0, 0))

    def test_substring(self):
        self.assertEqual(model.substring("hello", 1, -1), "ello")
        self.assertEqual(model.substring("hello", 1, 3), "el")


class Requests(unittest.TestCase):
    def test_action_line(self):
        self.assertEqual(json.loads(model.action_line(3, "save", "press")), {"seq": 3, "id": "save", "action": "press"})
        self.assertEqual(json.loads(model.action_line(4, "f", "set_value", "x"))["value"], "x")

    def test_one_in_flight_settled_by_ack(self):
        r = model.Requests(first_seq=7)
        lines = r.submit("save", "press", token="a", now=0)
        self.assertEqual([json.loads(line)["seq"] for line in lines], [7])
        self.assertEqual(r.submit("quit", "press", token="b", now=0), [])        # waits for the first ack
        self.assertEqual(r.settle({"seq": 6, "ok": True}, 0.1), ([], []))         # a stale ack answers nothing
        finished, lines = r.settle({"seq": 7, "ok": True}, 0.2)
        self.assertEqual(finished, [("a", True, None)])
        self.assertEqual(json.loads(lines[0]), {"seq": 8, "id": "quit", "action": "press"})
        finished, _ = r.settle({"seq": 8, "ok": False, "error": "no element"}, 0.3)
        self.assertEqual(finished, [("b", False, "no element")])

    def test_timeout_frees_the_channel(self):
        r = model.Requests(first_seq=1, timeout=1.0)
        r.submit("save", "press", token="a", now=0)
        r.submit("quit", "press", token="b", now=0)
        finished, lines = r.settle(None, 2.0)
        self.assertEqual(finished[0][:2], ("a", False))
        self.assertEqual(json.loads(lines[0])["id"], "quit")

    def test_first_seq_skips_a_stale_ack(self):
        self.assertEqual(model.first_seq(snap([], ack={"seq": 41, "ok": True})), 42)
        self.assertEqual(model.first_seq(snap([])), 1)


if __name__ == "__main__":
    unittest.main()
