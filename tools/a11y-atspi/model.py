"""The pure half of the AT-SPI2 adapter: ai_love's accessibility snapshot -> the AT-SPI object model.

No D-Bus, no GLib, no files. Everything here takes plain data and returns plain data, so the
mapping is tested by `python3 -m unittest` without a bus, a window or a screen reader.

  build(snapshot)            the snapshot `a11y.lua` publishes -> Model (frame + one Node per element)
  diff(old, new)             two models -> the AT-SPI events a screen reader expects, in order
  Requests                   AT-SPI calls -> action lines, one in flight, settled by the window's `ack`
  text_at(text, offset, g)   the Text interface's "string at offset" for the granularities we support
"""

import json

# --- AT-SPI constants (at-spi2-core `atspi-constants.h`; the suite checks them against Atspi.Role/StateType) ---

ROLE = {
    "UNKNOWN": 67, "APPLICATION": 75, "FRAME": 23, "PUSH_BUTTON": 43, "TOGGLE_BUTTON": 62,
    "CHECK_BOX": 7, "RADIO_BUTTON": 44, "PAGE_TAB": 37, "PAGE_TAB_LIST": 38, "MENU": 33,
    "MENU_BAR": 34, "MENU_ITEM": 35, "LINK": 88, "SLIDER": 51, "SPIN_BUTTON": 52, "ENTRY": 79,
    "PASSWORD_TEXT": 40, "COMBO_BOX": 11, "LIST": 31, "LIST_ITEM": 32, "TABLE": 55, "TABLE_ROW": 90,
    "TABLE_CELL": 56, "COLUMN_HEADER": 10, "TREE": 65, "TREE_ITEM": 91, "IMAGE": 27, "CANVAS": 6,
    "SEPARATOR": 50, "PANEL": 39, "DIALOG": 16, "STATUS_BAR": 54, "SCROLL_BAR": 48,
    "SCROLL_PANE": 49, "PROGRESS_BAR": 42, "HEADING": 83, "LABEL": 29, "LOG": 111,
    "INTERNAL_FRAME": 28, "TITLE_BAR": 104, "SECTION": 85, "TOOL_BAR": 63, "TOOL_TIP": 64,
    "NOTIFICATION": 101, "LAYERED_PANE": 30,
}

STATE = {
    "ACTIVE": 1, "CHECKED": 4, "EDITABLE": 7, "ENABLED": 8, "EXPANDABLE": 9, "FOCUSABLE": 11,
    "FOCUSED": 12, "PRESSED": 20, "RESIZABLE": 21, "SELECTABLE": 22, "SELECTED": 23,
    "SENSITIVE": 24, "SHOWING": 25, "VISIBLE": 30, "TRUNCATED": 34, "CHECKABLE": 41,
    "HAS_POPUP": 42,
}

#: ai_love role (the ARIA-like names `inspect.semantics` publishes) -> AT-SPI role name.
#: A role not listed is UNKNOWN when it offers no action, PUSH_BUTTON when it can be pressed.
ROLE_MAP = {
    "button": "PUSH_BUTTON", "tool": "PUSH_BUTTON", "shortcut": "PUSH_BUTTON",
    "switch": "TOGGLE_BUTTON", "checkbox": "CHECK_BOX", "radio": "RADIO_BUTTON",
    "radiogroup": "PANEL", "tab": "PAGE_TAB", "tablist": "PAGE_TAB_LIST",
    "menu": "MENU", "menubar": "MENU_BAR", "menuitem": "MENU_ITEM", "menubaritem": "MENU_ITEM",
    "link": "LINK", "slider": "SLIDER", "spinbutton": "SPIN_BUTTON", "textbox": "ENTRY",
    "combobox": "COMBO_BOX", "list": "LIST", "option": "LIST_ITEM", "table": "TABLE",
    "grid": "TABLE", "row": "TABLE_ROW", "rowdetail": "SECTION", "gridcell": "TABLE_CELL",
    "columnheader": "COLUMN_HEADER", "tree": "TREE", "treeitem": "TREE_ITEM",
    "image": "IMAGE", "canvas": "CANVAS", "separator": "SEPARATOR", "group": "PANEL",
    "panel": "PANEL", "pane": "PANEL", "dialog": "DIALOG", "status": "STATUS_BAR",
    "scrollbar": "SCROLL_BAR", "scrollarea": "SCROLL_PANE", "progressbar": "PROGRESS_BAR",
    "heading": "HEADING", "text": "LABEL", "log": "LOG", "window": "INTERNAL_FRAME",
    "windowtitle": "TITLE_BAR", "toolbar": "TOOL_BAR", "tooltip": "TOOL_TIP",
    "note": "NOTIFICATION", "layer": "LAYERED_PANE", "node": "PANEL", "port": "PUSH_BUTTON",
    "wire": "LINK",
}

