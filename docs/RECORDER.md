# Recorder: history that survives a restart

`modules/charts` keeps a series in memory: close the program and the last hour of temperatures is
gone. `modules/recorder` keeps it on disk. Each series is written as append-only segment files
of fixed-size binary records, with minute and hour rollups beside them so a week loads as fast
as a few minutes. Every disk operation runs on a worker thread (`docs/THREADING.md`): the frame
only buffers samples and collects results.

It is optional and separate from `modules/core`. A dashboard or tool that wants it copies
`modules/recorder` beside `core` (and `charts`, to draw what it loads).

## The quickest start

```lua
local Jobs = require("modules.core.jobs")
local Persist = require("modules.core.persist")
local Recorder = require("modules.recorder")

local jobs = Jobs.new()
local rec = Recorder.new({
  jobs = jobs,
  dir = assert(Persist.save_path("history")),       -- an absolute folder; a test passes a scratch one
  retention = { days = 30, bytes = 200e6 },          -- whichever limit is hit first
  flush_every = 5,                                   -- seconds between writes (default 5)
})

rec:push("room1", os.time(), 21.5)                 -- buffered; true, or false and why
rec:update()                                         -- every frame
rec:close()                                          -- on quit, before jobs:shutdown()
```

## From MQTT to a chart that survives a restart

A sensor publishes `home/<room>/temperature`. The reading enters the program as a command
(`docs/IOT.md`); the command's rule appends to the room's chart series and to the recorder. On
the next start the chart is prefilled from disk, so it opens with the past already drawn.

```lua
local Jobs = require("modules.core.jobs")
local Persist = require("modules.core.persist")
local MQTT = require("modules.iot.mqtt.client")
local Charts = require("modules.charts")
local Recorder = require("modules.recorder")
local Commands = require("modules.core.commands")

local jobs = Jobs.new()
local commands = Commands.new({ state = program })
local mqtt = assert(MQTT.new({ jobs = jobs, host = "192.168.1.10", client_id = "dashboard" }))
mqtt:subscribe("home/+/temperature")
local rec = Recorder.new({ jobs = jobs, dir = assert(Persist.save_path("history")), retention = { days = 30 } })

program.rooms = {}                                       -- room -> Charts.Series

local function room_series(room)
  local series = program.rooms[room]
  if not series then
    series = Charts.Series.new({ name = room, unit = "°C", capacity = 3600 })
    program.rooms[room] = series
    rec:load_into(series, { window = 3600 })         -- the last hour from disk, behind any live samples
  end
  return series
end

-- on start: every room recorded before, even if its sensor is quiet now
-- (rec:series() is known once the folder is open: check rec.ready, or call this from update)
local function prefill() for _, room in ipairs(rec:series()) do room_series(room) end end

-- the rule for the command: validate, then append to both
commands:define("reading", { apply = function(program, cmd)
  local value = tonumber(cmd.payload)
  if not value then return nil, "not a number" end
  local ok, why = room_series(cmd.room):push(cmd.t, value)
  if ok then rec:push(cmd.room, cmd.t, value) end
  return ok, why
end })

-- every frame, in update
jobs:update()
rec:update()
if rec.ready and not program.prefilled then prefill(); program.prefilled = true end
for _, e in ipairs(mqtt:receive()) do
  if e.type == "message" then
    local room = e.topic:match("^home/([^/]+)/temperature$")
    if room then commands:dispatch("reading", { room = room, payload = e.payload, t = os.time() }) end
  end
end

-- in the frame
Charts.line(ui, { id = "temps", rect = r, label = "temperatures", series = { program.rooms.room1 }, window = 3600 })

-- on quit
rec:close(); mqtt:close(); jobs:shutdown()
```

