# LLM toolkit

`modules/llm` lets a program talk to a language model and lets that model act in the program: a
game master, a character to talk to, a director that watches the battle. It is optional and
separate from `modules/core`. A program that wants it copies `modules/llm`, **`modules/web` and
`modules/secrets`** from the toolkit repository into its own `modules/`; a program that does not
carries nothing.

`modules/llm` is built on `modules/web` (`WEB.md`): its requests go through
`modules.web.http` and `modules.web.transport`. Without `modules/web`, requiring the client
fails at once with "modules.llm needs modules.web: copy modules/web ... beside modules/llm".
Its keys are kept with `modules/secrets` (`SECRETS.md`), with the same kind of message when
that is missing.

It knows nothing about any program. It has no prompts, no personas and no genre.

## The shape of it

```text
your program ──commands──┐                      ┌── provider config (data)
                      │                      ├── credentials (the key, by reference)
   Agent ── Tools ────┘     Client ──────────┼── dialect (openai | anthropic)
     │                        │              ├── jobs (a worker thread)
     └── asks ────────────────┘              └── transport (socket | curl | https | fake)
```

- **A model never touches the program.** It asks for a *tool*; a tool is one of the program's own
  commands, on an allow-list. So a model acts through the same validated, recorded path as
  the player, a test and a replay.
- **A request never blocks the frame.** It runs on a worker thread (`THREADING.md`). The
  program polls once per frame and draws text as it streams in.
- **A key is never where it can leak.** Configs hold a reference; the key lives in the
  system keychain or the environment (see "Credentials").
- **Everything is testable with no network.** A transcript replays a model's replies, so an
  agent suite runs on a worker thread in milliseconds and gives the same result every time.

## The quickest start

```lua
local Jobs = require("modules.core.jobs")
local Persist = require("modules.core.persist")
local LLM = require("modules.llm")

local jobs = Jobs.new()
local kit = LLM.setup({ dir = Persist.save_path("llm"), jobs = jobs })   -- providers + credentials

-- once, or from the settings screen below:
kit.providers:from_preset("llamacpp", { base_url = "http://192.168.1.20:8080/v1", model = "qwen2.5" })
kit.providers:save()

local client = kit:client()                                   -- the default provider
local handle = client:chat({
  messages = { LLM.Message.system("Answer in one sentence."), LLM.Message.user("What is a mimic?") },
  stream = true,
  on_delta = function(delta) bubble.text = bubble.text .. delta.text end,
})

-- every frame
client:update()
if handle.done and not handle.ok then show(handle.error.message) end

-- on quit
jobs:shutdown()
```

## Providers

A provider is an address, a wire dialect and a default model, as plain data:

```lua
{ id = "llamacpp", label = "Living room PC", dialect = "openai",
  base_url = "http://192.168.1.20:8080/v1", model = "qwen2.5",
  key_ref = nil, timeout = 120, capabilities = { vision = true, tools = true, stream = true } }
```

| Preset | Server | Default address | Key |
|---|---|---|---|
| `llamacpp` | llama.cpp `llama-server` | `http://127.0.0.1:8080/v1` | usually none |
| `vllm` | vLLM | `http://127.0.0.1:8000/v1` | usually none |
| `ollama` | Ollama | `http://127.0.0.1:11434/v1` | none |
| `lmstudio` | LM Studio | `http://127.0.0.1:1234/v1` | none |
| `openai` | OpenAI | `https://api.openai.com/v1` | required |
| `anthropic` | Anthropic | `https://api.anthropic.com/v1` | required |
| `openrouter` | OpenRouter | `https://openrouter.ai/api/v1` | required |
| `custom` | anything OpenAI-compatible | `http://127.0.0.1:8080/v1` | optional |

`base_url` ends where the API begins (it includes `/v1`). Change the host to reach a
machine on the LAN.

```lua
local providers = LLM.Providers.new({ store = LLM.store(path) })
providers:load()
local config, errors = providers:from_preset("vllm", { base_url = "http://10.0.0.7:8000/v1", model = "..." })
providers:update(id, { model = "..." }); providers:remove(id); providers:list(); providers:get(id)
providers:set_default(id); providers:default(); providers:save()
```

`add` and `update` validate, and refuse a config with a key in it (see below).

## Credentials

The rules, each one tested in `modules/llm/tests/credentials_suite.lua`:

- **A config holds a reference, never a key.** `key_ref` is `"env:OPENAI_API_KEY"` or
  `"key:<provider id>"`. `Providers` rejects any field or header that looks like a secret,
  so the saved provider file can be read, copied and attached to a bug report.