#: The lower-case role names AT-SPI's GetRoleName answers (atspi_role_get_name).
ROLE_NAMES = {number: name.lower().replace("_", " ") for name, number in ROLE.items()}

CHECKABLE_ROLES = {"checkbox", "switch", "radio"}
SELECTABLE_ROLES = {"option", "row", "tab", "treeitem", "gridcell", "menuitem"}
VALUE_ROLES = {"slider", "spinbutton", "progressbar", "scrollbar"}
TEXT_ROLES = {"textbox", "text", "heading", "status"}

#: ai_love actions that are AT-SPI actions. `set_value` takes a value, so it is reached through
#: Value.CurrentValue instead; `focus` is also Component.GrabFocus.
ACTION_DESCRIPTIONS = {
    "press": "Press", "focus": "Focus", "increment": "Increase the value",
    "decrement": "Decrease the value",
}

ACTION_ORDER = ("press", "increment", "decrement", "focus")

ROOT = "/org/a11y/atspi/accessible/root"
FRAME = "/org/a11y/atspi/accessible/frame"
NODE_PREFIX = "/org/a11y/atspi/accessible/n"
NULL = "/org/a11y/atspi/null"

COORD_SCREEN, COORD_WINDOW, COORD_PARENT = 0, 1, 2


def node_path(node_id):
    """The D-Bus object path of an element: its id, JSON-encoded (so 1 and "1" differ), as hex.
    Deterministic, so the same element keeps its path across snapshots and helper restarts."""
    key = json.dumps(node_id, sort_keys=True, ensure_ascii=False)
    return NODE_PREFIX + key.encode("utf-8").hex()


def state_words(states):
    """A set of AT-SPI state numbers -> the two uint32 words GetState answers."""
    low, high = 0, 0
    for state in states:
        if state < 32:
            low |= 1 << state
        else:
            high |= 1 << (state - 32)
    return [low, high]


def _list(value):
    # json.lua writes an empty table as {} or []; both mean "none".
    if isinstance(value, list):
        return value
    return []


def _number(value):
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value)
    return None


class Node:
    """One element as AT-SPI sees it. Plain fields; `server.py` answers D-Bus calls from them."""

    __slots__ = ("id", "path", "toolkit_role", "role", "name", "rect", "states", "interfaces",
                 "actions", "settable", "value", "minimum", "maximum", "increment", "text", "layer", "index")

    def __init__(self, **fields):
        for slot in self.__slots__:
            setattr(self, slot, fields.get(slot))

    def __repr__(self):
        return "Node(%r, %s, %r)" % (self.id, self.toolkit_role, self.name)


def role_of(semantic):
    """ai_love role -> AT-SPI role number."""
    role = semantic.get("role")
    if role == "textbox" and semantic.get("secret"):
        return ROLE["PASSWORD_TEXT"]
    name = ROLE_MAP.get(role)
    if name is None:
        name = "PUSH_BUTTON" if "press" in _list(semantic.get("actions")) else "UNKNOWN"
    return ROLE[name]


