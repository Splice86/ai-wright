# modules.core.dev

The AI-first development layer. It is optional for a built program; install it only in
development runs.

| Module | Purpose |
|---|---|
| `dev` | installs the overlay, bridge, ledger, reload and tests |
| `overlay` | the `` ` `` panel: pause, pin, log, step, reload, test |
| `bridge` | program half of the JSONL tool protocol |
| `protocol` | append-only file transport |
| `capture` | screenshot artifacts |
| `reload` | transactional module reload with rollback |
| `testing` / `testkit` / `test_worker` | worker-thread test runner |
| `ledger` | structured JSONL records for AI context |
| `context` | bounded context packet and Markdown rendering |
| `uitree` / `act` / `text` | the interface as data, one agent step on it, and the text field in use |
| `watches` | listeners on what the person does (`program_watch`, `program_wait`) |
| `clocks` | the timestamps on every record the agent reads |
| `watchdog` | a thread that notices a call running too long |
| `testrun` | the headless `love . --test` run |
| `fuzz` | random commands against a command layer, shrinking a failure |

Start with [`docs/DEV_PLATFORM.md`](../../../docs/DEV_PLATFORM.md) and [`AGENTS.md`](../../../AGENTS.md).
