# UI reference

The widget toolkit in `modules/core`: an immediate-mode GUI for LÖVE 11.x with stable widget
identity, one input contract, one focus model, one text-editing model, and a backend seam
narrow enough to reimplement on another host.

Every widget publishes a semantic zone (id, role, label, value) and accepts accessibility
actions, so a screen can be inspected, clicked, typed into and asserted against without
reading pixels. An agent drives the same input path a person uses: see
[`AUTOMATION.md`](AUTOMATION.md) for driving and [`TESTING.md`](TESTING.md) for testing.

It is a library, not a framework. A frame is a function of your state, a widget returns its
value, and the toolkit owns only interaction state.

## A frame

```lua
local Ui = require("modules.core")
local backend = require("modules.core.backend.love")
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")
local field = require("modules.core.field")

local ui = Ui.new({ backend = backend })

function love.draw()
  ui:begin_frame(love.timer.getDelta())

  local t = ui.theme
  local body = widgets.panel(ui, { rect = ui:root(), title = "Account" })
  program.name = field.widget(ui, {
    id = "name", value = program.name,
    rect = rect.new(body.x, body.y, body.w, t.control),
  })
  if widgets.button(ui, {
    id = "save", label = "Save", kind = "primary",
    rect = rect.new(body.x, body.y + 40, 120, t.control),
  }) then
    save(program.name)
  end

  ui:end_frame()
end
```

## The model

**A frame is begin, a pile of widget calls, end.** Widgets draw and return their result. There
is no retained tree, no relayout pass, and no observer graph. What makes that safe is the
strict separation of three kinds of state:

| state | lives in | example |
|---|---|---|
| your data | your tables | the text of a field, the selected row |
| interaction | `ui:state(id)` | caret, anchor, scroll, hover fade, drag origin |
| the frame | `ui.zones` | every rectangle that was drawn this frame |

**An id is identity.** `id = "name"` is the same field across frames, across screens, and
across a window resize. State for an id is retired after 600 frames without a zone, so a
dialog that closes does not leak its caret forever.

**Input resolves against the previous frame.** `begin_frame` takes the events that arrived
since the last frame and hit-tests them against the zones that were last drawn. A click
therefore lands on what the person saw, never on a layout that is about to replace it. This
is the single rule that makes immediate mode honest.

**A layer is z-order and input capture, not a second renderer.** Dialogs, menus, context
menus and toasts are all layers: they draw last, a capturing layer owns the pointer, and the
top layer with `keyboard` owns focus traversal. `ui:defer(fn)` exists for the one structural
problem immediate mode has: a menubar is drawn at the top of the frame but its dropdown must
paint over the body drawn after it.

## API, in one screen

```lua
ui = Ui.new{ backend=, theme=, width=, height=, platform=, scale=, scaling= }
ui:begin_frame(dt)
ui:end_frame()

ui:root() -> rect                 -- the whole window
ui:px(12) -> number               -- a design size at ui.scale, rounded like the theme's tokens
ui:set_scale(1.5) -> changed      -- rebuild ui.theme (fonts, spacing) at a scale; no-op if equal
ui:scale_to{ width=1280, height=720, min=0.8, max=2.2, user=1, dpi=false, step=0.05 }
                                  -- follow the window; re-checked each begin_frame, rebuilt
                                  -- only on change; ui:scale_to(nil) stops following
ui:rescale() -> changed           -- apply the scale_to spec to the current size now
ui:state(id) -> table             -- persistent, per-widget
ui:forget(id)
ui:animate(key, target, speed)    -- dt-only easing, deterministic

ui:zone{ id=, rect=, focusable=, draggable=, scrollable=, role=, label=, cursor= }
ui:zone{ focus_target = "list-id" }   -- click a row, focus the list
ui:zone{ touch_pan = true }           -- draggable for a mouse, but a finger pans the view it is in
ui:zone{ gestures = true }            -- its fingers go to ui:zone_touches(id) (a map, a canvas)
ui:zone{ pannable = true, zoomable = true }   -- a view onto something bigger: ui:pan / ui:zoom
ui:pan(id, { mouse = 3 }) -> dx, dy   -- this frame's drag (finger, or that mouse button), with fling
ui:zoom(id) -> scale, fx, fy          -- this frame's pinch on a zoomable zone (1, nil without one)
scroll.pan_zone(ui, { id, rect, content, offset }) -> offset   -- a popup taller than the window
ui:zone{ context = true }             -- a long press is a right click even if nobody asked
ui:zone{ hold = false }               -- no long-press handling (a repeating key)
ui:zone{ keep_focus = true }          -- pressing it does not move focus (an on-screen key)

ui:is_hovered(id)  ui:is_pressed(id)  ui:is_active(id)  ui:is_dragging(id)
ui:clicked(id)     ui:released(id)    ui:right_clicked(id)   -- right_clicked: on the press
ui:clicked(id, button)  ui:released(id, button)              -- 1 left (default), 2 right, 3 middle;
ui:is_active(id, button)  ui:is_dragging(id, button)         -- 2 and 3 track any zone they press,
ui:drag_delta(button) -> dx, dy                              -- with a drag delta while held
ui:clicks() -> 1|2|3                -- this click's count, for word/double-click
ui:pointer_at()  ui:press_point()  ui:drag_delta()  ui:wheel_delta(id)
ui:wants_pointer(x, y) -> wants, zone_id   -- over a zone, or a capturing layer is open
ui:unclaimed_pointer() -> { events }       -- this frame's presses/releases/wheel the UI did not take
ui:mods() -> {ctrl,shift,alt,cmd}   ui:mod_down(name)
ui:set_cursor("hand"|"ibeam"|"resize-h"|"resize-v")

ui:take_key("enter")                 -- consume one; returns the event or nil
ui:take_key("mod+s")                 -- a binding: `mod` is cmd on macOS, ctrl elsewhere
ui:take_text() -> string|nil
ui:shortcut("mod+s", fn)             -- global; only fires if no widget claimed it

ui:focus_on(id)  ui:is_focused(id)  ui:focus_next(+-1)  ui:focus
ui:has_keyboard(id)                  -- focused AND not behind a layer that owns the keyboard;
                                     -- ask this, not is_focused, before taking keys or text
ui:keyboard_here()                   -- the same question for the code drawing right now
ui:begin_layer{ id=, rect=, capture=, modal=, keyboard=, dismiss=fn }
ui:end_layer()  ui:top_layer()  ui:layer_open(id)
ui:defer(fn)
ui:cached(id, { rect=, key=, max_age=, pad=, enabled= }, fn, ...)
                                     -- draw fn from a canvas while key holds; fn is skipped and
                                     -- its zones re-registered (PERFORMANCE.md, "Canvases")
ui:invalidate_cache(id?)  ui:cache_stats()   -- redraw on the next quiet frame; hits, bytes, why
ui:clipboard_get()  ui:clipboard_set(text)
ui:snapshot() -> zones, layers, focus, pointer   -- tests assert on this
ui:semantics() -> role/label/value/focused/disabled, for a11y and UI tests

ui:begin_drag(payload, { label = "row 3" })      -- carried by the pointer, with a ghost
ui:is_dragging_payload()  ui:drag_payload()  ui:cancel_drag()
ui:dropped_on(id) -> payload|nil                 -- called by an accepting target
ui:zone{ accepts_files = true }                  -- files dropped on the window from outside land here
ui:files_dropped(id) -> { {path, directory} }|nil -- this frame's OS drops on that zone, in one list
ui:unclaimed_files() -> { {path, directory, x, y} }  -- drops no zone accepted (none under a modal)
ui:ime_preedit() -> { text, start, length }      -- composition, not yet a value
ui:ime_rect(x, y, w, h)                          -- where the candidate window belongs
ui:is_touch()                                    -- a finger is driving the pointer
ui:held(id)  ui:holding(id)                      -- a finger held id still (no context action):
                                                 -- the touch tooltip signal; see TOUCH.md
ui:unclaimed_touches() -> { events }             -- fingers on the world, for modules.core.gesture
ui:zone_touches(id) -> { events }                -- fingers on a `gestures = true` zone
ui:wants_text_input() -> id|nil                  -- a finger tapped this field: it wants a keyboard
ui:hide_keyboard()  ui:system_keyboard()         -- stop asking; is the platform's keyboard up
ui:keyboard_cover() -> rect|nil                  -- what an on-screen keyboard covers
ui:action(id, "press")                           -- inbound accessibility action
```

