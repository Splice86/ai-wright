# Video: live streams in a program or a tool

`modules/video` shows live video: an IP camera over RTSP first, and anything else ffmpeg can
open (an MJPEG feed over HTTP, a webcam at `/dev/video0`, a file). It is optional and separate
from `modules/core`. A program or a tool that wants it copies `modules/video` into its own
`modules/`; one that does not carries nothing.

It needs the **`ffmpeg` program** on the PATH (or `ffmpeg = "/path/to/ffmpeg"`). Nothing is
linked into LÖVE: ffmpeg runs as a child process and hands over raw pixels on a pipe. It runs
on Linux, and should on macOS and the BSDs (it needs `sh` and `kill`); Windows is not
supported.

## The shape of it

```text
camera ── RTSP ── ffmpeg ──stdout: raw RGBA──  Feed (worker thread)  ──Channels──  Stream (main thread) ── widget
                  decode, fps limit, scale      whole frames into pooled          update(): newest frame
                  stderr -> private log         ImageData, latest only,           -> one Image, replacePixels
                                                reconnect with backoff            status, stall watchdog
```

- **The frame never waits on the camera.** ffmpeg and the reading live on a worker thread
  (`docs/THREADING.md`). The program calls `stream:update()` once per frame and gets the newest
  picture there is, or none.
- **Latest frame only.** At most one frame waits for the program. A program that looks away for a
  second gets the picture from *now* when it looks back, not a second of backlog.
- **No allocation per frame.** Three ImageData buffers go round between the worker and the
  program; the GPU texture is made once and refilled with `Image:replacePixels`.
- **ffmpeg scales and limits the rate**, so the program gets exactly `width` x `height` at no
  more than `fps`, whatever the camera sends. Ask for the size you will draw at.

## The quickest start

```lua
local Jobs = require("modules.core.jobs")
local video = require("modules.video")

local jobs = Jobs.new()
local cam = assert(video.Stream.new({
  jobs = jobs,
  url = "rtsp://viewer:" .. settings.camera_password .. "@192.168.1.64:554/Streaming/Channels/102",
  width = 640, height = 360, fps = 15,
}))

function love.update(dt)
  jobs:update()
  for _, e in ipairs(cam:update()) do
    log:info("camera", { state = e.type, reason = e.reason })   -- no URL in events, ever
  end
end

-- in the screen's draw, between ui:begin_frame and ui:end_frame
video.widget(ui, { id = "cam:door", rect = r, stream = cam, fit = "contain" })

-- leaving the screen, and before jobs:shutdown() on quit
cam:close()
```

The widget draws the newest frame fitted to the rect (`"contain"` letterboxes, `"cover"` fills
and crops, `"stretch"`), or a panel saying `connecting…` or `offline: connection refused
(retry in 4s)`. A stalled stream keeps its last frame with "stalled" over it, so a frozen camera
is not mistaken for a still scene. Its zone has role `image`, a label (the URL with credentials
hidden, or `alt`), and a value such as `playing 640x360`, so a plan can check a camera
is live without looking at pixels:

```json
{ "action": "check", "target": "id=cam:door", "expect": { "value": "playing 640x360" } }
```

To draw the picture yourself, `cam:image()` is a love `Image` (nil before the first frame).

## API

| Call | What |
|---|---|
| `video.Stream.new(opts)` | start; returns the stream, or nil and why. See the options below |
| `stream:update()` | take the newest frame and what happened; returns events, in order. Once per frame |
| `stream:image()` | the newest frame as a love `Image`, updated in place; nil before the first |
| `stream:imagedata()` | the newest frame's pixels (`ImageData`, RGBA); valid until the next `update` |
| `stream:status()` | `{ state, label, width, height, fps, source, reason, retry_in, frames, dropped, seq }` |
| `stream:describe()` | one line: `playing 640x360`, `offline: connection refused (retry in 2s)` |
| `stream:close()` | stop: ffmpeg is killed at once; the worker ends. Safe twice |
| `video.widget(ui, o)` | `id`, `rect`, `stream`, `fit`, `alt`, `tint` |
| `video.snapshot(jobs, opts)` | a job for one frame: `job.result = { width, height, data = ImageData }` or `{ error }` |

