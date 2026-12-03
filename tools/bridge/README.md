# tools/bridge

The MCP server between a running LÖVE game and an agent. It is Lua, run by LÖVE with no
window (`conf.lua` turns off every module it does not use), so it needs nothing that a
LÖVE game does not already need.

```sh
love tools/bridge --root /path/to/game
```

The agent runs in a terminal beside the game; its MCP client starts this process
(`.pi/mcp.json` for Pi, `.mcp.json` for Claude Code; templates in the toolkit's `agent/`). There is no chat in the game.

Options:

- `--root DIR` — game root (default: the current directory); screenshots must be under it.
  Not `--game`: LÖVE reads `--game DIR` itself and would run DIR instead of the bridge.
- `--run DIR` — the run directory (default `<root>/.ai-love/run`).
- `--name NAME` — the name this process writes in its records (default `bridge`).

The protocol is JSON-RPC 2.0, one object per line on stdin and stdout; stdout carries only
protocol JSON, diagnostics go to stderr. A thread reads stdin, so the main loop keeps
polling the game while a call waits. On stdin EOF the bridge answers the calls still in
flight and exits 0.

The game side is `modules/core/dev`. The wire is two append-only JSONL files in the run
directory, written and read on both ends by `modules/core/dev/protocol.lua` (the bridge
uses `side = "bridge"`):

- `to_game.jsonl`: tool requests (and cancels) from the bridge.
- `to_bridge.jsonl`: responses and events from the game; its heartbeat is `status.json`.
  The server acts only on responses; events are not passed to the agent.

Past 4 MB a file is moved to `<file>.1` and a new one started, and a game starts both afresh when
it takes the run directory; the reader finishes the old file first, so nothing is lost. One game
serves a run directory: `status.json` names it (`pid`), and a second game started there while it
is alive logs `run_dir_taken` and answers nothing until it has gone.

The server speaks MCP `2025-11-25`, `2025-06-18`, `2025-03-26` and `2024-11-05`: `initialize`
answers with the client's version when it is one of these, else the newest. It takes one message
per line; a JSON-RPC batch is answered with one `-32600` error. A screenshot is read only when
its real path (symlinks resolved) is under the game root's.

A call that has waited 5 s while the game's heartbeat (`status.json`) is 5 s old fails with
"game not responding"; otherwise a call times out after 120 s (300 s for `game_test`).

The MCP tools (`game_pin`, `game_screenshot`, `game_state`, `game_logs`, `game_events`,
`game_context`, `game_reload`, `game_resume`, `game_test`, `game_time`, `game_control`, `game_text` /
`game_text_edit` for reading and editing the text field the human is in, `game_ui` / `game_act` for
reading and operating the interface as data, `game_steps` for what the human did, and `game_watch`,
`game_unwatch`, `game_watches`, `game_wait` for listening to it) are described in
`docs/DEV_PLATFORM.md`.

`game_ui`, `game_act`, `game_steps` and `game_wait` answer with one line of compact JSON and no
`structuredContent` copy, because a tree can be large; `game_act { shot = true }` puts the PNG
first. `game_wait` waits up to its `timeout` (default 60 s, at most 300) plus 2 s for the game's
answer, and a quiet wait is an answer (`{ "hits": [], "timed_out": true }`), not an error.

| File | What |
|---|---|
| `main.lua` | arguments, the stdin thread, the loop |
| `mcp.lua` | the server: tool definitions, dispatch, waiting for the game (no LÖVE) |
| `test/bridge_suite.lua` | the tests: a fake game on a temporary run directory, and the real process over stdio |

Run the tests (no window, under a second):

```sh
love tools/bridge --test
```
