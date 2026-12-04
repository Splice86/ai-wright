# Proc: run another program and know how it went

`modules/proc` runs an external program (a command-line tool, a script, a flasher, `git`) from
Lua and tells you exactly how it ended. The arguments are a list that no shell reads, every run
has a time limit, ending a program ends everything it started, and its output is kept up to a
limit. It calls the C library (`posix_spawn`, `poll`, `waitpid`) through LuaJIT's FFI: nothing to
compile.

It is optional and separate from `modules/core`. A program that wants it copies `modules/proc`
beside `core`. It runs on Linux only (see "Platforms"); elsewhere `proc.available()` says so and
nothing is started.

## The quickest start

Waiting for a program blocks, so in a program with a window it runs on a worker
(`THREADING.md`):

```lua
local Jobs = require("modules.core.jobs")
local jobs = Jobs.new()

local job = jobs:run("modules.proc", "run", { argv = { "git", "status", "--short" }, cwd = dir, timeout = 20 })

-- every frame
jobs:update()
if job.done then
  local result = job.ok and job.result
  if result and result.ok then show(result.out)
  elseif result then report(result.status, result.message, result.err)
  else report("job failed", job.error) end
end

-- on quit
jobs:shutdown(5)
```

Or start it on the main thread and look in on it every frame. `poll()` never waits:

```lua
local proc = require("modules.proc")

local handle, failed = proc.start({ argv = { "rsync", "-a", from, to }, timeout = 600 })
if not handle then report(failed.message) end

-- every frame
local result = handle:poll()          -- nil while it runs
if result then finished(result) end

-- the person pressed Cancel
handle:kill()                         -- keep polling: the result says "cancelled" once it has ended
```

In a tool or a test with no frame to keep, `proc.run` waits for the end:

```lua
local result = proc.run({ argv = { "sort" }, input = "pear\napple\n" })
print(result.out)                     -- "apple\npear\n"
```

## API

| Call | What |
|---|---|
| `proc.available()` | `true`, or `false` and why programs cannot be run here (not Linux, an architecture not checked, a C library without `posix_spawn`). |
| `proc.run(options, context)` | Start the program and wait for its end. Returns a result. `context` is what `modules.core.jobs` passes a job: when `context.cancelled()` turns true, the program is ended as by `kill`. |
| `proc.start(options)` | Start the program and return a handle at once. When it cannot be started: `nil` and a result with status `"not_started"`. |
| `handle:poll(wait)` | Move bytes, enforce the time limit and look for the end, waiting at most `wait` seconds (default 0). Returns the result once the program has ended, the same result on every later call, and `nil` until then. |
| `handle:wait()` | Poll until the end and return the result. With `timeout = false` this waits as long as the program runs. |
| `handle:kill()` | Ask the program and everything it started to end: SIGTERM now, SIGKILL after `grace`. Returns at once; the result comes from `poll` or `wait`. Does nothing once it has ended. |
| `handle:close()` | `kill`, then `wait`; returns the result. Safe to call again. It can wait `grace` + 5 seconds, so not in a frame. |
| `handle:running()` | `true` until the result is in. |
| `handle.pid` | The program's process id, which is also its process group's id. For display and logs. |

**The time limit, the input and `on_output` only advance while the handle is polled** (by `poll`,
`wait`, `close`, or `proc.run`). A handle nobody polls is not ended at its time limit.

Options that cannot be right raise at the call, with a message starting `proc:`: no `argv`, a
hole or a non-string in it, a NUL byte, an unknown option name (a typo such as `timout`), a
negative time, `poll` given something other than a number of seconds. They are mistakes in the
program. Everything that can happen at run time comes back as a result.

## Results

A result is plain data (it crosses a thread channel as it is):

| Field | What |
|---|---|
| `status` | How it ended; see below. |
| `ok` | `true` only for `"exited"` with code 0 (and no `on_output` error). Everything else is `false`. |
| `code` | The exit code, when it exited (also with `"timed_out"` and `"cancelled"` when it caught the signal and exited). |
| `signal` | The number of the signal that ended it, when one did (9 is SIGKILL, 15 SIGTERM). |
| `out`, `err` | What it wrote to stdout and stderr, each up to `max_output` bytes. |
| `out_truncated`, `err_truncated` | `true` when it wrote more than was kept. |
| `unread_input` | `true` when it ended, or closed its stdin, before taking all of `input`. |
| `still_running` | `true` when it had not ended 5 seconds after SIGKILL (see "How a program is ended"). |
| `ms` | Milliseconds from the start until the end was noticed. |
| `message` | One line saying what happened. It names the program (`argv[1]`) and, when it could not start, the working directory; never the other arguments. |

