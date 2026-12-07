# The debug hook: seeing what a running window shows and what its user is doing

`--a11y` (see `AUTOMATION.md`) lets another process *drive* a window. This is the other direction: let something
*watch* one — an LLM debugging with a person at the keyboard, or you with `cat` — and nothing more. It is
read-only, opt-in, and implemented in `modules/core/debughook.lua`.

```sh
love programs/starter --debug /path/to/dir/win          # or AI_WRIGHT_DEBUG=/path/to/dir/win
```

Every `Desktop` program answers the flag. A program that builds its own `Ui` installs it itself:

```lua
local paths = require("modules.core.host").debug(arg)          -- false unless --debug / AI_WRIGHT_DEBUG was given
local hook = paths and require("modules.core.debughook").install(ui, paths)
```

## What it writes

| file | what |
|---|---|
| `PREFIX.debug.txt` | **read this first.** Window size, focus, hover, pointer, open layers, the text on screen row by row, and the last things the user did, in sentences |
| `PREFIX.debug.json` | the same state in full: the semantic tree (`nodes`, with ids to refer to), every painted string with its position, `layers`, `awake`, `recent` events, `shot` |
| `PREFIX.events.jsonl` | the journal, one event per line, appended as it happens (kept under 512 KB; the previous half is `.events.jsonl.1`) |
| `PREFIX.shot.png` | a screenshot, on request |

The files are rewritten only when something changes, so a still window costs no I/O. `changed_at` and
`changed_frame` say when the content last *differed*; they are not a heartbeat.

A digest looks like this:

```text
window 1100x720; last changed at 2.5s (frame 152)
focus:   textbox "Name" (#details:name)
hover:   textbox "Name" (#details:name)
pointer: 670,168

on screen (26 strings):
  y=1    "ai-wright starter"  "File"  "Edit"  "View"  "Help"
  y=40   "Untitled projectGrace"
  ...
recent input (oldest first):
  [0.0s] pressed row "2" (#desktop:sidebar:2) at 120,137
  [0.1s] pressed textbox "Name" (#details:name) at 670,168
  [0.1s] typed "Grace" into textbox "Name" (#details:name)
  [0.2s] pressed key ctrl+a with textbox "Name" (#details:name) focused
```

### Events

Each journal line has `n` (a sequence number), `t` (seconds since the window started), `frame`, a `type`, and where
it applies a `target` (`{ id, role, label }`, the same ids as the semantic tree):

`pointer_down` `pointer_up` `touch_down` `touch_up` (with `x`, `y`, `button`, `mods`), `wheel`, `key` (`key`,
`mods`), `text` / `ime_commit` / `ime_preedit`, `resize`, `focus_lost`, and two the toolkit derives between frames:
`focus` (`from`, `to`) and `layer_open` / `layer_close` (`id`) for menus and dialogs.
Pointer *moves* are not events: where the pointer is, and what it hovers, are state in the snapshot.

### Screenshots

Create `PREFIX.shot.request` (any content). The window deletes it, takes the picture and writes it to
`PREFIX.shot.png` — always that path; a requester cannot choose where a file is written. When
`shot.n` in the JSON goes up by one, the new picture is ready (`shot.ok` says whether it was written).
An idle window wakes for the request. Two caveats: a **minimized** window captures a near-empty image (there is
no framebuffer to read), and a screenshot is raw pixels, so the redaction below does not apply to it — a password
field shows its asterisks in the picture exactly as it does to the user, and nothing else is hidden.

## What it cannot do, on purpose

- **It cannot change anything.** No press, no typing, no values: those are `--a11y`. The only input is that the
  request file exists, and the output path is fixed.
- **It never shows a secret.** A zone marked `secret` (every `password = true` field) has its typed text and
  keystrokes replaced by `*` (the length survives), and so is any text painted inside it. The semantic tree marks
  such a node `secret = true` and carries no value for it. Anything that is *not* a password is recorded as typed —
  that is the feature — so use it in a private directory, and mark other sensitive zones `secret = true`.
- **It cannot hurt the program.** Every part runs under `pcall`; after five failures the hook removes itself, puts the
  methods it wrapped back, and logs why.

## Tests

`spec/debughook_spec.lua` checks each claim above against the headless toolkit, including the two redaction paths
(with either one disabled the secret test fails) and the request/response of a screenshot. In a real LÖVE window the
hook is untested on Linux and macOS.