Use a clock that survives a restart (`os.time()`, or the device's own timestamp) for anything
recorded: program time starts again at zero, and a time older than what is on disk is refused.

## API

| Call | What |
|---|---|
| `Recorder.new{jobs, dir, retention, flush_every, flush_samples, span, rollups, timeout, clock, max_buffered, log}` | Open (on a worker) or create a recorder folder. `retention = { days or seconds, bytes }`; `flush_samples` (default 4096) also triggers a write; `span` seconds per segment file (default 86400); `rollups` bucket widths (default `{ 60, 3600 }`, `false` for none; each must divide `span`); `max_buffered` unwritten samples a series keeps while writes fail (default 100000); `log(event, fields)` reports dropped samples (default `modules.core.log.warn`). `rec.ready` turns true when the folder has been read. |
| `rec:push(name, t, v)` | Buffer one sample. Returns `true`, or `false` and why. Samples pushed before `ready` are held and checked when it is. |
| `rec:update()` | Once per frame: pumps `jobs`, collects a finished disk job, starts the next, flushes when due. |
| `rec:flush()` | Write what is buffered now (queued; does not block). |
| `rec:query{series, t0, t1 \| window, resolution, points, into, field}` | A handle `{ done, ok, result, error }`. `resolution` is `"raw"`, a rollup width (`60`, `3600`), or `"auto"` (default): the finest whose point count over the range is at most `points` (default 2000), counting raw as one sample a second. `window` means the last `window` seconds up to the series' newest sample. `into` is a charts Series (or anything with `push(t, v)`) to fill; `field` picks `"mean"` (default), `"min"` or `"max"` for a rollup. |
| `rec:load_into(series, {window, series, resolution, points, field})` | Prefill a charts Series, typically on start. The name defaults to `series.name`; `points` to its capacity. Samples the Series already holds are kept, after the loaded ones. |
| `rec:series()`, `rec:info(name)` | Recorded names, sorted; one series' `{ last_t, first_segment, segments, bytes, pending }`. |
| `rec:stats()`, `rec:bytes()` | Counters (`pending`, `written`, `flushes`, `rejected`, `repaired`, `rebuilt`, `dropped`, `stale`, `bytes`, `last_flush_seconds`, `error`, ...); bytes on disk. |
| `rec:close(timeout)` | The last write, waited for (default 5 s). Quit only: it blocks. Returns true when everything was written. |

A query result is plain arrays: raw `{ resolution = "raw", t = {}, v = {}, count }`; rollup
`{ resolution = 60, t = {bucket starts}, min = {}, max = {}, mean = {}, samples = {}, count }`;
both with `series`, `t0`, `t1`, `bytes`, `read_seconds`, `decode_seconds`. The records cross from
the worker as one `love.data` ByteData and are decoded on the main thread (through the FFI where
LuaJIT has it, `docs/NATIVE.md`, else `love.data.unpack`).

## The rules it keeps

- **Order.** Per series, a sample older than the newest one pushed or on disk is refused
  (`"time went backwards"`, counted in `stats().rejected`); an equal time is kept, as
  `charts.series` does. Times and values must be finite numbers. Series have independent clocks.
- **One disk job at a time,** in the order asked. A query therefore never races a write: when it
  starts, every sample is on disk or still buffered, and its result is the disk records followed
  by the buffered ones (and, for a rollup, the buckets not yet written).
- **Names are made safe.** A series name becomes a folder of lower-case letters, digits, `-` and
  `_`, at most 48 characters, plus a hash of the name whenever that changed anything:
  `"room1"` stays `room1`, `"Home/Room1"` becomes `home_room1-889eb723`. The real name is
  kept in the manifest.
- **Crash-safe.** The manifest is replaced atomically (`modules.core.fileio`) and written
  *before* the records it lists, so a listed segment can be missing or short, never present and
  unlisted. A file whose last record was half written (the process died mid-append) is read
  without the torn tail, and the next append rewrites it without it (`stats().repaired`). Rollups
  are derived data: on open, any bucket after the last one written is rebuilt from the raw
  records, so a crash, or the bucket still filling at `close`, never leaves them out of step.
  There is no fsync: a power cut can lose what the OS had not written yet; the format detects
  the damage, it cannot undo it.
- **Retries do not duplicate.** A write that fails or times out puts its samples back and is
  retried with the next flush. Every write carries each file's length as of the last write
  confirmed on the main thread, and the worker drops anything past it before appending, so
  records a timed-out attempt did write are replaced, not repeated (`stats().stale`, in bytes).
  A timed-out job is cancelled and stops before its next file; only an append already under way
  when its retry starts can still land twice.
- **Bounded while the disk fails.** A series keeps at most `max_buffered` unwritten samples;
  past that the oldest are dropped (a sixteenth of the limit at a time), counted in
  `stats().dropped`, and reported once per write attempt as a `recorder_dropped` log event
  `{ series, dropped, max_buffered, error }`.
- **Retention** runs after each write: segments wholly older than `seconds` before the series'
  newest sample go, then the oldest segments of any series until the total is under `bytes`. A
  series' newest segment is never deleted. The manifest drops them first, then the files go.

## On disk

```text
<dir>/recorder.json             { format = "ai-wright.recorder", version = 1, span, series = [{ name, dir, segments }] }
<dir>/<safe>/<start>.raw        raw records of the segment that starts at <start> (a multiple of span)
<dir>/<safe>/<start>.r60        minute rollup of the same span
<dir>/<safe>/<start>.r3600      hour rollup
```

Every segment file is a 16-byte header, `"AILREC01"`, uint32 record size, uint32 resolution
(0 raw, else the bucket width), then little-endian records:

| Kind | Record | Bytes |
|---|---|---|
| raw | float64 t, float64 value | 16 |
| rollup | float64 bucket start, float64 min, max, sum, count (mean = sum / count) | 40 |

Buckets start at multiples of their width (`floor(t / w) * w`), so one sample lands in the same
bucket on every run. A segment's span is read from the manifest; changing `span` later does not
reshape files already written.

## Cost

`push` costs well under a microsecond a sample, and an idle `update` a few microseconds. What the
main thread pays grows with the batch: starting a write copies it to the worker (about 10 ms for a
whole day of one-second samples at once, so keep `flush_samples` in the thousands), and a query
result is decoded on the main thread. A sample takes under 17 bytes on disk, rollups included.
`love tools/recorderbench`, from the repository root, times these on your machine.

So: query a long range at a rollup (`resolution = "auto"` does), and prefill a chart with a
window it can show. A day of raw seconds decodes in about a millisecond; a month of raw seconds
costs tens of milliseconds on the main thread, a month of minutes a couple.

## Not here

- A database: no tags, no queries across series, no joins. A series is a name, times and values.
- Inserting into the past. History is appended in time order; a late sample is refused.
- Rewriting history (editing or deleting single samples). Retention deletes whole segments.
- Compression. Records are fixed-size so a range is found by binary search without decoding.