| `status` | Meaning |
|---|---|
| `"exited"` | It ended on its own with `code`. Only code 0 is `ok`. |
| `"signalled"` | Something other than this module killed it with `signal` (it crashed, or another process signalled it). |
| `"timed_out"` | It ran past `timeout` and was ended. |
| `"cancelled"` | `kill`, `close`, or a cancelled job ended it. |
| `"not_started"` | It never ran: no such program, not executable, no such working directory, out of processes. `message` says which. |
| `"lost"` | It ended, but something else in this process collected its exit status first, so how it ended is unknown (see "Threads"). |

What a status proves:

- **Only `ok` means success.** A program ended for time or on request is never `ok`, even if it
  caught SIGTERM and exited 0: the status says why it ended, and `code` says what it said.
- **`"timed_out"` and `"cancelled"` do not mean nothing happened.** The program ran until it was
  stopped and may have done part of its work. For a tool whose actions cannot be undone, treat
  them as "unknown state", not as "not done".
- **A program that had already ended is reported as it ended.** `kill` first collects an exit
  that has happened; if there is one, that is the result (`"exited"`, code 0, `ok`), not
  `"cancelled"`.
- **`still_running = true`** comes with `"timed_out"` or `"cancelled"` and means the program had
  not ended five seconds after SIGKILL. Only a process stuck in the kernel (in a driver, on a dead
  network mount) does that. Nothing more is known about it. If it ever ends it is collected by a
  later `proc.start` on the same thread, or by the system once this process has exited.

## Options

| Option | Default | What |
|---|---|---|
| `argv` | required | `{ program, argument, ... }`, strings. Each argument reaches the program exactly as given: no shell, so no quoting, globbing or `$` expansion. A program with no slash is looked up on **this process's** `PATH` (not the one in `env`); one with a slash is a path, relative to `cwd` when that is given. |
| `timeout` | `30` | Seconds before it is ended (`"timed_out"`). `false`: no limit. |
| `grace` | `2` | Seconds between SIGTERM and SIGKILL. `0` kills at once. |
| `cwd` | this process's | Its working directory. Needs glibc 2.29 or newer; with an older C library the run is `"not_started"`. |
| `env` | none | `{ NAME = "value", OTHER = false }`: set `NAME`, remove `OTHER`, on top of this process's environment. |
| `clear_env` | `false` | `true`: start from an empty environment; only `env` is set. |
| `input` | none | A string written to its stdin, which is then closed. Without it stdin is empty (at end of file), so a program that reads stdin does not wait. |
| `max_output` | `1048576` | Bytes kept of each of stdout and stderr, a whole number. The rest is read and dropped, so the program never blocks on a full pipe. |
| `on_output` | none | `function(stream, text)`, `stream` being `"out"` or `"err"`, called from `poll` with each piece as it arrives, all of it, past `max_output` too. It may call `handle:kill()`; `wait` and `close` raise there. An error in it is caught: the program is still seen to its end, `ok` is `false`, and `message` ends with the error. |

```lua
proc.run({
  argv = { "sh", "-c", "printf '%s' \"$TOKEN\" | wc -c" },
  env = { TOKEN = token, LANG = false },
  timeout = 5,
})
```

A function cannot cross a thread channel, so `on_output` is for `proc.start` on the thread that
polls; `jobs:run` refuses it ("job args are not plain data").

## How a program is ended

The program starts as the leader of a process group of its own, so that it and everything it
starts can be signalled together. At its time limit, or on `kill`:

1. The group gets SIGTERM, and SIGCONT so that a stopped program can act on it.
2. After `grace` seconds, if the program has not ended, the group gets SIGKILL, again every 100 ms.
3. When the program has ended, the group gets SIGKILL once more at once, so whatever it started
   that ignored SIGTERM goes too.
