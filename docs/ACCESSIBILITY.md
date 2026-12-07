# Screen readers: an ai-wright window on AT-SPI2 (Linux)

A LÖVE window is one OpenGL surface: Orca, or any AT-SPI client, sees nothing inside it. The toolkit
already knows what is there (every zone has a role, a label, a value, a focus state and the actions it
accepts) and publishes it with `--a11y PREFIX` (`modules/core/a11y.lua`, the protocol is in
[`MULTIWINDOW.md`](MULTIWINDOW.md)). `tools/a11y-atspi` is the Linux half: a helper process that serves
that tree on the accessibility bus as an AT-SPI2 application, and turns what a screen reader does into
the same action lines an automation driver writes.

```sh
love programs/notepad --a11y "$DIR/np" &                      # the window: publishes $DIR/np.json
love tools/a11y-atspi --prefix "$DIR/np" --name "Notepad" --pid $!
```

`$DIR` is a private directory (mode 0700): whoever can write the actions file can press and type as
this user. The helper exits when the window does (`--pid`), on SIGINT/SIGTERM, and leaves the bus with
it; the registry drops the application when its connection goes. It logs JSON lines on stderr, and
exits 2 on bad arguments or when there is no accessibility bus.

| option | meaning |
|---|---|
| `--prefix PREFIX` | the window's `--a11y` prefix (required) |
| `--name NAME` | the name of the application and of its frame, what Orca says for the window (default `ai-wright`) |
| `--pid PID` | exit when that process exits |
| `--origin X,Y` | the window's position on screen, added to SCREEN coordinates (default `0,0`) |
| `--poll MS` | how often the snapshot is looked at (default 50) |
| `--verbose` | every event and request, as JSON lines on stderr |

Needs: LÖVE, the system's GLib/GIO libraries, a session bus and the AT-SPI bus (`at-spi2-core`, on
any desktop with accessibility on). Nothing to compile or install; no D-Bus in the window's
process.

## Why a helper process

AT-SPI2 is D-Bus: an application exports objects on the accessibility bus, answers calls on them and
emits signals. LÖVE has no D-Bus, and binding a D-Bus library through FFI into the frame's process
would put IPC, its callbacks and its crashes next to the frame ([`NATIVE.md`](NATIVE.md)). The
portable half already speaks files, so the adapter is a separate process: the window stays a plain
LÖVE program, the adapter can crash or be restarted without touching it, and the same two files serve
a plan, an agent and a screen reader.

The adapter is Lua, run by LÖVE with no window, and calls the system's GIO through LuaJIT's FFI
(`modules/core/gio.lua`, shared with the tray helper): GIO does the bus, the introspection and
`org.freedesktop.DBus.Properties`, and the adapter only answers. `model.lua` is the pure mapping
(no D-Bus), with its own spec; `server.lua` is the D-Bus edge.

## What a screen reader sees

```text
application   (Name = --name; Application: ToolkitName "ai-wright")
└─ frame      (Name = --name; Component: the window, 0,0 to the far edge of its elements)
   └─ one child per semantic node, in draw order (flat)
```

Each node is an object at `/org/a11y/atspi/accessible/n<hex of its JSON id>`, so an element keeps its
path for as long as it keeps its id, across snapshots and helper restarts.

| AT-SPI | from the node |
|---|---|
| `Accessible.Name` | `label` |
| `Accessible.AccessibleId`, attribute `id` | `id` |
| attribute `toolkit-role` | `role`, as ai-wright names it |
| `GetRole` | `role`, mapped below |
| `GetState` | below |
| `Component.GetExtents` | `rect`: WINDOW and PARENT are the same (the frame is at 0,0); SCREEN adds `--origin` |
| `Component.GetAccessibleAtPoint` (frame) | the element at the point on the highest `layer`, the last drawn |
| `Component.GrabFocus` | the `focus` action |
| `Action` | `actions`: `press`, `increment`, `decrement`, `focus`, in that order (index 0 is the default action) |
| `Value` | slider, spinbutton, progressbar, scrollbar with a number `value`; `min`, `max`, `step` |
| `Text` | textbox (its `value`; a `secret` one is empty), text (a string `value` if it has one, else its label), heading, status (their label) |

**Roles.**