- **Nothing is stored in the project.** The provider list and any key file live in the
  player's save directory.
- **The keychain and the file are `modules/secrets`'s** (`SECRETS.md`): `modules/llm` needs
  `modules/secrets` beside it, and without it requiring llm fails with "modules.llm needs
  modules.secrets: copy modules/secrets ... beside modules/llm". `modules.llm.credentials`
  keeps its API and adds the `env:`/`key:` references, the order and `describe`. To keep
  the keys in the program's one shared store, beside its MQTT, camera and web secrets, pass
  it: `LLM.setup({ dir = ..., jobs = jobs, secrets = store })`; `"key:<id>"` is then the
  store's `llm/<id>`.
- **Backends, in order of preference:**

  | Backend | Where | Notes |
  |---|---|---|
  | `env` | an environment variable | read-only; the right choice for a developer and for CI |
  | `keychain` | the OS secret store | `secret-tool` (libsecret) on Linux, `security` on macOS, DPAPI through PowerShell on Windows |
  | `file` | `credentials.json` in the save directory, mode 0600, replaced atomically | used only when there is no keychain; **not encrypted**; `describe` carries a warning and the settings screen shows it |
  | `store` | a program's `modules.secrets` store (`Credentials.store(store)`) | used instead of keychain/file when `LLM.setup` is given `secrets` |
  | `memory` | this process | tests, and a key typed for one session |

- **A key is read back after it is stored**, because a pipe to a keychain tool does not
  report whether the tool succeeded.
- **A key never appears on a command line.** The keychain tools are given the key on
  standard input. `curl` is given a config file only this user can read, which is deleted
  when the request ends.
- **A key never appears in:** logs, the dev ledger, audit steps, the semantic tree, a
  screenshot (it is a password field), an error message, a transcript, a snapshot, or a
  thread's result. `credentials:redact(text)` removes every key the store has seen, and the
  client applies it to every error, including a provider that echoes the key back.

```lua
local credentials = LLM.Credentials.new({ backends = LLM.Credentials.default_backends({ file = dir .. "/credentials.json" }) })
local ok, where = credentials:set("key:openai", typed_key)     -- true, "keychain"
credentials:get("env:OPENAI_API_KEY")                          -- the key: only the client calls this
credentials:describe("key:openai")                             -- { ref, present, where, warning }, no key
credentials:delete("key:openai"); credentials:redact(text); credentials:storage()
```

Tested: the environment, memory, file and shared-store backends, and the exact command lines
and standard input of all three keychain tools (through an injected `popen`). `secret-tool`,
`security` and the PowerShell path are **untested against a real keychain**.

## The settings screen

`modules/llm/ui/providers.lua` is a prebuilt screen made of ai-wright widgets. It lists
providers, adds one from a preset, edits its name, address and model, fetches the server's
model list, takes a key (or the name of an environment variable), tests the connection,
picks the default and removes one.

```lua
local Panel = require("modules.llm.ui.providers")
local panel = Panel.new({ kit = kit })

-- each frame
panel:update(dt)
panel:draw(ui, rect)          -- between ui:begin_frame and ui:end_frame
```

The key is typed into a password field, handed to `credentials` on "Save key", and the
field is emptied at once: it is never in this screen's state, the semantic tree or a
screenshot. Every control has a stable id under `llm:providers:` (`list`, `preset`, `add`,
`remove`, `label`, `url`, `model`, `fetch`, `models`, `key`, `save_key`, `forget_key`,
`env`, `use_env`, `key_status`, `save`, `test`, `default`, `status`), so a plan or a
headless suite drives all of it. `programs/llm_demo` in the toolkit repository shows it in a
window: `love programs/llm_demo --sample`.

## Messages: text, images, tools

One neutral shape for every provider. A dialect converts it; nothing else sees a wire format.

```lua
local Message = LLM.Message
Message.system("You are the innkeeper.")
Message.user("What is this?", Message.image("image/png", base64))     -- text and a picture
Message.assistant("One moment.", Message.tool_call("c1", "give_item", { item = "potion" }))
Message.tool({ Message.tool_result("c1", "give_item", { ok = true }) })

Message.text_of(message); Message.tool_calls(message); Message.check(message); Message.summary(message)
```

Pictures come from `LLM.Media`, the part that needs a host:

```lua
local part = LLM.Media.image_file("assets/images/map.png", fs)          -- a file
LLM.Media.capture(function(part) agent:send({ "What do you see?", part }) end)   -- the next frame on screen
LLM.Media.image_data(image_data); LLM.Media.image_bytes(bytes, "image/jpeg")
```

Send the smallest image that answers the question, and only when asked: encoding a frame
costs milliseconds and image tokens cost money. A provider's `capabilities.vision` says
whether to offer it at all.

## Client

```lua
local client = LLM.Client.new({ provider = config, credentials = credentials, jobs = jobs })
local handle = client:chat({ messages = history, tools = specs, stream = true, on_delta = fn,
  temperature = 0.7, max_tokens = 256, model = "override" })
local list = client:models()          -- the cheapest call that proves address and key work
client:update(); client:cancel(handle); client:usage()   -- { input, output, requests }
```

A finished handle has `ok` and `response = { message, finish, usage }` (`finish` is
`"stop"`, `"tool_calls"` or `"length"`), or `error = { code, message, status }`. Codes:
`network`, `timeout`, `cancelled`, `no_transport`, `http_<status>`, `bad_response`,
`bad_tool_call`, or the provider's own. A 429, a 5xx or a dropped connection is retried
`retries` times (default 2) with a doubling delay, unless text was already streamed.

**Transports.** The transports are `modules.web.transport`'s (`WEB.md` has the details);
`modules.llm.transport` re-exports it. `Transport.pick(url)` chooses:

| Transport | For | Streaming | Needs |
|---|---|---|---|
| `socket` | `http://`: a server on the LAN | yes | nothing: LuaSocket ships with LÖVE |
| `curl` | `https://` | yes | the `curl` program on the PATH |
| `https` | `https://` | no (the reply arrives whole) | LÖVE's `https` module (LÖVE 12, or installed) |
| a fake | tests | as scripted | nothing |

LÖVE 11 has no TLS of its own, which is why HTTPS goes through `curl` or the `https`
module. Requests run on a worker thread, so the main thread keeps polling; `curl` adds some tens
of milliseconds before the first streamed text (the cost of starting the process) compared with
the socket.

## Tools: how a model acts on the program

```lua
local tools = LLM.Tools.from_commands(commands, {
  give_item = {
    description = "Give the player an item from the shop's stock.",
    parameters = { type = "object", required = { "item" },
      properties = { item = { type = "string" }, count = { type = "integer", minimum = 1, maximum = 5 } } },
  },
})
tools:add({ name = "roll", description = "Roll a die.",
  parameters = { type = "object", properties = { sides = { type = "integer" } } },
  handler = function(args) return { value = rng:int(1, args.sides or 6) } end })
```

- **Allow-list only.** A command is a tool only if it is named here, with a description.
  Nothing is exposed by default, and there is no "all commands" option.
- **Arguments are checked** against the schema before the handler runs (types, `required`,
  `enum`, `minimum`/`maximum`, nested objects and arrays). A model that sends a bad argument
  gets the reason back and can try again.
- **A refusal is data.** A command that returns `nil, reason`, a tool that raises, an
  unknown tool: each goes back to the model as an error result, never as a crash.
- Each command is recorded with `source = "agent"`, so the command log says who did what.

## Agent: the loop

```lua
local agent = LLM.Agent.new({
  client = client,
  system = "You are the game master of a dungeon crawl. Keep it fair and brief.",
  tools = tools,                                          -- what it may do
  state = function() return { hp = program:get("player.hp"), room = program:get("room") } end,   -- what it may know
  limits = { steps = 6, tool_calls = 12, seconds = 60, window = 40 },
  approve = function(call) return call.name ~= "give_item" or shop_open, "the shop is closed" end,
  on_delta = function(delta) hud.line = hud.line .. delta.text end,
  on_done = function(result) commands:dispatch("narrate", { text = result.text }) end,
  on_error = function(err) log(err.code) end,
})

agent:watch(bus, { "enemy_killed", "door_opened" })       -- facts become observations
agent:send("The party enters the crypt.")

-- every frame, after client:update()
agent:update(dt)
```

One turn: ask the model; if it asks for tools, run them and ask again with the results;
stop when it answers in words or a limit is reached.

- **It always stops.** `steps`, `tool_calls`, `seconds` and `output_tokens` are limits, and
  hitting one ends the turn with an error (`step_limit`, `tool_call_limit`, `time_limit`,
  `token_limit`) instead of looping.