4. If the program has still not ended 5 seconds after the first SIGKILL, the wait stops: the
   result has `still_running = true`. The process is kept to be collected later, so its number is
   never reused while this module could still signal it.

So a run with a time limit ends within about `timeout + grace + 5` seconds of starting, however
the program behaves, while it is polled.

A program that **exits on its own** is not followed further: anything it left running in the
background stays running (a daemon it meant to start). If that leftover still holds stdout or
stderr open, output is read for 200 ms more and then the pipes are closed.

What the group does not reach: a program that moves itself to a new group or session (`setsid`,
a daemon that detaches) is not ended with the rest.

## Output and input

- stdout and stderr are pipes; up to `max_output` bytes of each are kept, and everything after
  is read and dropped (`out_truncated`, `err_truncated`). One poll reads at most 1 MiB from each,
  so a program that never stops writing cannot hold a frame, or its own time limit.
- stdin is a UNIX socket, not a pipe: when the program stops reading, writing to it fails
  without raising SIGPIPE in this process. A program that checks what its stdin is (`isatty`,
  `S_ISFIFO`) sees a socket. Input is written as the program reads it, while output is read, so
  inputs and outputs much larger than a pipe's buffer flow both ways.
- Bytes are bytes: no line splitting, no decoding. `on_output` pieces do not follow lines.

## With a frame loop

```lua
local Screen = {}

function Screen.start(dir)
  Screen.handle, Screen.failed = proc.start({
    argv = { "sh", "-c", "for i in 1 2 3; do echo step $i; sleep 0.1; done" },
    cwd = dir, timeout = 5,
    on_output = function(stream, text) Screen.log = (Screen.log or "") .. text end,
  })
end

function Screen.update()
  local handle = Screen.handle
  if not handle then return end
  local result = handle:poll()                 -- never waits: microseconds
  if result then
    Screen.handle, Screen.result = nil, result
    commands:dispatch("tool_finished", { status = result.status, code = result.code })
  end
end

function Screen.leave()
  if Screen.handle then Screen.handle:kill() end -- keep calling update until it has ended
end
```

A result that changes program state enters it as a command (`THREADING.md`, rule 3). `poll()`
with no argument costs a few system calls. Do not call `wait` or `close` in a frame: they wait.

## With jobs

`proc.run` is shaped as a job function (`args, context`), so `jobs:run("modules.proc", "run",
options)` runs it on a worker and the result comes back as `job.result`. `jobs:cancel(job)` ends
the program (the worker checks about every 50 ms), and so does the job's own timeout.

- **Give the job a longer timeout than the program.** A job times out at 60 seconds by
  default; set the job's `timeout` above the program's `timeout + grace + 5`, or the job fails
  first (the program is still ended).
- **Several workers can run programs at once.** Each worker has its own Lua state, and every
  descriptor this module opens is close-on-exec, so a program started on one thread never holds
  another's pipes.
- **`jobs:shutdown(wait)` before quitting**, with `wait` longer than `grace`. A program a worker
  is running when the host quits without shutting the pool down is **not ended**: it is left
  running on its own.

## Quitting, reloading and lost handles

- A handle that is garbage collected while its program runs SIGKILLs the program's group and
  collects it (waiting at most 100 ms; a process that does not end by then is collected later).
  This also happens on quit and on `love.event.quit("restart")`, when LÖVE closes the Lua state.
  The collector may take a while to free a handle: `kill` or `close` what you are done with.
- A live reload that rebuilds the state holding a handle drops the handle: its program is ended
  when the collector gets to it. Keep handles in state that survives the reload, or close them in
  the rebuild.
- If this process dies without closing its Lua state (a crash, SIGKILL, a power cut), nothing
  ends its programs: they keep running on their own.

## Threads

- `proc.run` blocks; `proc.start` and `poll()` do not. On the main thread use `start` and `poll`;
  on a worker, `run`.
- A handle belongs to the Lua state that made it. Do not share one between threads (it cannot be
  sent anyway).
- This module collects only its own programs' exits, by process id. Nothing else in the process
  may collect them first: no `waitpid(-1)` or `wait()` from other native code, and SIGCHLD must not
  be set to be ignored. If something does, the result is `"lost"` and the group is not signalled
  again (its number may already belong to another process). LÖVE, `io.popen` and `os.execute` do
  none of this.