### The pointer and the world under the UI

A program draws its world under the UI and needs to know which pointer events are its own.
`ui:wants_pointer(x, y)` answers for a point: true over any zone, and anywhere while a
capturing layer (dialog, open menu) is up. It reads the frame on screen, so it is right in a
host callback between frames as well as inside one.

`ui:unclaimed_pointer()` is the event route: the `pointer_down`, `pointer_up`, `wheel` and
`pointer_cancel` events of this frame that the UI did not take, as
`{ type, x, y, button, dx, dy, mods, clicks }`. A press decides its owner and its release
follows it: a press on a button never releases into the world, a press on the world released
over a panel still ends in the world, and the click that dismisses a menu goes to neither.
Focus loss with a world press held sends `pointer_cancel`.

**Files from outside.** LÖVE's `filedropped` and `directorydropped` reach the Ui through the
host adapter (`desktop:handlers()`, `view.bind_input`) as `file_drop` events carrying the OS path
as a string, at the pointer's position (a drop has none of its own). A drop goes to the topmost
zone under that point with `accepts_files = true`, as the wheel goes to the topmost scrollable
one; a capturing layer refuses a drop on what is beneath it. Read it while drawing the zone with
`ui:files_dropped(id)`; drops nobody accepted are in `ui:unclaimed_files()`. A drop target with a
`role` is in the semantics as `accepts_files = true`, and `bot:drop_files(selector, paths)` drops
on it as the agent (`paths` are strings, or `{ path =, directory = true }`).

**What blocks.** Every zone blocks; space with no zone does not. `widgets.panel` registers no
zone, so a HUD panel's background lets clicks through. To make a backdrop block, register a
zone for it before its children: `ui:zone{ id = "hud:backdrop", rect = r }`.

`modules.core.marquee` turns those events into a drag-select rect; see `GAME_INPUT.md`.

### Focus and keys

`tab` / `shift+tab` traverse focusable zones in draw order, restricted to the top capturing
layer. Clicking a focusable zone focuses it; clicking empty space blurs. `enter`/`space` on a
focused button activates it, but a focused field consumes printable keys first -- which is why
a global `q` shortcut cannot fire in the middle of a word. Escape belongs to the top layer
before it belongs to any widget: a dialog always closes before a field ever sees the key.

Keys are consumed in draw order, and anything left over at `end_frame` is matched against
`ui:shortcut` bindings. The order is the whole policy.

## Widgets