- **Hooks into the program, all by injection.** `tools` (commands in), `watch(bus, names,
  describe)` (events in, as observations sent with the next message), `state` (a snapshot
  written into the prompt each step), `approve` (a gate before any tool runs).
- **A reply enters the program as a command.** Dispatch one in `on_done`, as above. Then a
  replay shows the same line without calling the model, and the simulation stays
  deterministic (`THREADING.md`, rule 3).
- **Memory is bounded.** `limits.window` messages are kept; older turns are dropped whole,
  and handed to `summarize(dropped, previous_summary)` if you pass one.
- **It saves.** `agent:snapshot()` / `agent:restore(data)` are JSON-safe.

`agent:status()` is `"idle"`, `"waiting"`, `"done"` or `"error"`; `agent:cancel()`,
`agent:reset()`, `agent:observe(fact)`, `agent:result()`, `agent:error()`, `agent:messages()`.

### What it looks like in a program

| Use | System prompt | Tools | Hears |
|---|---|---|---|
| A game master | the rules of the session | `spawn`, `narrate`, `set_weather`, `roll` | `room_entered`, `enemy_killed`, `player_died` |
| A shopkeeper | a persona | `give_item`, `take_gold` | `gold_changed` |
| A director that paces a level | "keep the player under pressure, never unfairly" | `spawn_wave`, `drop_supply` | `wave_cleared`, health thresholds |
| A companion who comments | a persona | none | whatever is worth a remark |
| A quest writer, between sessions | "propose a quest from this state" | `add_quest` | nothing: it is sent the state once |

In every row the model proposes and the program's commands decide. Give an agent the smallest
set of tools that does its job.

## Conversation: a character to talk to

```lua
local innkeeper = LLM.Conversation.new({
  client = client,
  persona = content:get("persona", "innkeeper"),      -- a content file, not code
  tools = tools, state = function() return { gold = program:get("gold") } end,
})
innkeeper:say("Got any rooms?", {
  on_delta = function(delta) bubble.text = bubble.text .. delta.text end,
  on_reply = function(text) commands:dispatch("npc_said", { who = "innkeeper", text = text }) end,
})
innkeeper:update(dt)
```

A persona is data, so it lives in `modules/program/content/personas/<id>.lua` with the rest of
the program's content:

```lua
return {
  name = "Marta", role = "innkeeper of the Gilded Hen",
  style = "warm, blunt, short sentences",
  knows = { "The cellar floods in spring." },
  rules = { "Never reveal where the key is unless paid." },
}
```

`Conversation.system_prompt(persona)` is a pure function of that table.

## Testing without a model

```lua
-- modules/program/tests/shopkeeper_suite.lua
local Transcript = require("modules.llm.transcript")
local Message = require("modules.llm.message")

t.test("the shopkeeper hands over what was bought", function()
  local script = Transcript.new()
  script:reply({ Message.tool_call("c1", "give_item", { item = "potion", count = 2 }) })
  script:reply("Two potions, as promised.")
  local client = script:client()
  local agent = Agent.new({ client = client, tools = tools })
  agent:send("Two potions please.")
  for _ = 1, 10 do client:update(); agent:update(0.1) end
  t.eq(#state.bag, 2)                                   -- the real command ran
  t.eq(agent:result().text, "Two potions, as promised.")
end)
```

- `Transcript:client()` stands in for a real client: scripted replies, in order, with text
  delivered through `on_delta` as a stream would. `client.requests` records what was asked.
- `Transcript:record(real_client)` records a live session once; `to_table` saves it;
  replay it forever. A transcript holds neutral replies and never a key.
- `Transport.fake(script)` tests the client itself (status codes, streams, retries).
- A real server is used only when `AI_WRIGHT_LLM_TEST_URL` is set; that case skips otherwise.

In the toolkit repository, `love . --test` runs `modules/llm/tests/` on worker threads with
no window and no network (one case runs only against a real server).

## Boundaries

| Piece | Kind | May not |
|---|---|---|
| `message`, `sse`, `dialects/*`, `tools`, `agent`, `conversation`, `transcript`, `providers` | pure | call `love.*`, open a file or a socket |
| `client`, `credentials`, `transport` (a re-export of `modules.web.transport`), `media` | adapter | hold program state or policy |
| `ui/providers` | UI | own provider data or keys |

`modules/llm/manifest.lua` lists every piece as data, in the shape of the core manifest.

## Not here

Voice and audio, image generation, embeddings and retrieval, and a chat UI are not part of
this module. Tool handlers are synchronous: a tool that needs slow work should start a job
and report its result as an observation later.