## Safety and secrets

- **No shell.** `argv` is passed as it is. Only use `{ "sh", "-c", script }` with a script you
  wrote; never build one from data.
- **Arguments are public.** Any user on the machine can read a running program's arguments
  (`ps`, `/proc/PID/cmdline`). Pass a password or token in `input` or `env`, never in `argv`. Its
  environment is readable by the same user and root (`/proc/PID/environ`); `input` is not visible
  to others.
- **The environment is inherited** by default, with whatever secrets this process holds in it.
  For a program you do not trust, use `clear_env = true` and set only what it needs.
- **The module never logs.** Arguments, environment, input and output may hold secrets. A result
  holds the program's output: log `status` and `message` rather than the whole result.
- **Descriptors.** The child gets its three streams. With glibc 2.34 or newer every other
  descriptor of this process is closed in the child; with an older C library, descriptors not
  marked close-on-exec (a file opened with Lua's `io.open`, for one) are inherited.
- **Signals.** In the child every signal is back at its default and none is blocked, whatever
  the host set.

## Platforms

| System | State |
|---|---|
| Linux x86-64, glibc | Tested: glibc 2.43, LÖVE 11.5. |
| Linux arm64, 32-bit ARM, 32-bit x86 | Every declaration and constant checked against the kernel's and glibc's headers for these; not run. On a 32-bit system the clock uses the C library's original `clock_gettime` (32-bit `time_t`), which is correct for a monotonic clock. |
| Older glibc (Raspberry Pi OS 10 has 2.28, 11 has 2.31) | Works with less: `cwd` needs 2.29 (before it, a run with `cwd` is `"not_started"` with a message saying so); closing inherited descriptors needs 2.34. Not run. glibc before 2.24 may report a program that cannot be executed as started, exiting with code 127. |
| musl | Should work (it has `posix_spawn`, the `cwd` call since 1.1.24, not the descriptor closing); not run. |
| Linux on other architectures (MIPS, SPARC, PowerPC, ...) | Refused by `proc.available()`: some of the constants differ there and have not been checked. |
| macOS, Windows, BSDs | Not supported: `proc.available()` is `false` and every `start` is `"not_started"`. |

## Limits

- No shell, pipelines or redirection: run `sh -c` with a fixed script for that, or chain results
  in Lua.
- No terminal: its streams are pipes and a socket. If this process was started from a terminal,
  a program can still open `/dev/tty` (a password prompt does), but as a background process group
  it is stopped when it reads from it, and stays stopped until its time limit.
- No user, priority or resource-limit changes; no detaching a program to outlive this one.
- Output is held in memory up to `max_output` per stream; stream larger output through
  `on_output` and keep `max_output` small.
- `ms` and the time limit are as precise as the polling: within about 50 ms in `proc.run`, a
  frame with `poll()`.
- Reading the inherited environment is not synchronised with `setenv` on another thread (LÖVE
  does not call it).

## Testing

```sh
love . --test modules.proc.tests.proc_suite
```

`modules/proc/tests/proc_suite.lua` runs ordinary system programs (`sh`, `cat`, `printf`, `env`,
`yes`, `sleep`, `head`): arguments with spaces, quotes, `$`, newlines and UTF-8 arriving intact;
programs that cannot be started; every option, and options that must raise; the working
directory and the `PATH` lookup; environment changes and clearing; input of 3 MB going in while
it comes out byte for byte; a program that ignores its input; output past the limit; time limits,
grace, a program that ignores SIGTERM, a stopped program, one that catches SIGTERM and exits 0;
grandchildren that ignore SIGTERM; a background child left running; signals and descriptors in
the child; start, poll, kill and close; a thrown-away handle; `on_output`, one that raises, one
that calls `close`; 40 programs at once; and runs on 4 workers at once, and cancelled, through
`modules.core.jobs`.

Two cases cannot be made with real programs and are played by replacing the posix layer for one
process id: a program that outlives SIGKILL (`still_running`, collected later), and an exit
collected by something else (`"lost"`, no further signal). It runs on a worker thread like other
suites and takes about 10 seconds.