| module | widgets |
|---|---|
| `widgets` | panel, label, heading, rule, badge, button (default/primary/ghost/danger), checkbox, toggle, radio, slider, progress (a `progressbar` zone when given an id), activity, tabs, splitter, empty |
| `field` | single-line, password, readonly, multi-line; wrapping, caret, selection, word motion, undo/redo, copy/paste, horizontal + vertical scroll |
| `list` | scrollable list with typeahead, keyboard nav, double-click activate, multi-select (ctrl/shift), expandable row detail; table with resizable columns, sort requests, frozen columns and horizontal scrolling |
| `tree` | flattened outline with expansion state, keyboard left/right, indentation, badges, virtualised rows |
| `select` | combo box with a capturing popup, keyboard choice, escape dismissal |
| `spinner` | numeric stepper with step snapping, clamping, keyboard |
| `menu` | menubar + dropdowns + submenus + context menus; checked/disabled items, accelerators, Alt mnemonics, keyboard navigation |
| `dialog` | modal with fields, validation, default button, escape/outside dismissal; toasts; both fade in and out |
| `tooltip` | hover delay, deferred draw, never takes input; wraps at `max_width`, rich `spans`, flips to stay on screen, fades |
| `feed` | a log: newest at the bottom, follows it unless scrolled up, timestamps, fade by age, clickable entries |
| `transition` | dt-driven enter/exit progress, faded and slid painting, record/replay for an exit with no zones |
| `cache` | `ui:cached`: a region drawn from a canvas while its key holds, zones re-registered, redrawn while touched or animating |
| `image` | host-decoded pictures, contain/cover/stretch, placeholder fallback |
| `icons` | sixteen vector icons and an icon button, no font glyphs required |
| `scroll` | the scroll state and viewport behind lists and panes; wheel, thumb drag, keyboard |
| `textlayout` | visual lines for wrapped fields: caret offsets, goal columns, line bounds |
| `dragdrop` | payloads, the ghost under the pointer, and drop resolution |
| `automation` / `drive` / `json` | semantic selectors, deterministic frames, menus by label, screenshots, the plan runner |
| `host` | what every program calls first: log, crash handler, flags, exit funnel and deadline; the plan runner and one-shot screenshot |
| `crash` / `log` | an error exits 70 with its message instead of waiting for a click; a JSONL log that never throws |
| `remote` / `shots` | driving a window in another process; optional automatic screenshots (none, one, a set, all) |
| `fileio` | atomic write, queue claim, append: the file IPC the bridge and `procwindow` share |
| `view` / `session` | flags every view shares and the LÖVE callbacks; an optional Linux UNIX-socket client for external hosts |
| `a11y` | JSON snapshot out / JSON action lines in, with per-request acknowledgements, for another process or an OS accessibility adapter |
| `desktop` | application shell: menubar, toolbar, sidebar, status, dialogs, toasts, handlers |
| `filedialog` | in-window open/save/folder browser on a host directory listing, or a native dialog when the host has one |
| `dock` | resizable split tree: nested panes, pixel minimums, path-stable gutters |
| `propertygrid` | labelled text/number/bool/choice/readonly rows with sections, descriptions and scrolling |
| `tabbar` | closable, reorderable, overflowing editor tabs |
| `datepicker` | ISO date field with a calendar popup, min/max, keyboard, pure Gregorian maths |
| `colorpicker` | swatch + saturation/value square + hue bar + hex, pure HSV conversion |
| `rich` | span-list text with wrapping across styles, underlines and link zones |
| `bidi` / `bidilayout` | bidi run splitter and one-line visual layout with caret mapping and bracket mirroring |
| `shaping` | Arabic contextual forms and the lam-alef ligature (presentation forms) |
| `windows` | in-window floating windows: title drag, resize grip, raise, close, independent layers |
| `syntax` | optional line-local highlighting: a registry of `lua`, `c`, `toml`, `json`, `sh`, `markdown` |
| `procwindow` | a second LÖVE process: command builder, child args, state/action files, and a lease + parent gate for soft modality |
| `touch` / `actions` / `keyboard` / `keys` | touch synthesis, accessible actions, shared key policy, the key queue |
| `osk` / `gesture` | the built-in on-screen keyboard; touch gestures (pinch, pan, swipe) for a canvas or the world |
| `state` / `focus` / `clipboard` / `inspect` | the small services the core delegates to |

All of them follow the same shape: pass a rect and your value, get the new value and a flag.

```lua
local value, changed = widgets.checkbox(ui, {
  id = "strict", rect = r, value = program.strict, label = "Strict mode",
})
local text, changed, submitted = field.widget(ui, {
  id = "name", rect = r, value = program.name, placeholder = "type here",
})
-- A chat box: Enter sends, Shift+Enter breaks the line. Without `submit`, a multiline
-- field never submits and both keys insert a newline.
local draft, _, send = field.widget(ui, {
  id = "draft", rect = r, value = program.draft, multiline = true, wrap = true, submit = "enter",
})
local selected, activated = list.widget(ui, {
  id = "rows", rect = r, items = rows, selected = program.selected, row_height = 26,
})
```

**Sizing to content.** A button pads its label by `theme.space.md` on each side and
ellipsizes what does not fit, so a rect as wide as the text draws `E...` for "Edit". Ask
the widget instead: `widgets.button_width(ui, label)` (and `widgets.badge_size(ui, text)`
for a chip, `widgets.radio_height(ui, count)` for a radio group). A list row with something on its right reserves it the same way, and its label
is cut to what is left rather than drawn under the chip:

```lua
list.widget(ui, {
  id = "models", rect = r, items = models,
  trailing_width = function(item) return item.tag and widgets.badge_size(ui, item.tag) or 0 end,
  trailing = function(item, strip) widgets.badge(ui, { rect = strip, text = item.tag }) end,
})
```

## Feeds, tooltips and transitions

**A feed** is a log the program appends to: a comms log, a chat, build output. The entries are
the program's; the feed keeps only its scroll position.

```lua
local feed = require("modules.core.feed")

program.log[#program.log + 1] = { id = serial, text = "Bravo: LZ is hot", color = t.color.bad, time = now }
local clicked = feed.widget(ui, {
  id = "comms", rect = r, entries = program.log, now = now,   -- now: the program's clock, not os.time
  timestamps = true,                                      -- entry.stamp, or format_time(entry.time)
  fade_after = 12, fade_over = 20, fade_floor = 0.6,      -- floor 0: an entry fades out and is gone
  clickable = true,                                       -- entries with an id are rows: "comms:<id>"
})
if clicked then focus_on_ping(clicked) end
```

It follows the newest entry until the person scrolls up, stays put while they read, and
follows again once they are back at the bottom. Content shorter than the view sits at the
bottom of it and does not scroll. Its zone has role `log`; an entry with an id is a `row`
(clickable) or a `text` zone (not), labelled with its text.

**A tooltip** wraps at `max_width` (default 320 logical px) and at `\n`, takes `spans`
(a `rich` span list) instead of `text`, flips to the other side of the pointer near an edge,
and, when shown for keyboard focus, sits under its control (above it at the bottom of the
window). On touch, a finger held on the control shows it at once and it stays 1.5 s after
the lift; a resting finger and focus from a tap do not show it. `tooltip.box(ui, id)` is
where it was drawn.

**Transitions.** Dialogs and toasts fade and slide in; dialogs, toasts and tooltips fade out.
The progress is a function of `dt` (`transition.step`), so a headless run sees the same
frames every time. A control that is arriving is already where it will settle, so a click
during the entrance lands on it. Something that is leaving is a picture of itself: no layer,
no zones, nothing that takes a click or a key. To turn transitions off:

```lua
ui.reduced_motion = true                 -- every transition is instant (an accessibility setting)
ui.theme.transition = 0                  -- the same, as a theme value; or seconds, e.g. 0.2
dialog.open(ui, "rename", { ..., transition = false })      -- one dialog; also `duration = s`
dialog.toast(ui, { id = "saved", text = "Saved", transition = false })
tooltip.widget(ui, { id = "save", text = "...", transition = false })
```

