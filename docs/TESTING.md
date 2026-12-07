# Testing: prove it without a window first

Testing is where an agent's time goes. A test that needs a window needs a display, a GPU,
a process start and, for a screenshot, a model to read the image. A test that needs none of
them runs on a worker thread in about a millisecond. So the rule is:

**Test at the cheapest level that can fail for the reason you care about. Open a window
only when the window is the question. Look at pixels only when the look is the question.**

## The ladder

| Level | Proves | How | Needs | Typical cost |
|---|---|---|---|---|
| 1. Rules and simulation | a rule, a command, a replay | a suite on a worker thread | nothing | about 1 ms per case |
| 2. Screens and input | a control exists, can be named, changes the right state, sits where it should | the same suite, with `Testkit.screen` | nothing | a few ms per case |
| 3. The real window | host wiring, the real backend, the loop, files, other processes | a `--drive` plan | a display | about 50 ms per step, plus a process start |
| 4. Appearance | how a frame looks | a screenshot | a display, and a model to look at it | 0.5 s per capture, plus reading an image |

The capture is not the expensive part of level 4. Reading the image is, and it is the only level
whose verdict is a judgment.

Go down a level only when the level above cannot fail for your reason:

| You changed | Run |
|---|---|
| a rule, a formula, content data | level 1 |
| a command, an event flow, a system order | level 1, with a replay test |
| a screen: its controls, ids, focus order, layout arithmetic | level 2 |
| colours, fonts, art, spacing, anything you would describe as "how it looks" | level 2 for the regressions, then one screenshot |
| host wiring: `init.lua`, LÖVE callbacks, the loop, file dialogs on a real disk | level 3, once |
| `main.lua` or `conf.lua` | restart, then level 3 |
| a toolkit module in `modules/core` (this repository only) | `love . --spec name_spec`, then `love . --spec` |

## Running

### Without a window: `love . --test`

```sh
love . --test                                   # every suite, each on its own worker thread
love . --test modules.program.tests.rules_suite    # one suite, by module name
love . --test modules/program/tests/ui_suite.lua   # or by path
love . --test --report /tmp/tests.json          # also write every report as JSON
love . --test --jobs 2 --timeout 30             # worker limit; seconds allowed per suite
love . --test --main-thread                     # no workers: one after another, for debugging
```

```text
ok    modules.program.tests.rules_suite  2 passed  (0.0 ms)
FAIL  modules.program.tests.ui_suite     3 passed, 1 failed  (15.6 ms)
        the flag button says what the flag is: dev:toggle: label expected FLAG ON, got FLAG OFF
2 suites: 5 passed, 1 failed, 0 skipped in 21 ms (2 on worker threads)
```

| exit | meaning |
|---|---|
| `0` | every suite passed |
| `1` | a case failed, or a suite ran no case and took no skip |
| `2` | no suite was found, or the report could not be written |
| `70` | the runner itself crashed (see `docs/AUTOMATION.md`) |

`--test` switches off LÖVE's window, graphics and audio modules, so it runs over ssh, in CI
and beside a program that is already open. It discovers `*_suite.lua` under
`modules/<name>/tests/` (subdirectories included) and under a top-level `tests/`. A program
made by `tools/new-project.sh` is already wired. Any other program needs two lines, because the
flag has to be read before LÖVE creates the window:

```lua
-- conf.lua
function love.conf(t)
  if require("modules.core.dev.testrun").conf(t) then return end
  -- window settings
end

-- main.lua, before the program is required
local TestRun = require("modules.core.dev.testrun")
if TestRun.requested() then return TestRun.main() end
```

### Inside the running program: `program_test`