def states_of(semantic, focus):
    """The AT-SPI states of one element."""
    role = semantic.get("role")
    states = {STATE["VISIBLE"], STATE["SHOWING"]}
    if not semantic.get("disabled"):
        states |= {STATE["ENABLED"], STATE["SENSITIVE"]}
    if semantic.get("focusable"):
        states.add(STATE["FOCUSABLE"])
    if semantic.get("focused") or (focus is not None and semantic.get("id") == focus):
        states.add(STATE["FOCUSED"])
    if role in CHECKABLE_ROLES:
        states.add(STATE["CHECKABLE"])
        on = semantic.get("selected") if role == "radio" else semantic.get("value")
        if on is True:
            states.add(STATE["CHECKED"])
            if role == "switch":
                states.add(STATE["PRESSED"])
    elif role in SELECTABLE_ROLES:
        states.add(STATE["SELECTABLE"])
        if semantic.get("selected"):
            states.add(STATE["SELECTED"])
    elif semantic.get("selected"):
        states.add(STATE["SELECTED"])
    if role == "textbox" and not semantic.get("disabled"):
        states.add(STATE["EDITABLE"])
    if semantic.get("haspopup"):
        states.add(STATE["HAS_POPUP"])
    if role == "combobox":
        states.add(STATE["EXPANDABLE"])
    if semantic.get("truncated"):
        states.add(STATE["TRUNCATED"])
    return states


def text_of(semantic):
    """The Text interface's content: an entry's value (never a secret's), else the label."""
    role = semantic.get("role")
    if role == "textbox":
        if semantic.get("secret"):
            return ""
        value = semantic.get("value")
        return value if isinstance(value, str) else ""
    value = semantic.get("value")
    if role == "text" and isinstance(value, str):
        return value
    label = semantic.get("label")
    return label if isinstance(label, str) else ""


def _rect(semantic):
    r = semantic.get("rect") or {}
    def num(key):
        value = r.get(key) if isinstance(r, dict) else None
        return int(round(value)) if isinstance(value, (int, float)) else 0
    return (num("x"), num("y"), num("w"), num("h"))


def build_node(semantic, focus, index):
    """One semantic node (an entry of the snapshot's `nodes`) -> Node."""
    role = semantic.get("role")
    # The default action (index 0, what a screen reader's "activate" runs) is what the element does, not focus.
    offered = _list(semantic.get("actions"))
    actions = [name for name in ACTION_ORDER if name in offered]
    interfaces = ["org.a11y.atspi.Accessible", "org.a11y.atspi.Component"]
    if actions:
        interfaces.append("org.a11y.atspi.Action")
    value = _number(semantic.get("value"))
    minimum = _number(semantic.get("min"))
    maximum = _number(semantic.get("max"))
    increment = _number(semantic.get("step"))
    if role == "progressbar":
        minimum, maximum = (0.0 if minimum is None else minimum), (1.0 if maximum is None else maximum)
    if role in VALUE_ROLES and value is not None:
        interfaces.append("org.a11y.atspi.Value")
    if role in TEXT_ROLES:
        interfaces.append("org.a11y.atspi.Text")
    label = semantic.get("label")
    return Node(
        id=semantic.get("id"), path=node_path(semantic.get("id")), toolkit_role=role or "",
        role=role_of(semantic), name=label if isinstance(label, str) else "",
        rect=_rect(semantic), states=states_of(semantic, focus), interfaces=interfaces,
        actions=actions, settable="set_value" in _list(semantic.get("actions")), value=value,
        minimum=minimum if minimum is not None else (value if value is not None else 0.0),
        maximum=maximum if maximum is not None else (value if value is not None else 0.0),
        increment=increment if increment is not None else 0.0,
        text=text_of(semantic) if role in TEXT_ROLES else None,
        layer=semantic.get("layer") if isinstance(semantic.get("layer"), int) else 0,
        index=index)


class Model:
    """The whole window: the frame's extents and its children, in the snapshot's draw order."""

    def __init__(self, nodes, focus, ack):
        self.nodes = nodes                                   # list of Node, index = index in parent
        self.by_path = {node.path: node for node in nodes}
        self.focus = focus                                   # the focused element's path, or None
        self.ack = ack                                       # the snapshot's ack, or None
        right = max([x + w for (x, _, w, _) in (n.rect for n in nodes)] or [0])
        bottom = max([y + h for (_, y, _, h) in (n.rect for n in nodes)] or [0])
        self.extents = (0, 0, right, bottom)                 # the window: what its elements cover