A custom overlay uses the same pieces: `p = transition.step(ui, state, open)`, then
`transition.paint(ui, p, { slide = t.space.sm }, draw)`; to draw an exit of something
made of controls, `ops = transition.record(ui, draw)` while it is open and
`transition.replay(ui, ops, p)` once it has closed.

## Writing your own control

A control is a function: `(ui, o) -> value, changed`. It reads input that was resolved
against the *last* frame's zones, draws, registers the zones that the *next* frame's input
will be resolved against, and returns the value. It owns nothing the program owns. The pattern,
in order:

1. **Input first.** `ui:clicked(id)`, `ui:is_hovered(id)`, `ui:is_pressed(id)` and
   `ui:is_active(id)` answer for the zone registered under `id` last frame. Take keys only
   when `ui:has_keyboard(id)`, with `ui:take_key(name)`, so a key the control did not want
   is left for a shortcut.
2. **Draw** with theme colours and spacing (`ui.theme.color`, `ui.theme.space`) through
   `widgets.fill`, `widgets.stroke`, `text.draw` or `ui.backend`. Smooth a hover with
   `ui:animate(key, target, speed)`: it runs on `dt` and asks for frames until it settles.
3. **Zones.** `ui:zone{ id, rect, role, label, value, focusable, focus_target, cursor }`. The
   role says what it is and which actions automation and a screen reader may perform
   (`button`: press; `slider`/`spinbutton`: increment, decrement; `textbox`: set_value; or
   pass `actions` and `on_set`). Zones registered later win the hit test, so a container's
   zone goes first and its parts after it. A part that should not take focus itself names its
   owner with `focus_target`.
4. **Return** the new value and whether it changed. The program stores it.

A segmented meter, five segments, click one to set the value, arrows to step it. This block
is loaded and run by `modules/core/spec/custom_control_spec.lua`, so it is known to work:

<!-- example: custom-control -->
```lua
local rect = require("modules.core.rect")
local widgets = require("modules.core.widgets")

local meter = {}

--- `count` segments, `value` of them lit. Returns value, changed.
function meter.widget(ui, o)
  local t = ui.theme
  local id, r = o.id, o.rect
  local count = o.count or 5
  local label = o.label or "meter"
  local start = math.max(0, math.min(count, o.value or 0))
  local value = start

  -- 1. Input, resolved against the zones drawn last frame.
  if ui:has_keyboard(id) then
    if ui:take_key("right") or ui:take_key("up") then value = math.min(count, value + 1) end
    if ui:take_key("left") or ui:take_key("down") then value = math.max(0, value - 1) end
  end
  for index = 1, count do
    if ui:clicked(id .. ":" .. index) then
      value = (value == index) and index - 1 or index   -- the top lit segment turns itself off
    end
  end

  -- 3a. The control's own zone first: it owns focus and carries the value.
  ui:zone({ id = id, rect = r, focusable = true, role = "slider", label = label,
    value = value, cursor = "hand" })

  -- 2 and 3b. Each segment, drawn, then its zone (registered after, so it wins the hit test).
  local gap = t.space.xs
  local w = (r.w - gap * (count - 1)) / count
  for index = 1, count do
    local part = id .. ":" .. index
    local seg = rect.new(r.x + (index - 1) * (w + gap), r.y, w, r.h)
    local hover = ui:animate("hover:" .. part, ui:is_hovered(part) and 1 or 0, 18)
    local color = index <= value and t.color.accent or t.alpha(t.color.accent, 0.15 + 0.25 * hover)
    widgets.fill(ui, seg, color, t.radius_sm)
    ui:zone({ id = part, rect = seg, role = "button", label = label .. " " .. index,
      focus_target = id, cursor = "hand" })
  end
  if ui:is_focused(id) then
    widgets.stroke(ui, rect.inset(r, -2), t.alpha(t.color.accent, 0.9), t.radius_sm + 2)
  end

  -- 4. The value goes back to the program; a step that clamped is not a change.
  return value, value ~= start
end

return meter
```

Its spec drives it the way a person and an agent do, headlessly, and presses everything:

```lua
local Testkit = require("modules.core.dev.testkit")

local screen = Testkit.screen(function(ui, program)
  program.level = meter.widget(ui, { id = "power", rect = rect.new(20, 20, 200, 24),
    value = program.level, label = "Power" })
end, { program = { level = 2 } })
screen.frame()
screen.bot:click("#power:4")
t.eq(screen.program.level, 4)
screen.bot:action("#power", "decrement")
screen.frame()
t.eq(screen.program.level, 3)
t.ok(screen.bot:check("#power", { role = "slider", value = 3 }))
local result = Testkit.exercise(screen)
t.ok(result.ok, result.message)
```

## Line numbers and syntax, optional

A multiline field can carry a source-line gutter and a highlighter. Both are opt-in, so a
settings form does not grow an editor by accident:

```lua
local syntax = require("modules.core.syntax")

field.widget(ui, {
  id = "editor", rect = r, value = text, multiline = true, wrap = false,
  gutter = true,
  highlight = syntax.for_path(path),   -- nil for .txt and unknown extensions
})
```

- **Line numbers are source lines**, not visual lines: with wrap on, a wrapped paragraph gets one
  number, on its first visual line. The gutter narrows the text rect and the click mapping by the
  same width.
- **Highlighting is line-local.** A highlighter is `(line_text, line_number) -> spans`, where a
  span is `{ from, to, kind }` in codepoints. Anything uncovered is plain. Block comments that
  cross lines are a known limit.
- **The language comes from the extension.** `syntax.for_path` returns a function for `lua`, `c`,
  `toml`, `json`, `sh` and `markdown`; **`.txt`, no extension and unknown extensions return nil**,
  which is the point. A program can `syntax.register(name, spec)` or pass its own function.
- **Colours are roles, not hex.** The field maps `keyword`, `type`, `string`, `number`, `comment`,
  `literal`, `heading`, `link`, `preproc`, `variable` and `quote` to theme colours; a program can pass
  `highlight_colors` to override them.

`programs/notepad` turns both on and adds View toggles; `--file path` opens a document on
start-up.

## Text is codepoints, bidi, and shaped

**Codepoints, not bytes.** Every caret, anchor and selection is a codepoint index. Backspace
removes a whole emoji, ctrl+arrow stops at whole words, and `text.ellipsize` never cuts a UTF-8
sequence in half. Combining marks are skipped as a cluster, so a
caret never sits between `e` and its accent. Lua 5.1 and LuaJIT have no `utf8` library (LÖVE
bundles one, but the core does not depend on its host), so `utf8x` is a small decoder included
here.

