# Gameplay input

`modules.core.gameinput` is the game-side input layer: keyboard, mouse buttons and gamepads
as named actions. It is separate from
`modules.core.keyboard`, which owns UI focus, Tab/Enter/Space and text fields.

Use `gameinput` for movement, actions, vehicles, hotkeys and gameplay mode switches.
Use `keyboard`/`Ui` for buttons, menus, dialogs, text fields and accessibility.

## Basic use

```lua
local GameInput = require("modules.core.gameinput")
local keys = GameInput.new({ platform = "linux" })

keys:bind("left",  { "a", "left" })
keys:bind("right", { "d", "right" })
keys:bind("up",    { "w", "up" })
keys:bind("down",  { "s", "down" })
keys:bind("jump",  "space")
keys:bind("sprint", "lshift")
keys:bind("interact", "e")
```

Feed events from the host:

```lua
function love.keypressed(key, scancode, repeatp)
  -- no dev panel check here: the dev layer wraps this callback and takes its own keys first
  if ui.focus and ui:has_keyboard(ui.focus) then
    ui:queue_event(backend.key_event(key, repeatp))
    return
  end
  keys:keypressed(key, backend.mods(), repeatp)
end

function love.keyreleased(key)
  keys:keyreleased(key)
end

function love.focus(focused)
  if not focused then keys:focus_lost() end
  -- also tell the UI
end

function love.update(dt)
  local dx = keys:axis("left", "right")
  local dy = keys:axis("up", "down")
  if keys:down("sprint") then speed = run end
  if keys:pressed("jump") then jump() end
  if keys:pressed("interact") then interact() end

  keys:update(dt)   -- clear this frame's edges after handling them
end
```

`pressed`/`released` are edges for the current frame. `down` is held state. `update`
clears the edges; call it after your gameplay code. A focus loss or pause should call
`keys:clear()` or `keys:focus_lost()` so a key cannot remain stuck.

## API

```lua
local keys = GameInput.new({ platform = "macos", mod_key = "cmd" })

keys:bind(action, keys, { context =, help = })
keys:unbind(action)
keys:binding(action)
keys:set_enabled(on)
keys:push_context(name)     -- add a gameplay/menu/vehicle context
keys:pop_context()
keys:set_context(name)      -- replace the non-default contexts
keys:current_context()
keys:context_active(name)

keys:keypressed(key, mods, is_repeat) -> acted
keys:keyreleased(key) -> acted
keys:feed(event)             -- normalized ai-wright key/key_up/focus_lost event

keys:down(action)
keys:pressed(action)
keys:released(action)
keys:take_pressed(action)
keys:take_released(action)
keys:key_down(key)
keys:key_pressed(key)
keys:axis(negative, positive) -> -1|0|1
keys:vector(up, down, left, right) -> x, y
keys:any_pressed()
keys:clear() / keys:focus_lost()
keys:update(dt)

keys:mousepressed(button) / keys:mousereleased(button)          -- "mouse:1"
keys:gamepadpressed(button) / keys:gamepadreleased(button)      -- "pad:a", "pad:dpleft"
keys:gamepadaxis(axis, value)                                   -- "pad:leftx:neg" / "pad:leftx:pos"
keys:analog(axis, deadzone) / keys:stick("left", deadzone) -> x, y

keys:to_table() / keys:load_table(data)   -- bindings as data, for a controls screen
```

Bindings use the same syntax as UI shortcuts:

- `"space"`, `"a"`, `"left"`, `"f1"`
- `"shift+tab"`, `"ctrl+s"`, `"cmd+shift+p"`
- `"mod+s"` resolves to `cmd` on macOS and `ctrl` elsewhere

A key may be bound to several actions. An action may have several keys. `keyreleased`
releases the action only when none of its bound keys are still held.

## Mouse buttons and gamepads

They are keys with a prefix, so one action can be bound to all three devices:

```lua
keys:bind("fire", { "space", "mouse:1", "pad:a" })
keys:bind("left", { "a", "left", "pad:dpleft", "pad:leftx:neg" })

function love.mousepressed(x, y, button) keys:mousepressed(button) end
function love.mousereleased(x, y, button) keys:mousereleased(button) end
function love.gamepadpressed(_, button) keys:gamepadpressed(button) end
function love.gamepadreleased(_, button) keys:gamepadreleased(button) end
function love.gamepadaxis(_, axis, value) keys:gamepadaxis(axis, value) end

local x, y = keys:stick("left")                          -- analog, with a round dead zone
if x == 0 and y == 0 then x, y = keys:vector("up", "down", "left", "right") end
```

The names are LÖVE's gamepad names, which `love.joystick` maps every controller to, so
there is no table per device. Let the UI take a mouse press first: feed `keys:mousepressed`
from the events the UI did not take (next section), not from the host callback.

## Pointer events between the UI and the world

