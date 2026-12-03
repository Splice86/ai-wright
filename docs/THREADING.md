# Threads: keep the frame free

The main thread has one job: the frame. It reads input, steps the simulation and draws,
sixty times a second, and the human feels every millisecond it is late. Everything that
can run somewhere else, should.

**The rule: if work can take more than a millisecond or two, does not need the window, and
does not have to finish this frame, it runs on a worker.** Start it, keep playing, collect
the result later.

## What goes where

| Work | Where |
|---|---|
| reading input, the simulation step, drawing | main thread |
| anything that calls `love.graphics`, `love.window`, `love.keyboard`, `love.mouse`, `love.joystick`, `love.touch` | main thread: LÖVE allows these nowhere else |
| network requests: an LLM, a web API, a server | worker, always. A socket can stall for seconds |
| saving and loading: encode, compress, write | worker |
| decoding images and audio (`love.image.newImageData`, `love.sound.newSoundData`) | worker; create the `Image`/`Source` from the result on the main thread |
| generating a level, a texture's pixels, a mesh's vertices | worker |
| a long path search, a flow field, an AI plan | worker |
| validating content, building indexes at load | worker |
| tests | workers (`love . --test`) |
| a rule that takes microseconds | main thread: sending it away costs more than doing it |

With `modules.core.jobs`, a job on a warm pool takes a fraction of a millisecond from start to
result; the first job, which starts a worker, about a millisecond, so use the pool rather than a
thread per job. Tables sent as arguments are copied (a 100,000-number table costs around ten
milliseconds); the same data as a `love.data` ByteData is shared and costs a small fraction of
that.

So the break-even is small: anything over about a millisecond is worth moving, and large
data moves as a ByteData, not a table.

## How

Use `modules.core.jobs`. It keeps a pool of workers and gives every slow operation the
same shape: **start, poll, collect.**

```lua
local job = jobs:run("modules.program.gen.cave", "generate", { seed = 7, width = 128, height = 96 })

-- every frame
jobs:update()
if job.done then
  if job.ok then commands:dispatch("install_level", { level = job.result }) else report(job.error) end
end
```

A long job reports progress and can be cancelled:

```lua
-- modules/program/gen/cave.lua: a pure module
function M.generate(args, ctx)
  for row = 1, args.height do
    if ctx.cancelled() then return nil end
    -- ... build the row ...
    ctx.emit({ row = row })                       -- a progress bar, a streamed token
  end
  return level
end

local job = jobs:run(module, "generate", args, { on_progress = function(p) bar = p.row / height end })
jobs:cancel(job)                                  -- the player left the screen
```

API: `Jobs.new({ threads = n })`, `run`, `update`, `cancel`, `wait` (loading screens and
tests only), `reload` (after a live reload), `shutdown` (before quitting), `stats`.

## The rules

1. **Never block the main thread.** No `sleep`, no blocking socket read, no `io.popen` read
   of a slow process, no `jobs:wait` during play. If you are waiting for something, you are
   polling it once per frame.
2. **A thread shares nothing with the program.** It is a separate Lua state: it cannot see the
   program's variables, and a table sent to it is a copy. That is a feature. Write the work as
   a pure module with plain data in and plain data out. Code that follows the module rules
   in `AGENTS.md` already qualifies; code that reaches for a global does not, and is the
   thing to fix.
3. **A worker's result enters the simulation as a command, at a defined point.** A result
   arrives on whatever frame the worker happens to finish. If it changed state the moment
   it arrived, a replay would differ from the original run. Dispatch a command with the
   result instead: the command log records *what* arrived and on which tick, so the replay
   applies the same thing at the same step without running the worker at all.
4. **The simulation step itself is single-threaded and ordered.** Do not run two systems
   that touch the same state in parallel. Parallelism goes *around* the step: independent
   chunks, batched requests, preparation for a later frame.
5. **Big data is a ByteData, not a table.** LÖVE objects cross threads by reference. One
   writer at a time: a worker fills it and hands it over; nobody reads while it writes.
   Typed access is in `NATIVE.md`.
6. **Only the main thread touches the window.** Decode on a worker, upload on the main
   thread. A worker needs `require("love.image")` or `require("love.sound")` first: a thread
   starts with only `love.thread`, `love.data` and `love.filesystem` (the job worker adds
   `love.timer` and `love.math`).
7. **Bound it.** Every job has a timeout. Cancel what is no longer wanted (the unit died,
   the screen closed, a newer request replaced it). Do not queue a request per unit per
   frame: batch them, or keep at most one in flight per requester.
8. **Fail in the open.** A failed job has `job.error`; report it or retry it. A worker
   that never answers fails at its timeout rather than hanging the program.
9. **Stop the threads before LÖVE stops.** Call `jobs:shutdown()` on quit and before a
   restart. A thread still running when LÖVE restarts can stop it from starting again.
10. **Show that something is happening.** If the human is waiting on a worker (a level, a
    reply from a model), draw progress from what the job emits. Never fake it with a timer.

## What it looks like in a program

- **A reply from a language model.** The request runs on a worker and emits tokens as they
  stream in; the dialogue box draws them from `on_progress`; when the reply is complete it
  becomes a command (`npc_said`), so a replay shows the same line without calling the model.
- **A crowd finding its way.** One job builds a distance field for the goal; every unit
  reads it for many frames. Not a path search per unit per frame.
- **A save.** The snapshot on the main thread (it must be one consistent moment), then
  encode and write on a worker. The program does not hitch. `modules.core.saves` does exactly
  this.
- **Loading.** Decode a few assets per job; draw the bar from the counts; create the GPU
  objects on the main thread as results arrive.

## When not to

- The work is cheaper than the round trip (well under a millisecond).
- It needs the window.
- The result is needed in this very step, in order, by the simulation.
- It only *looks* slow. Measure first (`PERFORMANCE.md`).

## Testing threaded code

The function a job runs is a pure module, so its suite calls it directly, with a small
`ctx` of its own: no thread is needed to test the logic. `Jobs.new({ threads = false })`
runs every job inline with the same API, which makes code that *uses* jobs deterministic
in a suite. Suites themselves already run on workers (`TESTING.md`).