| ai-wright | AT-SPI |
|---|---|
| button, tool, shortcut, port | push button |
| switch | toggle button |
| checkbox / radio | check box / radio button |
| tab / tablist | page tab / page tab list |
| menu / menubar / menuitem, menubaritem | menu / menu bar / menu item |
| link, wire | link |
| slider / spinbutton / progressbar / scrollbar | slider / spin button / progress bar / scroll bar |
| textbox (secret) | entry (password text) |
| combobox | combo box |
| list / option | list / list item |
| table, grid / row / gridcell / columnheader | table / table row / table cell / column header |
| tree / treeitem | tree / tree item |
| group, radiogroup, panel, pane, node | panel |
| dialog / window / windowtitle | dialog / internal frame / title bar |
| status / log / note | status bar / log / notification |
| heading / text | heading / label |
| toolbar / tooltip | tool bar / tool tip |
| image / canvas / separator / scrollarea / rowdetail / layer | image / canvas / separator / scroll pane / section / layered pane |
| anything else | push button if it can be pressed, else unknown |

**States.** Every node is `visible` and `showing` (a zone exists only when it was drawn); `enabled` and
`sensitive` unless `disabled`; `focusable`, `focused`; checkbox, switch, radio are `checkable`, and
`checked` when their value is true (a radio: when `selected`), a switch also `pressed`; option, row, tab,
treeitem, gridcell, menuitem are `selectable`, and `selected` when the node says so; a textbox is
`editable`; `has-popup`, `truncated`; a combobox is `expandable`. The frame is always `active`.

## Events

Each new snapshot is compared with the last, and the difference is sent in this order:

1. `object:children-changed:remove` / `:add` on the frame, with the child's index and reference;
2. `object:property-change:accessible-name` / `accessible-value` (a number), `object:text-changed`;
3. `object:state-changed:<state>` for checked, selected, pressed, enabled, sensitive, focusable,
   editable, truncated;
4. focus: `object:state-changed:focused` 0 on the element that had it, 1 on the one that has it, and
   `focus:` on that one.

The frame announces `window:activate` when the helper starts.

## Actions: the ack protocol

`DoAction`, `GrabFocus` and a `Value.CurrentValue` write `{ "seq", "id", "action", "value"? }` to
`PREFIX.actions.jsonl`, exactly what `remote.lua` writes. One request is in flight: the next is written
when the window's `ack` for this one appears in the snapshot, which is `a11y.SETTLE` frames after it
was applied, so the tree the reader reads next already shows the result. `DoAction` and `GrabFocus`
answer with the ack's `ok` (an element that refused says false, and the reason is logged); a request
with no ack in 5 s answers false and frees the channel. Sequence numbers start past any ack already in
the snapshot, so a stale ack cannot answer a new request.

Setting `CurrentValue` sends `set_value` when the node lists it. A slider or a stepper does not (it
moves by `increment` and `decrement`); the set is logged as refused and **answered without an error**,
because libatspi 2.56 aborts the client on an error reply to `Properties.Set` (the process dies in
`dbus_message_unref(NULL)`), and that client would be Orca.

## Checking it

```sh
love . --spec atspi_model_spec                       # the mapping, the diff, the requests: no bus
love tools/a11y-atspi --probe --program NAME [--press LABEL] [--events SECONDS] [--wait SECONDS]
```

`--probe` is a libatspi client (the library Orca uses, called through the FFI): it walks the
application, prints one JSON line per element (role, name, states, extents, actions, value, text),
runs the default action of the element named LABEL and prints the events that follow.

## Limits

- **Linux only.** UIA (Windows) and NSAccessibility (macOS) would map the same snapshot; not supported.
- **Flat.** Every element is a child of the frame; the snapshot has no parent links (lists, menus,
  dialogs are not containers here). `layer` orders hit-testing only.
- **Window-relative coordinates.** The snapshot does not know where the window is, and on Wayland no
  client may. `--origin` is there for a fixed window (a kiosk); otherwise SCREEN equals WINDOW.
- **The frame is always active**: the snapshot does not say whether the OS window has the keyboard.
  Its size is the extent of its elements, not the window's.
- **Text is read-only and minimal**: whole text, characters and words; no caret, selection, attributes
  or `EditableText`, so a screen reader cannot set a field's text (typing into the focused window still
  works, as it always does). A multi-line field answers "line" with its whole text.
- **No relations** (labelled-by, controller-for), no `Selection`, `Table` or `Collection` interfaces,
  and the libatspi cache is answered empty (each property is read on demand, kept current by events).
- **What the semantic model does not say, the reader does not hear**: a list does not mark its
  selected row; a menubar title offers no action. Those are fixes in the widgets, not in the helper.
- **Untested with Orca speaking.** `--probe` uses libatspi, the library Orca reads through.