Send every mouse event to the UI. After `ui:begin_frame`, `ui:unclaimed_pointer()` lists the
ones it did not take: those are the world's. A press and its release always go to the same
side, so a click on a button never also orders a unit, and a drag-select box released over
the HUD still completes. Every zone blocks; a panel background does not unless you give it
one (`ui:zone{ id = "hud:backdrop", rect = r }`).

A finger on the world arrives the same way (a tap is `pointer_down` then `pointer_up`, a long
press is a button-2 press). Pinch-zoom, two-finger pan, swipes and the raw fingers are in
[`TOUCH.md`](TOUCH.md): `ui:unclaimed_touches()` and `modules.core.gesture`.

```lua
local Marquee = require("modules.core.marquee")
local box = Marquee.new({ threshold = 8 })          -- left button

function love.mousepressed(x, y, b)  ui:queue_event({ type = "pointer_down", x = x, y = y, button = b }) end
function love.mousereleased(x, y, b) ui:queue_event({ type = "pointer_up", x = x, y = y, button = b }) end

function love.draw()
  ui:begin_frame(love.timer.getDelta())
  for _, e in ipairs(ui:unclaimed_pointer()) do
    local done = box:feed(e)                         -- left press/release/cancel
    if done and done.kind == "box" then select_in(done.rect, done.mods) end  -- screen rect
    if done and done.kind == "click" then select_at(done.x, done.y, done.mods) end
    if e.type == "pointer_down" and e.button == 2 then order_move(e.x, e.y) end
    if e.type == "wheel" then camera:set_zoom(camera.zoom * (1 + 0.1 * e.dy), e.x, e.y) end
    if e.type == "pointer_down" then keys:mousepressed(e.button) end
    if e.type == "pointer_up" or e.type == "pointer_cancel" then keys:mousereleased(e.button) end
  end
  box:move(ui:pointer_at())
  draw_world()
  local r = box:rect()                               -- nil until the press is a drag
  if r then draw_selection_box(r) end
  draw_hud(ui)
  ui:end_frame()
end
```

`ui:wants_pointer(x, y)` is the same question for a point, without an event: whether to show
the world's cursor, or to highlight what is under the pointer. A pan with the middle button
on a UI view (a minimap zone) is `ui:is_active(id, 3)` and `ui:drag_delta(3)`.

A headless test drives the same path: `bot:click_at(x, y, { button = 2 })` and
`bot:drag({ x =, y = }, { x =, y = }, { button = 3 })`.

## Saving bindings

Bindings are data. The save system writes them; this module does not touch files:

```lua
local Persist = require("modules.core.persist")
Persist.write(Persist.save_path("controls.json"), keys:to_table(), { version = 1 })
keys:load_table(Persist.read(Persist.save_path("controls.json"), { version = 1 }))
```

## Contexts

Contexts keep gameplay modes from firing each other's actions:

```lua
keys:bind("jump", "space", { context = "gameplay" })
keys:bind("boost", "space", { context = "vehicle" })

keys:push_context("gameplay")   -- jump works; boost does not
keys:pop_context()
keys:push_context("vehicle")    -- boost works; jump does not
```

`default` is always active. A binding with no context is always active.

## Routing between UI and gameplay

The application owns the policy. The two useful patterns are:

**UI-first.** Give the UI first refusal when a text field or overlay has the keyboard,
otherwise feed gameplay input. This is the example above.

**Game-first.** Feed gameplay input while no text field is focused, and queue keys to the
UI only while it is editing text. Use this when the game is mostly keyboard-driven and
the UI is mostly pointer-driven.

Do not let both layers act on the same press without a rule. In particular:

- the dev panel consumes its own keys and the `` ` `` toggle
- a focused `field.widget` must receive text/keys before gameplay
- a modal dialog or menu should block gameplay actions
- a focus loss should clear both the UI and gameplay held state

## Replay and audit

`GameInput` takes events; it does not call `love.keyboard.isDown`. That makes it
recordable:

- feed the same key events from a replay or test
- record `keypressed`/`keyreleased` alongside `modules.core.audit`
- assert `down`/`pressed` in headless tests
- keep the keyboard device and the game rules separate

## Tests

```lua
local GameInput = require("modules.core.gameinput")
return function(t)
  t.test("left and right cancel", function()
    local keys = GameInput.new()
    keys:bind("left", "a")
    keys:bind("right", "d")
    keys:keypressed("a")
    t.eq(keys:axis("left", "right"), -1)
    keys:keypressed("d")
    t.eq(keys:axis("left", "right"), 0)
  end)
end
```

Put it in `modules/program/tests/` and run it with `love . --test`.

## What belongs in this module

General gameplay input:

- action maps and rebinding
- held/pressed/released edges
- axes and vectors
- contexts/modes
- focus-loss safety
- serialization for a controls screen

What does not:

- UI focus, Tab traversal, text editing (use `modules.core.keyboard`/`field`)
- polling a device: the host feeds events, so input can be recorded and replayed
- game-specific actions such as `fire`, `jump`, `handbrake` (the game binds those)
