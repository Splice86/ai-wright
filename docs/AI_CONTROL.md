# AI-controlled windows

A window can be driven by a person, an agent, or both. `modules.core.control` makes that
state explicit and enforces it at the input boundary.

## Modes

| Mode | Human input | Banner | Use |
|---|---|---|---|
| `locked` | dropped | strong “INPUT LOCKED” | the agent is driving; the human must not interfere |
| `warn` | allowed | amber “INPUT SHARED” | the agent may act, but the human is warned |
| `off` | allowed | none | normal operation |

`locked` still accepts events tagged `source = "agent"` or `"system"`. Automation,
accessibility actions, remote drivers and plans tag their events automatically. Host
callbacks leave the source unset, so they are treated as human input.

## Install

```lua
local Control = require("modules.core.control")

local control = Control.new({
  ui = ui,
  mode = "off",
  label = "AI CONTROL",
  message = "Chat and tools are driving this window.",
  dim = true,
  gameinput = keys,           -- optional GameInput; disabled while locked
  on_change = function(mode)
    program:pause(mode == "locked")
  end,
}):install()
```

`install()` wraps `ui:queue_event` and draws the banner automatically through `ui:defer`.
`set_mode("locked" | "warn" | "off")` changes it at runtime. `lock()`, `warn()` and
`unlock()` are shortcuts.

The banner is also registered as a semantic `status` zone named `control:status`, so an
agent can read the current mode from `ui:semantics()`.

## Automatic control in the dev platform

The dev layer accepts a control adapter:

```lua
dev = host.dev({
  ui = desktop.ui,
  control = "off",          -- or "locked"/"warn", or a Control instance
  gameinput = keys,
  ...
})
```

Nothing locks the window implicitly. The agent sets the mode with the `program_control`
tool: `locked` before it drives the program, `off` when it is done.

```json
{"mode":"warn"}
```

## What is blocked

When locked, human-generated input events are dropped before they reach the router:

- pointer moves, presses and releases
- keyboard and text input
- wheel/touch events

Agent events still work, including clicks, typing, accessibility actions and plan steps.
`ui:action` from the accessibility bridge is treated as agent/system input.

The program-side `GameInput` is disabled when passed as `gameinput`, so movement and action
keys do not stay active behind the lock. On unlock they are enabled again.

## Why a banner and not only a lock

A silent lock looks like a broken window. The banner tells the person:

- who controls the window
- whether their input is blocked or shared
- enough context to wait, or to close the agent session intentionally

The banner is drawn last, over the application, and does not take input.

## Multi-window

For a separate OS window, `procwindow.lua` has the same idea as a file lease:
`procwindow.lease` / `procwindow.parent_gate`. The in-process `control` module is for a
window that shares one `Ui`; use the lease when the controller is another process.
