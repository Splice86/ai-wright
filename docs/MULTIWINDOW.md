# Several windows: one process each, and how they talk

LÖVE allows **one window per process**. So a second OS window is a second LÖVE process, with its own heap, its own
`Ui`, its own menus. (`windows.lua` is the other thing: floating panels *inside* one window. This file is about real
OS windows.) A plan running in one process cannot call into another, so the two talk through files.

## The channel

Everything goes through the accessibility bridge (`modules/core/a11y.lua`): one channel, two files, per window.

```text
<prefix>.json            the window publishes its semantic tree: { version, focus, nodes, ack?, awake? }
<prefix>.actions.jsonl   the driver appends one request per line: { seq, id?, action, value? }
<prefix>.log             the window's log (JSON Lines)            <prefix>.error.json   its crash document
```

A window opts in with `--a11y PREFIX` (or `AI_WRIGHT_A11Y`). Without it, nothing is published and nothing is read.
`remote.lua` is both halves: `remote.verbs` is what a window understands; `remote.new(...)` is a driver's handle on
one window, with the **same method names as `automation.Bot`** (`click`, `type`, `key`, `check`, `shot`, `menu`,
`menus`, ...). That is why `drive.lua` runs a step against this window or another with one code path, and why a menu
in a child is exercised by the same `automation.press_menu` as a menu in the parent.

### Requests and acknowledgements

| action | value | does |
|---|---|---|
| `press`, `focus`, `set_value`, `increment`, `decrement` | | the accessibility actions `ui:action` already has; `id` names the element |
| `key` | `"esc"`, `"ctrl+s"` | a key event |
| `type` | text | a text event |
| `scroll` | dy | a wheel event over `id`, or the pointer |
| `click`, `click_at`, `move`, `tap`, `drag` | button, mods and/or points | real pointer or touch input played in the window; acknowledged after its last frame |
| `shot` | absolute path | writes a PNG; acknowledged **after** the host confirms the write |
| `quit` | exit code | the window logs `exit` and ends. No ack: nobody is left to send it |

**One request in flight per window.** The driver's `send` waits for the acknowledgement before it returns. The window
publishes `ack = { seq, ok, error? }` for the latest request, and it publishes it `a11y.SETTLE` (3) frames *after*
applying the request, because a click resolves on the frame after it is queued and a dropdown's items exist a frame
after that. So when `send` returns, the tree you read next already shows the result. That is what makes a step on
another process deterministic instead of a race. A refusal comes back with its reason; a window that never answers
raises `timed out after Ns waiting for ... (is it running with --a11y PREFIX?)`.

A request with no `seq` is applied and not acknowledged.

### Details

- **Queue claim.** The window reads the actions file by *renaming* it to `.claim`, then reading that
  (`fileio.take_lines`), so a line a driver appends mid-poll lands in a fresh file instead of being lost. A claim left
  by a reader that died is delivered next time. Writers open, append and close per line (`fileio.append_line`).
- **Snapshots are atomic** (`fileio.write_atomic`): write a temporary, rename. A reader sees the old tree or the new.
- **An idle window must wake.** The on-demand loop draws nothing while nothing changes, and a request waiting in a
  file is a change it cannot see. `Desktop:needs_frame` asks the bridge (`wants_frame`), so a sleeping window answers
  within one 16 ms wake.
- **Stale files.** `launch` deletes the previous run's snapshot, actions, log and error files first, and a driver
  numbers its requests past any stale ack, so an old file cannot pass for a new window.
- **Quit once.** `quit_window` and the end-of-plan close do not both send `quit`.

## Lifecycle

1. `launch` starts the process (`procwindow.spawn`: `start "" ...` on Windows, `... &` on POSIX) and waits for its
   first snapshot with a tree.
2. Steps run against it. The window is named in each step, and in the log of both sides.
3. When the plan ends, **passed or failed**, every window it launched is told to quit, unless the window says
   `"keep": true`. A failed plan that leaves a window open leaves a process waiting for a click.
4. If the driver itself dies first, the window ends itself at its `lifetime` (`--timeout`, default 300 s, exit 71).

No other window is ever *raised* or *focused* by this protocol: there is no window-manager call in it. Two windows are
two processes, and bringing one to the front is the OS's job (and not implemented).

## Soft modality: the lease

A second process can own the foreground **softly**. This is separate from driving a window; it is for a child that
should make its parent wait (a setup helper, a log viewer, a preview, a second document).

- The child calls `procwindow.lease(path, {label = "Setup"})`, then `lease:touch()` once per second (or per frame),
  and `lease:release()` on quit.
- The parent calls `procwindow.parent_gate(ui, path, {on_click = ...})` after painting its shell. While the lease is
  fresh it draws a modal layer, captures pointer and keyboard, and ignores Escape and outside clicks. `on_click` is a
  callback the *program* supplies (to message the child, say); nothing here raises or focuses the other window.
- A crashed child stops refreshing, so the gate unlocks after the timeout (8 s default).
- The child writes a result before releasing on a clean close; a quit intercepted by `modules.core.loop` calls the host's
  shutdown hook, which should release the same way.

It is deliberately a **local file lease**, not a network port: both windows are on one machine, files work on Windows
too, need no listener, firewall rule or TLS, and the owner/heartbeat shape is the same if a remote transport is added
later. It is still *soft*: the window manager can move or close either window, and the two processes have separate
focus trees. Use an in-process layer (`dialog`, a modal layer) when the UI must be truly modal in one window.

## What is not here

- **POSIX sockets.** `session.lua` is a Linux-only UNIX-socket session for a different purpose; the window protocol
  is files because files work the same on every platform.
- **A registry.** The driver knows the windows its plan declares. There is no discovery of windows it did not start.
- **Security.** Whoever can write the actions file can press, type and write a PNG as the user. Keep the directory
  private (mode 0700); `/tmp` is for demos.
- **Windows and macOS** process management beyond `start`/`&`: no PID, no kill, no wait. The window ends itself
  instead, which is why it has a lifetime.

## Tests

`spec/remote_spec.lua` runs a real menubar with a submenu in a child `Ui` behind the bridge, driven from a parent
bot through the two files only: press, menu path, submenu, discovery, type, key, refusal, timeout, shot, wake, quit,
legacy, stale, and the pointer gestures (`click_at`, a ctrl-click into a multi-select list, a drag along a slider,
`tap`, `move`, and a gesture the child cannot place). A plain click is the accessibility `press`; a click with
modifiers or another button, and every other gesture, is real pointer or touch input played in the child over
the same frames `Bot` uses (down on one frame, up on the next), acknowledged after its last frame has settled.
`spec/drive_spec.lua` runs plans with `windows`, `launch` and the end-of-plan close.