When the program is open and the human is playing, do not start a second process for a quick
check. `program_test` runs every `*_suite.lua` the program has on worker threads while the program
keeps drawing; `program_test { suite = "modules.program.tests.rules_suite" }`
runs one. The TEST button in the `` ` `` panel does the same. Each run is a fresh thread
with a fresh Lua state, so it reads the suite and the modules under test from disk: there
is nothing to reload first.

### The toolkit's own specs: `love . --spec`

In the toolkit's own repository, `love . --spec` runs `modules/core/spec/*_spec.lua` with
no window, and `love . --spec field_spec` runs one. They cover the toolkit, not a program; a
scaffolded program does not carry them. `love . --test` works there too, and runs the suites of
sibling modules (`modules/<name>/tests/`).

## Writing a suite

A suite is a module that returns `function(t)`. Put it in `modules/program/tests/` and end its
name in `_suite.lua`.

```lua
-- modules/program/tests/rules_suite.lua
local Rules = require("modules.program.rules")

return function(t)
  t.test("a stunned unit cannot act", function()
    t.eq(Rules.can_act({ stunned = true }), false)
  end)
end
```

| call | passes when |
|---|---|
| `t.test(name, fn)` | `fn` does not raise. The name is a sentence about behaviour |
| `t.eq(actual, expected, message?)` | `actual == expected` |
| `t.near(actual, expected, epsilon?, message?)` | the numbers differ by at most `epsilon` (default `1e-6`) |
| `t.ok(value, message?)` | `value` is truthy |
| `t.contains(text, needle, message?)` | `text` contains `needle` (plain, not a pattern) |
| `t.skip(reason)` | never fails; the case is counted as skipped, with the reason |

The contract for anything named `*_suite.lua`:

- **It runs on a worker thread.** A thread has `love.thread`, `love.data`,
  `love.filesystem` and `love.timer`. It has no `love.graphics`, `love.window`,
  `love.audio`, `love.keyboard` or `love.mouse`, and it cannot see the running program's
  tables. Build the state the test needs; do not reach for the program's.
- **It is deterministic.** Seed the RNG (`modules.core.rng`), step a clock you own
  (`modules.core.time`), and never assert on wall time. Do not sleep: advance the clock.
- **It is independent.** Suites run in parallel, each in its own Lua state, in no promised
  order. A suite that needs another to have run first is two halves of one suite.
- **It leaves the player alone.** Write scratch files under `os.getenv("TMPDIR") or "/tmp"`,
  never in the save directory.
- **It says why.** Give `t.eq` a message when the values alone would not explain the
  failure. A missing dependency is `t.skip("needs X")`, not an early `return`: a suite that
  runs no case and takes no skip is reported as a failure, because it proved nothing.

A check that genuinely needs the window (a shader compiles, a real font measures a string)
is not a `*_suite.lua`. Name it something else (`hud_window.lua`), so discovery leaves it
alone, and run it in the running program with
`program_test { suite = "modules.program.tests.hud_window", thread = false }`. Keep these few and
short: they run on the main thread and stall the frame. They run under the same hang check as the
program's own code: a case stuck past `hang_seconds` fails, and the suite goes on.

### Level 1: rules

One rule, one case. Test the edges (zero, the limit, one past it) and the refusal: an
invalid order must return a reason, not raise and not silently do nothing.

```lua
t.test("an order to a blocked cell is refused with a reason", function()
  local ok, why = Orders.move(world, unit, { x = 3, y = 3 })
  t.eq(ok, false)
  t.contains(why, "blocked")
end)
```

### Level 1: simulation replay

The strongest cheap test a program has: the same seed, the same commands and the same number
of fixed steps must produce the same state. It covers system order, timers and randomness
at once, and it needs no window because none of those do.

```lua
-- modules/program/tests/replay_suite.lua
local Commands = require("modules.core.commands")
local RNG = require("modules.core.rng")
local Store = require("modules.core.store")
local Time = require("modules.core.time")

local function play(seed)
  local rng = RNG.new(seed):stream("spawn")
  local clock = Time.new({ step = 1 / 60 })
  local program = Store.new({ defaults = { x = 0, speed = 0, spawned = 0 } })
  local commands = Commands.new({ state = program })
  commands:define("run", {
    validate = function(_, p) return type(p.speed) == "number", "speed must be a number" end,
    apply = function(state, p) state:set("speed", p.speed); return true end,
  })
  program:add_system({ name = "move", order = 10, update = function(s, dt)
    s:set("x", s:get("x") + s:get("speed") * dt)
  end })
  clock:every(0.5, function() program:set("spawned", program:get("spawned") + rng:int(1, 3)) end)

  commands:dispatch("run", { speed = 120 }, { source = "agent", tick = clock.ticks })
  for _ = 1, 120 do                 -- two seconds of program time, no real time at all
    clock:step_once()
    program:update(clock.step)
  end
  return program:snapshot(), commands
end

return function(t)
  t.test("two seconds at 120 units per second is 240 units", function()
    t.near(play(7).x, 240, 1e-6)
  end)
  t.test("the same seed replays to the same state", function()
    local a, b = play(7), play(7)
    t.eq(a.x, b.x)
    t.eq(a.spawned, b.spawned)
  end)
  t.test("a bad command is refused with its reason", function()
    local _, commands = play(7)
    local result, why = commands:dispatch("run", { speed = "fast" })
    t.eq(result, nil)
    t.eq(why, "speed must be a number")
  end)
end
```

### Level 1: a whole session, replayed

`modules.core.replay` records a real session (seed, commands with their ticks, state
hashes along the way) and re-runs it headlessly. One recording is worth many hand-written
cases, and it is how a bug the human just hit becomes a test:

```lua
-- modules/program/tests/session_suite.lua
local Replay = require("modules.core.replay")
local recording = require("modules.program.tests.recordings.first_level")     -- a data file

t.test("the first level still plays out the way it was recorded", function()
  local result = Replay.run(recording, { setup = function(seed) return Sim.new(seed) end })
  t.ok(result.ok, "diverged at tick " .. tostring(result.first_mismatch) .. "; refused: " .. #result.refused)
end)
```

A mismatch means the rules changed. If that was the point of the change, record again and
say so; if it was not, `result.first_mismatch` is the tick to look at and `Replay.diff`
shows which values differ.

### Level 1: random commands

Hand-written cases cover the orders someone thought of. `modules.core.dev.fuzz` tries the
rest: seeded random legal commands through the real `Commands` registry, an invariant after
each one, and at the end a replay of the run on a fresh session that must end in the same
state. It is to the rules what `Testkit.exercise` is to a screen.

```lua
local Fuzz = require("modules.core.dev.fuzz")

t.test("no order of commands breaks the inventory", function()
  local result = Fuzz.run({
    make = function() return Rules.new_session() end,  -- a Commands, or { commands = , state = }
    commands = {                                         -- a generator per command: args, or nil when not legal now
      add = function(rng, state) return { item = rng:pick({ "sword", "potion" }) } end,
      remove = function(rng, state) if #state.items > 0 then return { index = rng:int(#state.items) } end end,
    },
    check = function(state) return state.count == #state.items, "count and items disagree" end,
  })
  t.ok(result.ok, result.message)
end)
```

A generator may be loose: a candidate the command's own `validate` refuses is discarded. A
failure is a validate or apply that raises (`kind = "error"`), a `check` that returns false
(`"invariant"`), or a replay that ends in a different state (`"nondeterministic"`: a rule read
`os.clock`, `math.random` or a table's order). The failing sequence is then shrunk, and
`result.message` prints the shortest one as Lua:

```text
fuzz: invariant at step 3 of 3 (seed 30, run 1; found after 89 commands): count 1 but 0 items
shortest failing sequence:
{
  { name = "clear", args = {} },
  { name = "add", args = { item = "shield" } },
  { name = "remove", args = {} },
}
```

Paste it into a regression case: `t.ok(Fuzz.play(opts, sequence).ok)` runs it, checks after
each command and replays it. Options: `seed` (default 1), `runs` (default 20; run 1 uses
`seed`, so `{ seed = result.seed, runs = 1 }` repeats a failing run), `steps` (default 200),
`fingerprint(state)` (default: deep and order-independent, through `snapshot()` for a Store).

### Level 2: screens, with no window

`Testkit.screen(build, opts)` draws a screen on the headless backend and returns a bot. The
bot queues the same events a person's mouse and keyboard produce and resolves them against
the same zones, so a pass here is a pass for the real input path. It runs on a worker
thread like any other suite.

```lua
-- modules/program/tests/ui_suite.lua
local Testkit = require("modules.core.dev.testkit")
local View = require("modules.program.ui")

local function open(program)
  return Testkit.screen(function(ui, state) View.draw(ui, ui:root(), state) end, { program = program }).frame()
end

return function(t)
  t.test("plus goes through the rules and stops at the limit", function()
    local screen = open({ value = 9, flag = true, name = "", row = 1 })
    screen.bot:click("#dev:plus")
    screen.bot:click("#dev:plus")
    t.eq(screen.program.value, 10)
  end)

  t.test("typing lands in the field and in the state", function()
    local screen = open({ value = 3, flag = true, name = "", row = 1 })
    screen.bot:click("#dev:name")
    screen.bot:type("Ada")
    t.ok(screen.bot:check("#dev:name", { value = "Ada" }))
    t.eq(screen.program.name, "Ada")
  end)
end
```

`screen` is `{ ui, backend, bot, program, frame(count) }`. The bot is `modules.core.automation`:
`click`, `type`, `key`, `scroll`, `drag`, `focus`, `find`, `check`, `describe`. `bot:check`
returns `ok, message` and never raises, so wrap it: `t.ok(screen.bot:check(...))`. Selectors
are in `docs/AUTOMATION.md`.

**Press everything, first.** Before any case about what a screen should do, one case about
what it must never do: fail.

```lua
t.test("nothing on the screen can crash it", function()
  local result = Testkit.exercise(open())
  t.ok(result.ok, result.message)
  t.eq(result.unnamed, 0, "a control without an id cannot be driven or tested")
end)
```

`Testkit.exercise(screen, opts)` reads the screen's semantic tree and performs every action
every control advertises (press, set a value, step up and down, focus), re-reading the
screen after each one because the last action may have removed a control or opened a
dialog, for several passes. It knows nothing about the screen, so it costs one line per
screen and needs no upkeep. It finds what hand-written cases miss because nobody thought to
write them: the close button that fails when the list it closes from shrinks, the handler
that assumes something is selected, the screen that breaks when it is emptied. On failure
`result.message` names the control and the action:

```text
press on button "Close init.lua" (#tabs:tab:1:close) failed: modules/core/tabbar.lua:154: attempt to index local 'tab' (a nil value)
```

Options: `rounds` (passes, default 2), `skip(node)` (leave Quit or Delete alone),
`check(screen)` (an invariant that must hold after every action: "the state still
validates"), `text`, `keys`, `max_actions`. While a dialog is open it presses only what is in the dialog,
as a person can. A control marked `closes` (a dialog's Cancel: `widgets.button` with
`closes = true`, set by `modules.core.dialog` for any button it does not validate) must close
its layer; when an action opens such a layer, its Cancel is pressed first, with the form still empty,
and the dialog is opened again for the rest. A zone that offers a context menu
(`context_menu = true` on the zone, or one that asks `ui:right_clicked`) is right-clicked
(long-pressed under `touch`) and its menu pressed through; a `draggable` zone is dragged a
short way (the theme's `space.xl`); every registered `ui:shortcut` is pressed once a pass, as
a node `{ id = "shortcut:<binding>", role = "shortcut" }` that `skip` sees, or left alone
with `skip_shortcut(binding)` (Quit). Other key chords still need their own cases.

Beyond raising, it reports what a person would hit, without failing unless asked:

- **Dead controls** (`result.dead`, a list of `{ id, label }`): a control none of whose
  presses, sets or steps changed anything: no node's id, label, value, disabled or selected
  state, no open layer, no focus (beyond moving to the control itself), nothing in
  `screen.program` (compared deeply; pass the screen's model as `program`). `dead = "fail"` makes it
  a failure; a control meant to do nothing visible is left out with `skip`.
- **Keyboard** (`result.unreachable`): whenever an action opens a capturing layer, and once
  after the last pass, Tab is pressed from no focus until focus comes round again. Focusable
  controls it never reached are listed. These fail at once: Tab landing behind an open
  capturing layer, and Escape not closing a layer an action opened (unless every control in
  it is skipped; a layer open from the first frame is the screen under test, closed by its
  caller). `tab_limit` caps the presses.
- **Layout** (`result.layout`, each fault once as `{ kind, id, label, other, rect, message }`):
  after the first frame and after every action, each control (something to press, set or
  focus) against the others of its layer. `overlap`: two controls partly covering each other;
  one drawn wholly inside another is a part of it (a tab in its strip, a close button on a
  tab, a row in its list) and is fine, and a dialog covering the page is in another layer.
  `outside`: past the window, or past its layer's rect. `small`: narrower or shorter than the
  theme's `min_target` (24 px at scale 1, a finger's 44 under the touch density).
  `truncated`: its label drawn ellipsized (button, checkbox, switch, radio, tabs, list rows
  and tab bar tabs mark their zone `truncated`, and the semantic tree carries it).
  `layout = "fail"` fails on the first.

Colour contrast is a theme check, not an exercise step: `theme.check_contrast(palette)` holds
every text colour the widgets draw on each surface they draw it on (`theme.text_pairs`) to
WCAG AA, 4.5:1 for body text and 3:1 for large, and lists the pairs under it with their
ratios. `modules/core/spec/contrast_spec.lua` runs it on every built-in palette.

`Testkit.variants(make, opts)` runs the same exercise in a small window, at scale 2 (in a
window twice the size, as on a dense display) and in every built-in palette. `make(variant)`
returns a fresh screen for `variant = { name, width, height, scale, palette }`; the report is
`{ ok, message, variants = { { name, ..., result } } }`, with the first failing variant's name
in `message`. Each variant is a whole exercise, so give it fewer `rounds`.

Every screen gets one. In the toolkit repository, `modules/core/spec/gallery_spec.lua` does
this for every page of the gallery, once as designed and once more in the variants.

What to assert at this level:

- **Presence and name.** Every control the human can use is found by id and has a role and
  a label: `t.ok(screen.bot:find("#shop:buy"))`.
- **Behaviour.** A click, a key or typed text changes the state it should, and nothing else.
- **Focus and keyboard.** `screen.bot:key("tab")`, then `t.eq(screen.ui.focus, "shop:buy")`.
- **Disabled and hidden states.** `screen.bot:check("#shop:buy", { disabled = true })`, or
  `{ exists = false }` for a control that must not be drawn.
- **Geometry.** A zone's rect is data: `screen.ui:find_zone("shop:buy").rect`. Assert that a
  button lies inside its panel, that two controls do not overlap, that a row is at least
  `theme.row` high. The headless backend measures text in fixed cells (8 px per character
  by default), so layout arithmetic is exact and repeatable.

The world can be tested the same way: the presentation layer fills a
`modules.core.drawlist`, and a suite asserts on `list:sorted()` (which sprite, which frame,
which layer, in what order) with no window.

What it cannot tell you: real font metrics, colour, contrast, images, shaders, and whether
the frame is pleasant. Those are level 4.

### Level 3: the real window

Use a plan when the thing under test only exists in a real process: the LÖVE callbacks in
`init.lua`, the on-demand loop, a file dialog on a real disk, a second window. A plan is
JSON; `love . --drive plan.json` runs it and exits with the verdict. The format, the report
and the exit codes are in `docs/AUTOMATION.md`. The program must call `host.driver` for
this; the `tools/new-project.sh` scaffold does.

- Keep one short plan for the critical path (start, the core loop once, quit), not a plan
  per feature. Features are tested at levels 1 and 2.
- Assert semantic values (`check` with `expect`), not pictures.
- Ask for pictures only on failure: `--shots DIR --shots-on failed`.
- A recorded human session can become the plan: `audit:plan()` in `docs/AUDIT_AND_CONTROL.md`.
- A real window receives real input. Run plans on a quiet display, or under
  `xvfb-run -a love . --drive plan.json` on a machine with no display.
- A real window's frame rate belongs to the desktop. When the window is hidden, covered or
  the screen is locked, the compositor may deliver only about one frame a second, and a plan
  takes many times longer than it does visible. Give a plan a `--timeout` that allows for
  it, and do not read a slow plan as a slow program.

### Level 4: screenshots are for design

A screenshot answers "does it look right", and nothing else should be asked of one. Take it
when the change is visual (a new screen, layout, theme, art, text fitting) or when the human
says something looks wrong.

| situation | capture |
|---|---|
| the program is running | `program_screenshot` (the dev console is hidden for the frame) |
| no program running | `love . --shot /abs/out.png`: one frame, written, exit |
| a state several steps in | a plan with one `shot` step at that point |
| the toolkit's stress pages (this repository) | `tools/visual.sh /tmp/ai-wright-visual` |

To keep level 4 cheap:

- **Decide the question before the capture.** "Is the HUD's timer clipped at 720 px wide?"
  is a question. "Check the screen" is not.
- **One frame per question.** Do not capture every step of a flow; capture the frame the
  question is about.
- **Read state for everything state can answer.** Pair the frame with `program_state` and look
  at the pixels only for what is not in the state.
- **Before and after, once each,** for a visual change. If nothing visual changed, do not
  capture at all.
- **Turn a finding into a level 2 test.** If the screenshot showed a label outside its
  button, fix it and assert the rects, so the next regression is caught in a millisecond
  instead of by an image.
- **Compare before you look.** `modules.core.imagediff` compares a capture with the last
  known-good one, on a worker, and reports how many pixels changed and the box they are in.
  Nothing changed: nothing to look at. Something changed: look at that box. Keep baselines
  beside the tests and replace one only when the look was *meant* to change.
- **A PNG nobody looked at is not evidence.** If you capture it, look at it, and say what
  you saw.

What to look for when you do look: text clipped or overflowing its box; controls
overlapping or misaligned; spacing that is not the theme's; contrast in both palettes; a
visible focus ring; the layout at the minimum window size; the empty, the very long and the
right-to-left case; overlays and modals above what they should cover.

## The loop

- **After each edit:** the one suite that covers it, with `program_test` or
  `love . --test <suite>`. This is the step that runs dozens of times, so it must be the
  sub-second one.
- **Before you report:** every suite (`love . --test`). If the change is visible, one
  screenshot, looked at.
- **Before a merge:** every suite, the critical-path plan, and a screenshot of each screen
  the branch changed (`docs/BRANCH_WORKFLOW.md`).

If a level 1 or 2 run takes more than a second, something in a suite is sleeping, reading
wall time or loading assets. Fix the suite; do not move the check up the ladder.

## How the pieces fit

| Piece | Path | Role |
|---|---|---|
| `Testkit` | `modules/core/dev/testkit.lua` | the `t` API, the report, and `Testkit.screen` |
| `Testing` | `modules/core/dev/testing.lua` | starts one worker thread per suite and collects reports |
| worker | `modules/core/dev/test_worker.lua` | loads a suite in a fresh Lua state and runs it |
| `TestRun` | `modules/core/dev/testrun.lua` | `love . --test`: discovery, the worker limit, output, exit code |
| `Dev` | `modules/core/dev/init.lua` | `program_test` and the TEST button, in the running program |
| spec runner | `modules/core/spec/run.lua` | `love . --spec`, the toolkit's own suites |

A report is plain data: `{ name, module, ok, passed, failed, skipped, ms, thread, cases =
{ { name, ok, error?, skipped? } } }`. `thread` says where the suite really ran: a suite
falls back to the main thread when the worker cannot be created, and the summary line counts
how many ran on workers. A worker that dies without reporting fails at once with its error;
one that hangs fails at `--timeout`.

There is no test-only input path anywhere in this ladder. A bot, a plan, an accessibility
action and a person all queue the same events, and a click resolves against the same zones.
That is what makes a headless pass evidence about the real interface.