def build(snapshot):
    """A decoded `<prefix>.json` -> Model. Elements with a repeated id keep the first occurrence."""
    snapshot = snapshot if isinstance(snapshot, dict) else {}
    focus = snapshot.get("focus")
    nodes, seen = [], set()
    for semantic in _list(snapshot.get("nodes")):
        if not isinstance(semantic, dict) or semantic.get("id") is None:
            continue
        path = node_path(semantic.get("id"))
        if path in seen:
            continue
        seen.add(path)
        nodes.append(build_node(semantic, focus, len(nodes)))
    focused = [node.path for node in nodes if STATE["FOCUSED"] in node.states]
    ack = snapshot.get("ack") if isinstance(snapshot.get("ack"), dict) else None
    return Model(nodes, focused[0] if focused else None, ack)


EMPTY = Model([], None, None)


def frame_states():
    """The frame is always shown, enabled and active: the snapshot does not say whether the OS window
    has the keyboard, and a screen reader ignores focus events from an inactive window."""
    return {STATE[name] for name in ("ACTIVE", "ENABLED", "SENSITIVE", "SHOWING", "VISIBLE", "RESIZABLE")}


# --- events --------------------------------------------------------------------------------------

def event(path, member, detail="", detail1=0, detail2=0, data=("i", 0), interface="org.a11y.atspi.Event.Object"):
    """One AT-SPI event signal as data. `data` is ("ref", path) | ("s", text) | ("d", number) | ("i", 0)."""
    return {"path": path, "interface": interface, "member": member, "detail": detail,
            "detail1": detail1, "detail2": detail2, "data": data}


#: States whose change is announced. FOCUSED is handled apart, so the loss comes before the gain.
ANNOUNCED_STATES = ("CHECKED", "SELECTED", "PRESSED", "ENABLED", "SENSITIVE", "FOCUSABLE",
                    "EDITABLE", "TRUNCATED")


def diff(old, new):
    """The events that take a screen reader from `old` to `new`, in the order it needs them:
    children removed, children added, names and values, states, then focus (loss, then gain)."""
    events = []
    old_paths = {node.path for node in old.nodes}
    new_paths = {node.path for node in new.nodes}
    for node in reversed(old.nodes):
        if node.path not in new_paths:
            events.append(event(FRAME, "ChildrenChanged", "remove", node.index, 0, ("ref", node.path)))
    for node in new.nodes:
        if node.path not in old_paths:
            events.append(event(FRAME, "ChildrenChanged", "add", node.index, 0, ("ref", node.path)))
    for node in new.nodes:
        before = old.by_path.get(node.path)
        if before is None:
            continue
        if before.name != node.name:
            events.append(event(node.path, "PropertyChange", "accessible-name", 0, 0, ("s", node.name)))
        if before.role != node.role:
            events.append(event(node.path, "PropertyChange", "accessible-role", 0, 0, ("i", node.role)))
        if before.value != node.value and node.value is not None:
            events.append(event(node.path, "PropertyChange", "accessible-value", 0, 0, ("d", node.value)))
        if before.text != node.text and node.text is not None:
            if before.text:
                events.append(event(node.path, "TextChanged", "delete", 0, len(before.text), ("s", before.text)))
            if node.text:
                events.append(event(node.path, "TextChanged", "insert", 0, len(node.text), ("s", node.text)))
        for name in ANNOUNCED_STATES:
            state = STATE[name]
            if (state in before.states) != (state in node.states):
                events.append(event(node.path, "StateChanged", name.lower(), int(state in node.states)))
    if old.focus != new.focus:
        if old.focus is not None and old.focus in new.by_path:
            events.append(event(old.focus, "StateChanged", "focused", 0))
        if new.focus is not None:
            events.append(event(new.focus, "StateChanged", "focused", 1))
            events.append(event(new.focus, "Focus", interface="org.a11y.atspi.Event.Focus"))
    return events


# --- geometry ------------------------------------------------------------------------------------

def extents(node_rect, coord_type, origin=(0, 0)):
    """An element's (x, y, w, h) in the coordinates asked for. The snapshot is window-relative and
    the element's parent is the frame at (0, 0), so WINDOW and PARENT are the same; SCREEN adds
    `origin`, the window's position on screen when the helper was told it (else 0, 0)."""
    x, y, w, h = node_rect
    if coord_type == COORD_SCREEN:
        return (x + origin[0], y + origin[1], w, h)
    return (x, y, w, h)