**Bidi.** A line is split into logical runs, ordered visually for its base direction, and drawn
run by run. A logical caret maps to a visual x (and back), so a field puts its caret on the
right edge at the start of Arabic text. Latins inside an RTL paragraph keep their order.

**Shaping.** Arabic letters are mapped to their contextual presentation forms before the run
is reversed for display: initial, medial, final and isolated, plus the mandatory lam-alef
ligature. Persian letters are included. A host with HarfBuzz should let the font do this and
skip `shaping.lua`; the seam is one function.

**Fonts.** LÖVE 11.5's FreeType-backed `Font` is the rasterizer and exposes `hasGlyphs`,
`setFallbacks`, `getKerning`, ascent/descent and line metrics. The theme installs a fallback
chain (`theme.fallback_candidates`) before any text is measured, so a primary face without
Thai, Devanagari, Hebrew, Arabic or CJK coverage asks the next face instead of drawing tofu.
Bitmap-only faces such as colour emoji are skipped when they cannot load at a text size. This
is fallback, not shaping: LÖVE still has no GSUB/GPOS.

Labels, headings and paragraphs default to right alignment when their base direction is RTL;
mixed LTR-base text stays left aligned. Fields right-align an RTL value, map clicks to the
logical caret, and follow the *visual* arrow direction (Left moves to the next logical
character in an RTL line). Brackets mirror in RTL runs. `text.caret_at_ltr` exists for
wrapping, which must measure logical prefixes.

**Over a busy scene.** Text drawn over terrain or a video needs no plate if it carries its own
edge. `text.draw`, `text.paragraph` and `widgets.label` take two options, off by default:

```lua
widgets.label(ui, { rect = r, text = "LZ Bravo", shadow = true })              -- one copy, +1,+1
widgets.label(ui, { rect = r, text = "Squad 3", outline = true, clip = false }) -- eight copies
text.draw(backend, s, x, y, { font = f, color = c,
  shadow = { dx = 1, dy = 1, color = { 0, 0, 0, 0.85 } },
  outline = { width = 1, color = { 0, 0, 0, 0.9 } } })
```

Both are offset copies printed before the text, flagged as decoration so the debug hook's
painted-text list does not count them, and they fade with the text's alpha. A shadow costs little
CPU over plain text; an outline (eight copies) can more than double the cost of submitting many
labels. Use a shadow for many labels and an outline for a few.
A label clips to its rect, which trims an outline's outer pixel at the left and top edge; pass
`clip = false` where that matters.

## Theme

`theme.build{ backend = backend, palette = "dark", scale = 1, font = path }` (any theme id from
`theme.list()`, or a palette table) returns
the table widgets read: `color`, `font`, `space`, `radius`, `row`, `control`, `alpha`, `mix`.
`theme.font_candidates` picks the primary face; `theme.fallback_candidates` is the script
fallback chain passed to `Font:setFallbacks`.
A light theme, a high-DPI theme or a program-branded theme is a new table, not an options screen.
`density = "touch"` raises `row` and `control` to 44 px (at scale 1), widens `gutter` and the
touch hit slop; `target` (44) and `touch_slop` are always there to size a finger target with.
`theme.rescale(built, backend, scale)` builds the same theme at another scale (a field the program
set that the build does not produce, such as `transition`, carries over: `theme.carry(old, new)`), and
`theme.fit_scale(spec, w, h, dpi)` is the pure arithmetic behind `ui:scale_to`:
`clamp(min(w / spec.width, h / spec.height), spec.min, spec.max) * spec.user`, times `dpi`
when `spec.dpi` is true, rounded to `spec.step` (0.05 by default, so a drag-resize rebuilds the
fonts a few times rather than every pixel). Every size the theme derives is a whole pixel.

**DPI is off by default.** LÖVE 11 with `usedpiscale` (the default) already reports sizes and
pointer positions in DPI-scaled units and rasterises fonts at the display's density, so a
`highdpi = true` window is sharp at scale 1 and multiplying by `backend.dpi()` would draw
everything twice as large. Pass `dpi = true` in a scaling spec only for a host whose units are
device pixels (`usedpiscale = false`, or a port whose backend says so). Without a `scaling`
spec, nothing reads the DPI and an existing program looks exactly as it did.

## Themes

Six themes are built in, each one data file in `modules/core/themes/`:

| id | name | look |
|---|---|---|
| `dark` | Dark | cool slate, mint accent (the default) |
| `light` | Light | cool white, deep green accent |
| `midnight` | Midnight | deep navy, electric-blue accent |
| `ember` | Ember | warm charcoal, amber accent |
| `paper` | Paper | warm cream, ink-blue accent |
| `contrast` | High Contrast | near-black, white text, yellow accent; body text at 7:1 (WCAG AAA) |