**States**: `connecting` (ffmpeg is starting or the camera has not sent a picture yet),
`playing`, `stalled` (no frame for `stall_after` seconds), `offline` (`reason`, `retry_in`;
it will try again), `closed` (`reason`: "closed", "ffmpeg is not installed ...", a refused
password, or the end of a stream with `reconnect = false`). `update()` returns an event of the
same name for each change; `playing` carries `width`, `height`, the asked `fps` and `source`
(`{ width, height, fps, codec }` as ffmpeg read it from the camera). `status().fps` is the
measured rate.

**Options**: `url` (rtsp://, rtsps://, http(s)://, a file path, `/dev/videoN`) or `input` (a
list of ffmpeg input arguments, used verbatim: `{ "-f", "lavfi", "-i", "testsrc" }`);
`width`, `height` (required: the frame size ffmpeg scales to); `fps` (a limit); `transport`
(`"tcp"` default, or `"udp"`, for RTSP); `input_options` (more arguments before `-i`);
`realtime` (read a file at its own pace; default on for files); `ffmpeg` (the program);
`label`; `stall_after` (default 3 s); `restart_after` (default 15 s: no frame for this long,
connecting or stalled, and ffmpeg is killed and started again); `reconnect` (default true),
`reconnect_min`, `reconnect_max` (default 1 and 30 s, doubling); `upload = false` (never make
an Image).

## Cameras: URL shapes

These are common shapes, as examples; check the camera's manual. Most cameras have a main
stream (full resolution) and a sub stream (small, cheap): **use the sub stream** unless the
picture fills the screen. Decoding a 4K main stream to draw it in a 320-pixel tile wastes a
core.

| Camera | Main stream | Sub stream |
|---|---|---|
| Hikvision (and many OEMs) | `rtsp://user:pass@IP:554/Streaming/Channels/101` | `.../Streaming/Channels/102` |
| Reolink | `rtsp://user:pass@IP:554/h264Preview_01_main` | `.../h264Preview_01_sub` |
| Dahua / Amcrest | `rtsp://user:pass@IP:554/cam/realmonitor?channel=1&subtype=0` | `...&subtype=1` |
| MJPEG over HTTP (ESP32-CAM, many webcams) | `http://IP:81/stream` | |
| A webcam on this machine | `/dev/video0` | |
| A file (loops by reconnecting) | `clips/door.mp4` | |

A password with `@`, `:` or `/` in it must be percent-encoded in the URL (`@` is `%40`).

RTSP runs over TCP by default (`-rtsp_transport tcp`): over UDP a lost packet is a smeared
frame, and many networks drop UDP. Set `transport = "udp"` only for a camera that cannot do TCP.

## Credentials

- **Never in a log or an event.** The stream's `label` and every reason are redacted:
  `rtsp://admin:pw@10.0.0.5/x` becomes `rtsp://***@10.0.0.5/x`, and query parameters that look
  secret (`password=`, `pwd=`, `token=`, ...) become `***`. ffmpeg's own messages, which
  repeat the URL, are redacted before they leave the worker. `video.Ffmpeg.redact(text)` is
  there for anything you log yourself.
- ffmpeg's stderr goes to a new file in a fresh directory only this user can enter
  (`mktemp -d`, mode 0700, created with `umask 077`), trimmed to 64 KB, and deleted with its
  directory when ffmpeg ends. If the program is killed before it can close the stream, that
  directory (`$TMPDIR/ai-wright-video.*/`) is left behind.
