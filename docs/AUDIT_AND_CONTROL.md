# Auditing and control

An interface built with the toolkit can be operated, observed and tested by a person, a
script or an agent, through one path. There are two sides to that contract:

| Side | What it does | Module |
|---|---|---|
| **Audit** | records what happened to the interface, in semantic terms | `modules.core.audit` |
| **Control** | performs actions on the interface through the same path | `modules.core.automation`, `modules.core.a11y`, `modules.core.drive` |
| **Semantics** | names every control and exposes its value/state | `ui:semantics()`, `inspect.semantics` |
| **Evidence** | screenshots, reports, logs and context packets | `modules.core.shots`, `modules.core.log`, `modules.core.dev` |

A new control is not finished until it is **nameable, readable, operable and assertable**.

## Audit: record a person's steps

Attach an audit to any `Ui`:

```lua
local Audit = require("modules.core.audit")
local audit = Audit.new({ ui = ui, program = "my-editor" })
audit:install()

-- the user works normally
local plan = audit:plan({ name = "user session" })
audit:save_plan("plans/session.json")
audit:write("logs/session.jsonl")
```

The audit records:

- clicks by stable widget id (`click #save`)
- clicks on empty space by coordinates (`click_at`)
- typed text and the focused field
- key presses with modifiers (`ctrl+s`)
- wheel/scroll over a widget
- focus changes
- accessibility actions (`set_value`, `increment`, `decrement`)
- program facts via `audit:mark(kind, name, data)`

Each step carries `seq`, `frame`, wall time, and the widget id. The output is JSONL, so a
person can `tail` it and an agent can parse it. The generated plan is the same format
`modules.core.drive` already runs, so a recorded session becomes a regression test:

```sh
love . --drive plans/session.json
```

What is typed into a field marked `secret` (`password = true`), by the person or the agent,
is always recorded as `<secret>`, and its character keys as `*`, so neither the steps nor
anything made from them (`program_steps`, the context packet, pins, watch hits) spell it out.
A redactor can hide other secrets before they reach the log:

```lua
local audit = Audit.new({
  ui = ui,
  program = "login",
  redact = function(kind, text)
    if kind == "text" and ui.focus == "password" then return "<redacted>" end
    return text
  end,
})
```

A value set through an accessibility action goes through the same redactor as
`redact("value", value, id)`, and one aimed at a field marked `secret` (`password = true`)
is always recorded as `<redacted>`. The step list keeps the newest `max_steps` (default
10000); older steps are dropped and counted in `audit.dropped`.

### Audit is not automation

- **Automation** answers "do this to the UI".
- **Audit** answers "what did the UI do, and what did the person do to it".

Both use stable ids and the same input path. A test can run a plan while an audit records
the resulting steps; a user session can become a plan later.

## Control: the same actions for people, scripts and models

`modules.core.automation` is the in-process controller:

```lua
local bot = automation.new({ ui = ui, build = draw_frame })
bot:click("#save")
bot:type("hello")
bot:key("ctrl+s")
bot:check("#name", { value = "hello" })
bot:shot("/tmp/after.png")
local tree = bot:describe()
```

Selectors are semantic: `#id`, `role=button`, `label=Save`, `text=Save`, or a table such
as `{ role = "textbox", label = "Name" }`. Nothing depends on a pixel position, so a layout
change does not break a plan.

For another process, `modules.core.remote` speaks the same verbs over files (see `MULTIWINDOW.md`).
For accessibility, `ui:action(id, verb, value)` queues the same events a person produces.
For JSON plans, `modules.core.drive` runs `click`, `type`, `key`, `scroll`, `drag`,
`focus`, `menu`, `check`, `shot` and more, and writes a report.

The general-purpose control loop is:

1. **Observe**: `program_state` / `program_context` / `ui:semantics()` / a screenshot.
2. **Act**: a command or a plan step.
3. **Assert**: read the semantic value, state snapshot or screenshot.
4. **Record**: append the action and result to the audit/trace.

## Testing the interface

A plan, a bot and a person all queue the same events, a click resolves against the same
zones, and a typed character goes through the same field: there is no test-only input path.
That is what makes a passing test evidence about the real interface. The levels, from a
headless `Testkit.screen` suite to a plan in a real window to a screenshot, and when to use
each, are in [`TESTING.md`](TESTING.md). A recorded session (`audit:plan()`) is one way to
get the plan for the real-window level.

Screenshots taken through the dev platform exclude the dev console: it is hidden for the
capture frame, so the image is what the player sees.

## LLM context

The audit is half of the context packet. The other half is state, events, logs, artifacts
and screenshots:

```lua
local packet = dev:context_packet({ focus = "current" })
```

With an audit attached, `packet.user_steps` contains the last user actions. `Context.render`
includes them under **User steps**, so the model sees:

- what the person clicked and typed
- what the focused control was
- what the program state is now
- what events and errors happened
- what the screenshot shows
- which artifact files exist

A pin (the PIN button in the `` ` `` panel) carries the same steps: the last 20 things the
person did before they paused, next to the frame and the state.

## Module map

| Path | Purpose |
|---|---|
| `modules/core/` | the general GUI toolkit and QA infrastructure |
| `modules/core/audit.lua` | semantic recording and replay-plan generation |
| `modules/core/automation.lua` | in-process semantic control |
| `modules/core/drive.lua` | JSON plan runner and report |
| `modules/core/a11y.lua` | accessibility snapshot/action bridge |
| `modules/core/dev/` | the `` ` `` panel, MCP bridge, hot reload, worker tests, context |
| `modules/program/` | the application's own mechanics, content, UI and tests |

## Acceptance checklist

A control is ready for an LLM when:

- [ ] it has a stable `id`, `role` and `label`
- [ ] its value is in `ui:semantics()`
- [ ] a click/type/key can reach it without coordinates
- [ ] an audit step names it, not a pixel
- [ ] a plan can assert its value
- [ ] a screenshot can show it
- [ ] it degrades sensibly when disabled or hidden
