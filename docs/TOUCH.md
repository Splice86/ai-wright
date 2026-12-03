# Touch: fingers, gestures and the on-screen keyboard

Every control in `modules/core` works with a finger alone. There is no second widget path: the
first finger is the pointer a mouse would be, and the differences a finger needs are decided in
`touch.lua`. This page says what a finger does, how to turn on the on-screen keyboard and
finger-sized controls, how a program or a canvas gets pinch-zoom and other gestures, and how all of
it is tested without a window.

Targets: Linux touch panels and kiosks (often with no hardware keyboard and no system on-screen
keyboard), touch-screen laptops, and Android or iOS through LÖVE.

## What a finger does

| The finger | What happens |
|---|---|
| taps a control | a press and a release: `ui:clicked(id)`, exactly as a mouse click |
| lands a few pixels off a small control | it still hits it: when the point is on no control, the nearest one within `theme.touch_slop` (8 px; 12 with touch density) wins. Touch only; the mouse hit area and the layout do not change |
| presses a slider, scrollbar thumb, splitter, window title, colour square | drags it, wherever it is, inside a scroll view too |
| presses anything else inside a scroll view (a button, a row, a field) and moves | after 8 px it lets go of the press and pans the view; lifted while moving, the view coasts and slows down (`Scroll:fling`, dt-driven). A new finger on the view stops the coast |
| presses outside a scroll view and slides a little | an ordinary press: lifting on the same control clicks it |
| is held still 0.55 s on a control with a context action | a right click (`ui:right_clicked(id)`) |
| is held still on any other control | `ui:held(id)` that frame and `ui:holding(id)` while it stays down; the release does not click (the person asked what it is). A held slider keeps dragging |
| lifts | it hovers nothing from the next frame, so no highlight or tooltip is left behind |
| lands on the world (no zone) | `pointer_down`/`pointer_up` in `ui:unclaimed_pointer()` as a mouse press would, and the raw touches in `ui:unclaimed_touches()` |
| second finger, over the UI | adds to the same pan (two-finger scroll); never a second click |
| second finger, over the world | cancels the first finger's world press (`pointer_cancel`: a pinch is not a marquee or a click) |
| taps an editable text field | focuses it and asks for a keyboard (below) |
| long-presses in a text field | selects the word under it and opens Cut / Copy / Paste / Select all |

A control "has a context action" when it asked `ui:right_clicked(id)` (or `clicked(id, 2)`) on
the frame before, or its zone says `context = true`. Zone flags that change touch:
`touch_pan = true` (draggable for a mouse, but a finger pans: fields and reorderable rows),
`gestures = true` (the fingers are the zone's, below), `hold = false` (no long press: a repeating
key), `keep_focus = true` (pressing it does not move focus: an on-screen key).

Menus open by tap, a parent item opens its submenu by tap and the submenu stays open; nothing
in the toolkit is reachable only by hover.

### Tooltips on touch

A touch screen has no hover. `tooltip.widget` already does this: a hold shows it, it lingers
1.5 s after the lift, and neither a resting finger nor focus from a tap shows it. A widget of
your own asks for the hold signal instead of (or as well as) hover:

```lua
if ui:held(id) then state.touch_until = ui.time + 1.5 end          -- the hold fired this frame
local show = (ui:is_hovered(id) and not ui:is_touch() and waited)  -- mouse: after the delay
  or ui:holding(id)                                                 -- finger still down
  or (state.touch_until and ui.time < state.touch_until)           -- a moment after it lifts
```

## Finger-sized controls

```lua
local theme = Theme.build({ backend = b, density = "touch" })   -- or Desktop.new{ density = "touch" }
local ui = Ui.new({ backend = b, density = "touch" })
```