- A wrong password stops the stream (`closed`, "the camera refused the user name or password
  (401)") instead of retrying: many cameras lock the account after a few failed logins.
- **Limitation: the URL, password included, is on ffmpeg's command line**, and on Linux any
  local user can read a process's command line (`ps`, `/proc/<pid>/cmdline`) while it runs.
  ffmpeg has no way to take an input URL from a file or from stdin (its `-/option file` form
  does not apply to `-i` or to protocol options such as `headers`, as of ffmpeg 7.1). On a
  machine you share, give the program a **view-only camera account**, or mount `/proc` with
  `hidepid=2`. Keep the password out of the program's files: load it with the program's settings or
  credentials store, never in content or code.

## Stopping, failures and reconnecting

- `close()` kills ffmpeg (SIGKILL; its output is being thrown away) from the main thread, so a
  worker blocked in a read returns at once; the worker reaps the process. The suite checks with
  `pgrep` that no ffmpeg is left, after `close()`, after `jobs:shutdown()` without a close, and
  after a kill. If the program itself dies, ffmpeg's next write fails on the broken pipe and it
  exits; an ffmpeg still waiting on a silent camera exits at its own 5 s socket timeout.
- **Unreachable** (refused, timed out, unknown host, 404) and **the stream ended** are
  `offline` with `retry_in`, retried with backoff 1, 2, 4 ... 30 s; a frame resets the backoff.
- **Stalled**: the worker cannot tell a quiet camera from a slow one (it is blocked reading), so
  the program side times it. No frame for `stall_after` seconds is `stalled`; for `restart_after`
  seconds (or no first picture in that long), ffmpeg is killed and started again, and the
  `offline` reason says why ("no frame for 15s").
- **ffmpeg missing** is `closed`, "ffmpeg is not installed (not found on the PATH)": retrying
  would not help.

## Performance

- ffmpeg decodes every frame the camera sends (the rate limit drops frames after decoding), so
  its cost follows the **camera's** resolution and rate: a 1080p source can take a quarter to half
  of a core. A sub stream is the biggest saving.
- On the main thread a new frame costs about a millisecond (`update`, including
  `replacePixels`). `close()` and a stall restart signal ffmpeg with one `kill` (a fork), under a
  millisecond, once per close, never per frame.
- Where LuaJIT's FFI is off, the worker makes a new ImageData per frame, which costs several times
  more than copying into a pooled one.
- A finished frame waits for the program's next `update`: up to one program frame (16.7 ms at 60 Hz).
  The camera's own latency (encoder, network, its buffer) comes on top and is typically
  150-500 ms for RTSP; `-fflags nobuffer -flags low_delay` keeps ffmpeg from adding more.

## Testing

`modules/video/tests/` runs under `love . --test`, no camera needed:

- `ffmpeg_suite`: the command line for each kind of source, frame size, redaction, reading
  ffmpeg's messages and the stream description. Pure.
- `feed_suite`: the worker's state machine against a fake ffmpeg: frames, the end of a stream,
  backoff, a refused password, restart and close.
- `widget_suite`: the widget on the headless backend with a stand-in stream: what it draws in
  each state, fit, and the zone's value.
- `live_suite`: the real path with ffmpeg's own test source (`-f lavfi -i testsrc`): frames of
  the right size with changing content at the asked rate, latest-only, close and shutdown leave
  no ffmpeg (`pgrep`), an unreachable `rtsp://127.0.0.1:1/x` is offline and retried, ffmpeg
  missing, a stream that ends, a stalled ffmpeg (SIGSTOP) killed and restarted, a snapshot, and
  a source with no picture yet (ffmpeg waiting on a FIFO) not holding up a second stream's start.
  Skipped where ffmpeg is not installed.

For your own tests, pass `input = { "-re", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=15" }`
instead of a camera URL: the same code path, no camera. `Image` and `replacePixels` need the main
thread with a window, so a suite on a worker sees `imagedata()` and `image()` is nil.