def to_window(x, y, coord_type, origin=(0, 0)):
    """A point in `coord_type` coordinates -> window coordinates."""
    if coord_type == COORD_SCREEN:
        return (x - origin[0], y - origin[1])
    return (x, y)


def contains(node_rect, x, y):
    rx, ry, rw, rh = node_rect
    return rx <= x < rx + rw and ry <= y < ry + rh


def node_at(model, x, y):
    """The topmost element at a window point: the highest layer, then the last drawn."""
    best = None
    for node in model.nodes:
        if contains(node.rect, x, y) and (best is None or node.layer >= best.layer):
            best = node
    return best


# --- text ----------------------------------------------------------------------------------------

#: AtspiTextGranularity
GRANULARITY_CHAR, GRANULARITY_WORD, GRANULARITY_SENTENCE, GRANULARITY_LINE, GRANULARITY_PARAGRAPH = range(5)


def text_at(text, offset, granularity):
    """(string, start, end) at `offset`: one character, one word (with its trailing spaces), or for
    sentence, line and paragraph the whole text, which is one line in every ai_love text node but a
    multi-line field (a documented limit)."""
    n = len(text)
    if offset < 0 or offset > n or n == 0:
        return ("", 0, 0)
    if granularity == GRANULARITY_CHAR:
        if offset >= n:
            return ("", n, n)
        return (text[offset], offset, offset + 1)
    if granularity == GRANULARITY_WORD:
        start = offset
        while start > 0 and not text[start - 1].isspace():
            start -= 1
        end = offset
        while end < n and not text[end].isspace():
            end += 1
        while end < n and text[end].isspace():
            end += 1
        return (text[start:end], start, end)
    return (text, 0, n)


def substring(text, start, end):
    """Text.GetText: end -1 means to the end."""
    n = len(text)
    if end < 0 or end > n:
        end = n
    start = max(0, min(start, n))
    return text[start:end] if end >= start else ""


# --- actions -------------------------------------------------------------------------------------

def action_line(seq, node_id, action, value=None):
    """One request for `<prefix>.actions.jsonl`, as a11y.lua reads it."""
    request = {"seq": seq, "id": node_id, "action": action}
    if value is not None:
        request["value"] = value
    return json.dumps(request, ensure_ascii=False)


class Requests:
    """AT-SPI calls (DoAction, GrabFocus, CurrentValue) -> action lines, one in flight.

    The window acknowledges only its latest request, so a second request waits until the first one's
    ack arrives (or `timeout` seconds pass with none: the window is gone or stuck). `token` is the
    caller's handle for the reply (a D-Bus invocation), returned with the result.

      submit(...)    -> lines to append now
      settle(ack, now) -> (finished [(token, ok, error)], lines to append now)
    """

    def __init__(self, first_seq=1, timeout=5.0):
        self.next_seq = first_seq
        self.timeout = timeout
        self.waiting = []          # [(seq, line, token)]
        self.inflight = None       # (seq, token, sent_at)

    def _send_next(self, now):
        if self.inflight is not None or not self.waiting:
            return []
        seq, line, token = self.waiting.pop(0)
        self.inflight = (seq, token, now)
        return [line]

    def submit(self, node_id, action, value=None, token=None, now=0.0):
        seq = self.next_seq
        self.next_seq += 1
        self.waiting.append((seq, action_line(seq, node_id, action, value), token))
        return self._send_next(now)

    def settle(self, ack, now):
        finished = []
        if self.inflight is not None:
            seq, token, sent_at = self.inflight
            if isinstance(ack, dict) and ack.get("seq") == seq:
                finished.append((token, ack.get("ok") is True, ack.get("error")))
                self.inflight = None
            elif now - sent_at > self.timeout:
                finished.append((token, False, "no acknowledgement in %.0f s" % self.timeout))
                self.inflight = None
        return finished, self._send_next(now)


def first_seq(snapshot):
    """Number requests past any ack already in the snapshot, so a stale ack cannot answer a new request."""
    ack = snapshot.get("ack") if isinstance(snapshot, dict) else None
    seq = ack.get("seq") if isinstance(ack, dict) else None
    return (seq + 1) if isinstance(seq, int) else 1