`density = "touch"` makes `theme.row` and `theme.control` 44 px at scale 1 (Apple's 44 pt,
Material's 48 dp), widens `theme.gutter` (splitters) to 16 and the hit slop to 12. It survives
`theme.rescale` and `ui:scale_to`. Every theme also has `theme.target` (44 × scale): size your
own buttons with `math.max(theme.target, widgets.button_width(ui, label))` when fingers matter.
Guidance: 44 px minimum for anything tapped, 8 px or more between tap targets, sliders at
least 32 px tall, and the slop for the rest.

## The keyboard

### The platform's keyboard (phones, tablets)

When a finger taps an editable field, the Ui asks the platform for its keyboard through the
optional backend call `text_input(true, x, y, w, h)` (the field's rect) and puts it away with
`text_input(false)` when the field loses focus. The LÖVE backend calls
`love.keyboard.setTextInput` only where `love.keyboard.hasScreenKeyboard()` is true; on a desktop
it does nothing, so hardware typing is never switched off. `ui:system_keyboard()` says whether the
platform showed one; `Ui.new{ system_keyboard = false }` never asks. A mouse click on a field and a
pan that happened to start on one do not ask.

### The built-in keyboard (kiosks, Linux panels)

```lua
-- the last thing drawn in the frame, after dialogs:
osk.widget(ui)                          -- when a finger tapped a field and the platform has none
osk.widget(ui, { when = "focus" })      -- whenever an editable field has focus
osk.widget(ui, { layout = "numeric" })  -- a number pad by default
```

`Desktop` does it for you: `Desktop.new{ keyboard = "touch" }` is the default; `"focus"` suits a
kiosk whose touch panel reports itself as a mouse (many Linux panels do); `false` turns it off.

- **Layouts are data** (`osk.layouts`). `qwerty`: letters with Shift (one letter) and caps
  lock (Shift twice), a numbers/symbols page and a second symbols page (every printable ASCII
  character is reachable), space, backspace, enter, tab, the four arrows, hide. `numeric`: a
  number pad with `- . ` and arrows. A field picks its own: `field.widget{ keyboard = "numeric" }`.
  A table of pages works as a layout.
- **The same path as a hardware keyboard.** A character is a `text` event and backspace, enter,
  tab and the arrows are `key` events, queued into the Ui. The field's own rules apply: undo,
  selection, `max_length`, readonly, Enter-submits, Tab moves focus. Shift stays down across the
  arrows, so Shift then Left Left selects two characters.
- **Repeat.** Characters, space, backspace and arrows send on the press and repeat after 0.45 s,
  every 0.06 s, on the dt clock.
- **Focus.** Keys are `keep_focus` zones: pressing one never takes focus from the field. It is
  an *ambient* layer: above dialogs and hit there, but it owns no Escape and hands no focus
  back when it closes. Hide puts it away and the field keeps focus; tapping the field again
  brings it back; focus anywhere else closes it.
- **Staying visible.** `ui:keyboard_cover()` is the rect it covers. A `scroll.area` holding the
  focused field scrolls it above the keyboard once; `Desktop` shrinks its content area to end
  above it. Without either, lay your screen out above `ui:keyboard_cover()`.
- Every key is a zone with an id: `osk:key:a`, `osk:key:@`, `osk:shift`, `osk:backspace`,
  `osk:enter`, `osk:tab`, `osk:space`, `osk:left`/`right`/`up`/`down`, `osk:page:symbols`,
  `osk:page:more`, `osk:page:letters`, `osk:hide`.

### Editing text without a keyboard

Tap places the caret; a double tap selects a word; a long press selects the word under the
finger and opens Cut / Copy / Paste / Select all (the menu module). A finger drag over a field
pans the view it is in (a multiline field scrolls its own text); outside a scroll view a drag in
a single-line field selects, as a mouse does.

## Panning a view: `pannable` zones

Anything that is a window onto something bigger -- a program world, a node graph, a map, a long
menu -- opts in on its zone and asks for the frame's movement:

```lua
ui:zone({ id = "world", rect = r, role = "canvas", pannable = true, zoomable = true })
local dx, dy = ui:pan("world")                -- pixels, the way the content follows the finger
local scale, fx, fy = ui:zoom("world")        -- a pinch (zoomable only): 1, nil, nil without one
```

- **One finger** drags the view; **two fingers** pan it by their centre and, with `zoomable`,
  pinch it (`scale` to multiply the zoom by, about the focal point `fx, fy`).
- **A tap is still a tap**: nothing moves before the finger travels past the pan threshold
  (8 px), then the whole travel arrives at once; `ui:clicked("world")` answers a tap.
- **Children keep their own drag**: a press that begins on a draggable child (a node, a port,
  a slider) drags it; one that begins on empty space, or on a non-draggable child such as a
  button, pans after the threshold (and does not click the button). A pannable zone that is
  also `draggable` for a mouse (a marquee) pans under a finger.
- **Momentum**: a flick (released faster than 150 px/s) coasts and slows, dt-driven, so a
  replay lands on the same pixel; a new touch on the view stops it; `ui:pan_coasting(id)`. A
  pinch does not fling.
- **Mouse**: `ui:pan(id, { mouse = 3 })` pans on a middle drag, `{ mouse = 1 }` on a left drag
  that starts on the zone's own empty space. The wheel reaches a pannable or zoomable zone
  through `ui:wheel_delta(id)` (zoom with it however the view likes).
- Ask once per frame; asking twice in one frame answers the same values.

A popup taller than the window uses the same thing: `scroll.pan_zone(ui, { id, rect, content,
offset })` registers a pannable zone (before the rows) and returns the new offset. Menus,
submenus, context menus and `select` dropdowns longer than the window are cut to it and
scroll by finger, wheel and arrow keys; their rows still tap. Short menus do not pan.

### A program world (`modules/core/camera.lua`)

```lua
ui:zone({ id = "world", rect = view_rect, role = "canvas", pannable = true, zoomable = true })
local dx, dy = ui:pan("world", { mouse = 3 })          -- middle drag pans with a mouse too
camera:move(-dx / camera.zoom, -dy / camera.zoom)      -- the world follows the finger
local scale, fx, fy = ui:zoom("world")
if fx then camera:set_zoom(camera.zoom * scale, fx - view_rect.x, fy - view_rect.y) end
local _, wheel = ui:wheel_delta("world")
if wheel ~= 0 then
  local px, py = ui:pointer_at()
  camera:set_zoom(camera.zoom * 1.1 ^ wheel, px - view_rect.x, py - view_rect.y)
end
if ui:clicked("world") then select_at(camera:to_world(ui:press_point())) end
```

Units, buildings and the like drawn as draggable zones on top keep their own drag.

### The node graph (`modules/nodegraph`)

`View.pan(state, dx, dy)` moves the content with `dx, dy` and `View.zoom_at(state, sx, sy, f)`
takes screen coordinates, so they take `ui:pan` and `ui:zoom` as they are. `View.draw` already
marks the canvas zone (`<id>:canvas`) `pannable = true, zoomable = true` and does:

```lua
local pdx, pdy = ui:pan(canvas_id)
if pdx ~= 0 or pdy ~= 0 then View.pan(state, pdx, pdy) end
local scale, fx, fy = ui:zoom(canvas_id)
if fx then View.zoom_at(state, fx, fy, scale) end
```

Cards and ports are draggable zones, so a finger still moves a node and draws a wire; a
finger on empty canvas pans (a mouse's left drag there stays the marquee, and its middle drag
stays its own pan).

## Gestures for programs and canvases

For more than pan and pinch (taps with counts, long press, swipes with a direction, rotation),
use the recogniser.

`modules.core.gesture` turns fingers into gestures. It is pure, and time is passed in, so the
same touches give the same gestures in a replay.

| Event | Fields |
|---|---|
| `tap` | `x, y, count` (2 for the second of a double tap) |
| `double_tap` | `x, y` (after that tap) |
| `long_press` | `x, y`, once, after `long_press` seconds still |
| `pan_start`, `pan`, `pan_end` | `pan`: `dx, dy, x, y` per frame; `pan_end`: `vx, vy` (release velocity, px/s) |
| `swipe` | `direction` (`left right up down`), `vx, vy, speed`: a pan released at `fling_speed` or more |
| `pinch_start`, `pinch`, `pinch_end` | `pinch` per frame: `scale` (multiply your zoom by it), `x, y` (the fingers' centre: the focal point), `dx, dy` (the centre's move: a two-finger pan), `rotation` (radians since last frame, clockwise positive) |
| `cancel` | a third finger landed (`max_fingers`), the host cancelled a touch, the window lost focus, or `g:cancel()`; nothing counts again until every finger is up |

Thresholds are options: `Gesture.new{ slop = 10, tap_time = 0.35, double_tap = 0.3,
double_slop = 24, long_press = 0.55, fling_speed = 500, velocity_window = 0.1, max_fingers = 2 }`.

### On the world (fingers the UI did not claim)

```lua
local Gesture = require("modules.core.gesture")
local Camera = require("modules.core.camera")
local camera = Camera.new({ width = 1280, height = 720, min_zoom = 0.25, max_zoom = 8 })
local gestures = Gesture.new()

-- each frame, after ui:begin_frame:
for _, e in ipairs(ui:unclaimed_touches()) do gestures:feed(e, ui.time) end
for _, ev in ipairs(gestures:update(ui.time)) do
  if ev.type == "pinch" then
    camera:move(-ev.dx / camera.zoom, -ev.dy / camera.zoom)    -- two-finger pan
    camera:set_zoom(camera.zoom * ev.scale, ev.x, ev.y)          -- zoom about the pinch centre
  elseif ev.type == "pan" then
    camera:move(-ev.dx / camera.zoom, -ev.dy / camera.zoom)    -- one finger drags the world
  elseif ev.type == "tap" then
    select_at(camera:to_world(ev.x, ev.y))
  elseif ev.type == "long_press" then
    open_menu_at(ev.x, ev.y)
  end
end
-- `Gesture.drive_camera(camera, events)` is exactly the pinch and pan lines.
```

`set_zoom(z, x, y)` keeps the world point under the fingers' centre where it is, so the map zooms
into what the person is pinching. The world's one-finger press also arrives as `pointer_down` /
`pointer_up` in `ui:unclaimed_pointer()` (a marquee keeps working); a second finger cancels it.

### On a widget's own rect (a map, an image viewer, a node graph)

```lua
ui:zone({ id = "graph", rect = r, role = "canvas", gestures = true })
for _, e in ipairs(ui:zone_touches("graph")) do view.gestures:feed(e, ui.time) end
local events = view.gestures:update(ui.time)
Gesture.drive_camera(view.camera, events, r.x, r.y)   -- the camera's screen space starts at r
if ui:clicked("graph") then ... end                    -- a tap still clicks the zone
```

The fingers that land on a `gestures` zone are its own: they never reach the world or pan an
enclosing scroll view, and the toolkit's long-press handling leaves them to the recogniser. The
first finger still presses the zone; a second cancels that press.

## Testing touch headlessly

The bot has a finger:

```lua
bot:tap("#save")                              -- or bot:tap({ x = 300, y = 200 })
bot:touch_drag("#volume", { x = 400, y = 60 }, { steps = 4, hold = nil })
bot:swipe("#list", 0, -300)                   -- a flick: the list coasts
bot:long_press("#name", 0.8)                  -- context click, or ui:held(id)
bot:pinch({ x = 500, y = 300 }, 100, 300)     -- two fingers 100 px apart to 300: zoom x3
bot:rotate({ x = 500, y = 300 }, math.pi / 4) -- an eighth of a turn, clockwise
```

The same are drive steps: `tap`, `touch_drag`, `swipe`, `long_press`, `pinch`, `rotate`
(`docs/AUTOMATION.md`). `Testkit.exercise(screen, { touch = true })` presses every control with
a tap instead of a click; the gallery spec runs it on every page. A spec of your own can play
a phone with `backend.stub{ screen_keyboard = true }` (its `text_input` answers true and records
each call in `stub.text_inputs`).

The specs: `touch_spec`, `touch_controls_spec` (every control by finger), `osk_spec`,
`gesture_spec`, and the touch cases of `gallery_spec`.

## Not supported

- Pinch-zoom inside the toolkit's own scroll views (lists, text): a pinch there is a two-finger
  scroll. Use a `pannable, zoomable` zone (or a `gestures` zone) for anything zoomable.
- The platform keyboard's height is not reported by LÖVE; on a phone the field is not lifted
  above it automatically.
- The built-in keyboard has US-ASCII layouts only; another language is another layout table.
- Text selection handles (drag handles at each end of a selection) are not drawn; a long press
  selects a word and Shift plus arrows on the on-screen keyboard extends it.