**Picking one.** `theme.list()` returns `{ { id, name, kind }... }`, the built-ins first in that
order, then a program's own in the order they were registered; a menu of themes is that list
(the gallery's File > Theme is). Build with the id: `theme.build{ backend = b, palette = "ember" }`,
or `Ui.new{ palette = "ember" }`. `theme.palettes[id]` is the palette table itself;
`love . --demo <id>` shows the gallery in any theme.

**Defining one.** A theme file returns a plain table: a display `name`, a `kind` (`"dark"` or
`"light"`) and colours as strings, `"rrggbb"` or `"rrggbb@alpha"` (alpha 0..1). Only `bg`, `ink`
and `accent` are required; everything else is derived from them:

```lua
-- my_program/themes/forest.lua
return { name = "Forest", kind = "dark", bg = "0f1a14", ink = "e4f0e8", accent = "4ade80" }
```

The surfaces (`sunk`, `panel`, `panel2`, `raised`, `hover`, `press`, `line`, `line_strong`) are
`bg` with its lightness stepped; `ink_dim`, `mute` and `faint` are `ink` mixed toward `bg`;
`accent_ink` is a near-black (dark kind) or white (light kind); `ok`, `warn`, `bad`, `info` and
`violet` are fixed hues toned for the kind; `sel` is the accent at 30% or 22%. Then every pair in
`theme.text_pairs` is held to WCAG AA: a text colour under 4.5:1 is moved by lightness until it
reaches 4.6, or, when it cannot (white text on a pale accent), the surface moves instead.
`need = 7` holds the theme to AAA instead.

Any key given in the file wins over the derived one, so a hand-tuned theme gives every key (the
built-ins do; `modules/core/themes/dark.lua` lists all 23):

```lua
return {
  name = "Ember", kind = "dark",
  sunk = "110e0c", bg = "171311", panel = "1e1916", panel2 = "241e1a", raised = "2b241f",
  hover = "29221d", press = "362d27", line = "3a302a", line_strong = "564840",
  ink = "f4ebe0", ink_dim = "d8c9b7", mute = "b3a290", faint = "9f8f7f",
  accent = "f2a33a", accent_ink = "1f1305",
  ok = "a6d36f", warn = "f0cf5b", bad = "f47e66", info = "86b9df", violet = "d1a3e0",
  sel = "f2a33a@0.28", shadow = "000000@0.55", overlay = "0b0806@0.62",
}
```

**Registering.** `theme.register_dir("my_program/themes")` registers every `*.lua` file in the
folder (the file name is the id), in id order, and returns the ids and a message listing any file
refused (nil when none was): a bad colour string, a missing seed, an unknown key or a `require`
names the file and the field, and the other files still load. A new file is a new theme, nothing
else to edit. Outside LÖVE pass a filesystem: `theme.register_dir(dir, Fs.memory{...})`.
`theme.register(id, spec)` registers one table (again with the same id replaces it in place),
`theme.unregister(id)` forgets one, and `theme.define(spec)` returns the derived palette (and notes
on what was moved to pass) without registering it. `theme.check_contrast(id)` reports a theme's
pairs with the worst one; `modules/core/spec/contrast_spec.lua` checks every registered theme.

## Layout helpers

`modules.core.rect` is all the layout there is: pure functions that return new rects.

```lua
rect.inset(r, l, t, r, b)  rect.split_x(r, size, gap)  rect.split_y(r, size, gap)
rect.rows(r, count, height, gap)  rect.cols(r, specs, gap)  rect.align(r, w, h, ax, ay)
rect.clamp_inside(r, bounds)
rect.grow_to(r, size, bounds)  -- a hit area at least size either way, centred on r, kept in bounds
rect.anchor(r, w, h, "top_left"|"top"|"top_right"|"left"|"center"|"right"
                     |"bottom_left"|"bottom"|"bottom_right", mx, my) -> rect
                         -- margins from the edges it touches; origin floored
rect.stack(r, { {w, h}, ... }, "down"|"up"|"right"|"left", gap, align) -> { rect, ... }
                         -- from that edge of r; align 0..1 across the other axis
```

### A HUD that scales

Design at one resolution, and let the window and the player's setting scale it. Panels are
anchored to the screen, not threaded through a running `y`:

```lua
local ui = Ui.new({ backend = backend })

function love.draw()
  ui:scale_to({ width = 1280, height = 720, min = 0.8, max = 2.2, user = settings.ui_scale })
  ui:begin_frame(love.timer.getDelta())
  local t, px = ui.theme, function(v) return ui:px(v) end
  local screen = rect.inset(ui:root(), px(12))            -- the safe area

  local minimap = rect.anchor(screen, px(200), px(200), "top_right")
  widgets.panel(ui, { rect = minimap, title = "Map" })

  local side = rect.stack(rect.inset(screen, 0, px(212), 0, 0),
    { { px(240), px(90) }, { px(240), px(140) } }, "down", t.space.sm, 1)
  widgets.panel(ui, { rect = side[1], title = "Selection" })
  widgets.panel(ui, { rect = side[2], title = "Orders" })

  local bar = rect.anchor(screen, px(480), t.control, "bottom")
  if widgets.button(ui, { id = "end-turn", label = "End turn",
    rect = rect.anchor(bar, widgets.button_width(ui, "End turn"), t.control, "right") }) then
    end_turn()
  end
  ui:end_frame()
end
```

`ui:scale_to` is cheap to call every frame: it rebuilds `ui.theme` only when the computed scale
changes. Read `ui.theme` inside the frame rather than keeping a copy, since a rescale replaces it.

## Only update on change

Immediate mode describes how a frame is built, not how often. A client should draw when
something changed and idle otherwise; LÖVE's default `love.run` draws every vsync forever.
`modules.core.loop` replaces it with an event loop:

```lua
local loop = require("modules.core.loop")

function love.run()
  love.load()                        -- the default run calls this; a replacement must
  return function()
    return loop.run({
      frame = function(_, now, dt) love.update(dt); love.draw() end,
      needs_frame = function(_, now) return desktop:needs_frame(now) end,
      clear_color = desktop.theme.color.bg,
    })
  end
end
```

It pumps input, waits for I/O or the next deadline, and draws only when `dirty` or
`needs_frame` says so. The wake cap is 16ms (input latency); a clean frame costs a pump and a
sleep, not a draw and a present. `AI_WRIGHT_LOOP_DEBUG=1` prints one line per draw, so idling can be
checked: the notepad idles at a handful of draws per second (the caret),
not sixty.

The contract is small:

- **any input event draws**; **any byte read in `drain` draws** — a stale screen has no symptom;
- `ui:invalidate()` for a state change the toolkit cannot see (a socket message, a job done);
- `ui:request_frame(seconds)` for a caret blink, a toast expiry, a value still animating — the
  three things only a widget knows a deadline for;
- `ui:continuous(reason, fps?)` for an element that must redraw every frame (video, a live canvas, a
  busy spinner). It is **opt-in** and **ends by itself** the frame the element stops asking, so an idle
  window still draws nothing. `Desktop.new({continuous = true})` does it for a whole program. Why a window is awake is in
  `ui:awake_reasons()`, the log (`redraw`, debug level) and the accessibility snapshot's `awake` field;
- `wait(ms)` uses `poll(2)` when there is a socket, so the sleep and the wake are one syscall;
- **`dt` is seconds since the last draw**, not 1/60; views take `now`, not a frame rate.

Do not poll in `draw`, and do not re-measure what did not change: `text.wrap` is already cached
per font, width and string, and that cache is what keeps an idle window cheap. `programs/notepad` and `programs/starter` use this loop; the caret deadline comes from
`ui:request_frame`, and a socket wake is the program's `wait(ms)`.

## Touch, keyboard, accessibility

Touch is not a second widget path. The core turns the first finger into the pointer a mouse
would produce: a tap is a press+release, a drag is a press that moved, a held finger is a
context click, and a moving finger over a scroll view pans it instead of reordering a row.
Mouse events the host emulates from a touch are suppressed for 350ms so one finger is never
two clicks. Widgets can ask `ui:is_touch()` when the distinction matters. A finger drags a
draggable zone (slider, thumb, splitter, title bar) wherever it is; it pans a scroll view only
from a zone that does not drag (or says `touch_pan`), and a flick coasts. A tap may land a few
pixels off a small control (`theme.touch_slop`). Gestures for the world, the on-screen keyboard,
touch density and testing are in [`TOUCH.md`](TOUCH.md).

Keyboard policy is shared (`keyboard.lua`): Tab reaches every focusable control, Enter/Space
activates, arrows adjust, Enter/Space/Down opens a popup, F10 reaches the menubar. A focused
control shows its tooltip too, because a keyboard user cannot hover.

Inbound accessibility actions are `ui:action(id, action, value)`:

```lua
ui:action("save", "press")                  -- a tap at the control's centre
ui:action("name", "set_value", "Ada")       -- text, through the field
ui:action("workers", "increment")           -- arrows, through the widget
ui:action("mode", "focus")
```

Every semantic node advertises what it accepts (`actions`), so a screen reader or an agent
knows without guessing. The events are queued, so the next frame reacts exactly as if a person
had acted.

## UI that follows the world

A name over a unit, a health bar, an objective marker: screen-space UI anchored to a point
in the world, at a constant pixel size whatever the zoom. `modules.core.anchors` works out
where each one goes; the program draws it. It takes a camera (`camera.lua` or `camera3d.lua`,
anything with `to_screen`), a `project(item)` function, or points already on screen.

```lua
local Anchors = require("modules.core.anchors")
local anchors = Anchors.new()                     -- once; its result tables are reused

-- in love.draw, after the world
local font = love.graphics.getFont()
local items = {}
for i, unit in ipairs(units) do
  local w = font:getWidth(unit.name) + 8
  items[i] = { id = unit.id, x = unit.x, y = unit.y, w = w, h = font:getHeight() + 4,
               oy = -font:getHeight() - 20, priority = unit.selected and 1 or 0 }
end
local placed = anchors:place(items, {
  camera = camera, screen = { x = 0, y = 0, w = W, h = H },
  safe = hud.safe_rect, obstructions = { hud.minimap_rect, hud.orders_rect },
})
for _, p in ipairs(placed) do
  if not p.crowded then
    if p.edge then                                -- off screen, behind the eye, or under a panel
      love.graphics.push(); love.graphics.translate(p.x, p.y); love.graphics.rotate(p.angle)
      love.graphics.polygon("fill", 0, 0, -10, -6, -10, 6)   -- an arrow whose tip is on the border
      love.graphics.pop()
    end
    love.graphics.print(units_by_id[p.id].name, p.bx + 4, p.by + 2)
  end
end
```

- `state` is `"onscreen"`, `"offscreen"`, `"behind"` (3D, behind the eye) or `"covered"`
  (the point is under an obstruction); `edge` is true for the last three.
- On screen, `x, y` is the projected point and `bx, by, w, h` the box. Off it, `x, y` is
  where the ray from the safe rect's centre toward the target crosses the safe rect's
  border, `side` is the edge, `dx, dy` and `angle` the direction, and the box sits flush
  inside that edge (`edge_w, edge_h` give it its own size).
- Higher `priority` is placed first and keeps its spot; ties go by id, then input order, so
  the same input gives the same frame. A box on screen tries its row, one down, one up, two
  down, two up (`rows`); an edge box slides along its edge. Boxes also keep off the
  obstructions. One that fits nowhere is `crowded`: hide it, or draw it anyway.
- The cost is quadratic in the boxes that collide: tens of items are negligible, a couple of
  hundred approach a millisecond a frame, and there is no garbage after the first frame.
  Filter what the player does not need before placing it.

## Applications

`modules/core/desktop.lua` is the application shell: menubar, toolbar, sidebar, status bar,
dialogs, toasts and shortcuts. [`DESKTOP.md`](DESKTOP.md) explains it;
[`PACKAGING.md`](PACKAGING.md) covers shipping. `programs/notepad` is the example to read first
and `programs/starter` is the fuller shell demo.

## Multiple windows

Two models, both explicit:

- `windows.lua` composes several floating windows in one process and one OS window. They
  share state and focus.
- `procwindow.lua` launches another LÖVE process for a real OS window, with its own Lua
  heap, GPU context and event loop. The two talk through files.

The protocol, driving a second window from a plan, and the lease that lets a child window
make its parent wait are in [`MULTIWINDOW.md`](MULTIWINDOW.md). Use an in-process layer
(`dialog`, a modal layer) when the UI must be truly modal.

## Backends

Everything draws through a table. `modules/core/backend/love.lua` is the implementation this repo
ships; `modules/core/backend.lua` documents the contract and includes `backend.stub()`, a headless
backend that records operations and measures text in fixed character cells.

Required: `rect`, `line`, `circle`, `polygon`, `print`, `draw_image`, `set_color`, `set_font`,
`push_clip`/`pop_clip`, `clear`, `new_font`, `new_image`, `image_size`, `size`.

Drawing beyond hairlines and whole images is optional, so an older backend still installs; a
caller tests for the function, and a backend that ignores an extra argument degrades to the
plain draw:

```lua
backend.line(x1, y1, x2, y2, width)              -- width: outline thickness; nil is a hairline
backend.rect("line", x, y, w, h, radius, width)  -- also circle(mode, x, y, r, width),
                                                 -- polygon(mode, points, width)
backend.draw_image(img, x, y, w, h, tint, { x = 32, y = 0, w = 16, h = 16 })  -- a sprite-sheet cell
backend.print(s, x, y, true)                     -- a decoration copy (shadow/outline), not more text
backend.set_blend("add")                         -- "alpha" (nil) | "add" | "multiply"; else an error
backend.set_shader(handle)                       -- a host shader; set_shader(nil) clears it
backend.push_transform(x, y, sx, sy, angle)      -- translate, rotate (radians), scale; nests
backend.pop_transform()
```

`push_clip(x, y, w, h)` takes its rect in the current transform, whether it came from
`push_transform` or a camera's own `love.graphics.translate`/`scale`, and clips to that rect's
box in screen space, intersected with the clip outside it. Under a rotation the box is the
axis-aligned one around the turned rect: a scissor cannot be turned. The stub keeps the same
transform stack: its `clip` ops carry `screen = {x, y, w, h}`, `stub.clip()` is the clip in force
and `stub.transform_point(x, y)` maps a point; it records `blend`, `shader`, `transform` and
`untransform` ops, and `width`/`source` on the ops that take them.

**Draw batching (opt-in, the LÖVE backend).** Off by default. Turned on, the draws of each Ui
frame are recorded and submitted at the end of it (and at each barrier) grouped by texture and
scissor, so LÖVE makes fewer draw calls; a draw only ever moves past draws it does not overlap,
so the picture is the same. The full explanation is in
[`PERFORMANCE.md`](PERFORMANCE.md), "Draw batching (opt-in)".

```lua
local backend = require("modules.core.backend.love")
backend.batching(true)          -- once, at load; batching(false) turns it off. batching_on() asks
backend.flush()                 -- submit what is pending: before drawing with love.graphics directly
ui:raw(function() ... end)      -- the same, as one call: flush, then your direct LÖVE drawing
backend.batch_stats()           -- { flushes, draws, batches, dropped } since it was turned on
backend.batch_reset()           -- drop a broken frame's pending draws (crash recovery); closes an open canvas
```

The rule: **inside a Ui frame, draw with `love.graphics` only inside `ui:raw`** (or after
`backend.flush()`). Otherwise what you draw lands under widgets drawn before it. `render.lua` and
`render3d.lua` flush on their own. Blend, shader, `push_transform`/`pop_transform`, `clear`,
`capture` and layer boundaries flush by themselves; a clip does not (it is part of each draw).
`Ui` calls the optional `batch_begin()`/`batch_end()` at `begin_frame`/`end_frame`, and
`ui:raw` the optional `raw_begin()`/`raw_end()` (flush, then draw straight through until the
end, so backend and direct draws inside it keep their order); a backend without them (the
stub, a port) is unaffected, and `ui:raw` just calls the function.

**Canvases (`ui:cached`).** The optional `canvas_new(w, h) -> handle, pixel_w, pixel_h`,
`canvas_begin(handle, x, y)` / `canvas_end()` (draw into it: cleared, (x, y) at its corner, no clip
inside, the clip outside restored after), `canvas_draw(handle, x, y, alpha?)` (premultiplied,
faded by `alpha`; a barrier) and `canvas_release(handle)`. A backend without them (the stub, a port) makes `ui:cached` call its
function every frame; `ui.cache_simulate = true` records and replays the draws instead, for specs.

`backend.dashed(b, points, { dash = 6, gap = 4, width = nil, phase = 0, closed = false })` draws a
dashed polyline through flat points with `b.line`, on any backend. The pattern runs on across
corners; advance `phase` with time to march the dashes.

Optional but
used when present: `load_font`, `load_font_bytes`, `clipboard_get/set`, `cursor`/`use_cursor`,
`set_title`, `open_url`, `capture`, `quit`, `platform`, `dpi`, `mouse_position`, `publish_accessibility(nodes, focus)`,
`ime_rect(x, y, w, h)`. `mouse_position` matters for a positionless wheel event from a touchpad.

The OS-specific pieces are host adapters, not forks:

- **Accessibility.** `publish_accessibility` gets the semantic tree every frame; an AT-SPI, UIA
  or NSAccessibility adapter maps it. `modules/core/a11y.lua` provides the portable half: snapshots
  as JSON and inbound `{"id","action","value"}` lines, applied through `ui:action`. The
  adapter only has to translate between that protocol and the OS API. On Linux that adapter is
  `tools/a11y-atspi` (AT-SPI2, for Orca): [`ACCESSIBILITY.md`](ACCESSIBILITY.md).

  ```lua
  local bridge = a11y.install(ui, {
    path = "/tmp/ai-wright-a11y.json",       -- snapshots, rewritten only when the tree changes
    actions = "/tmp/ai-wright-actions.jsonl", -- one {"id","action","value"} object per line
  })
  bridge.poll()  -- each frame; queues the action on the next frame, like a person's input
  ```
- **Native menu bars.** A host that has one draws it and routes the choice to the program action;
  the in-window `menu` remains the portable fallback.
- **Shaping.** The presentation-form Arabic in `shaping.lua` is the fallback. A host with
  HarfBuzz shapes before drawing and keeps the logical codepoint map for carets.

A port is three hundred lines, not a rewrite:

1. implement the table (raylib, SDL, a framebuffer, a terminal);
2. run `love . --spec` with a stub whose font measures differently -- layout must not care;
3. run the gallery and compare `ui:snapshot()` with the reference build.

`backend.check` fails at install time, naming the missing function, rather than at the first
redraw two hours into a session.

## Visual stress tests

`programs/visual` has eight pages of deliberate abuse: ellipsis and clipping, mixed Arabic /
Hebrew / Thai / Devanagari, frozen tables with detail rows, narrow controls, open menus,
context menus, dock panes, overlapping windows and a modal. Outlined rects are measurement
aids; text outside them is a bug.

```sh
tools/visual.sh /tmp/ai-wright-visual
```

The script captures all eight pages in each of the six built-in themes and needs a display. When to use a screenshot at all
is in [`TESTING.md`](TESTING.md).

## The rules the code keeps

- Widgets and the portable modules never call `love.*`. The LÖVE edge is `backend/love.lua`,
  `loop.lua`, `view.lua`, `host.lua` and `dev/`, plus the LÖVE adapters inside service modules
  (`fs`, `jobs`, `assets`, `audio`, `physics`, `render`, `imagediff`); elsewhere (`init.lua`,
  `log.lua`, `gameinput.lua` and the like) LÖVE is read only as a fallback, when `love` exists
  and nothing was injected.
- Lua 5.1 syntax only: no `goto`, no bitwise operators, no `utf8` table, no integer division.
- A widget's value is yours; its caret is the library's.
- Animation time is `dt`. A deadline reads the injected clock (`Ui.new{ clock = ... }`,
  `ui:now()`), which falls back to the host timer; no widget reads `love.timer` or `os.clock`
  itself.
- Every rect is explicit. There is no constraint solver to port.
- One id, one widget, one zone. A hit test is a rectangle test, not a tree walk.
