# Secrets

`modules/secrets` is one store for a program's passwords, tokens and keys: an MQTT broker's
login, a camera's login, a web API's token, a language model's API key. A config holds a
*reference* to a secret, never the secret, and the store turns the reference into the value
at the moment a connection is made.

It is optional and separate from `modules/core`. A program or tool that wants it copies
`modules/secrets` from the toolkit repository into its own `modules/`. `modules/llm` keeps
its keys with it, so a program that copies `modules/llm` copies `modules/secrets` too (and
`modules/web`); without it, requiring llm fails at once with "modules.llm needs
modules.secrets: copy modules/secrets ... beside modules/llm".

## The quickest start

```lua
local Persist = require("modules.core.persist")
local Secrets = require("modules.secrets")

local store = assert(Secrets.Store.new({ dir = Persist.save_path("secrets") }))

-- the settings screen: the player typed a password into a password field
local ok, where = store:set("mqtt/home", typed_password)   -- true, "keychain" (or "file")

-- the saved config: a reference, safe to save, copy, log and attach to a bug report
settings.mqtt = { host = "192.168.1.10", user = "panel", password = "secret:mqtt/home" }

-- connecting: the reference becomes the value here and nowhere else
local password, why = Secrets.resolve(store, settings.mqtt.password)
```

## Where values live

`Store.new{ dir=, service="ai-wright", backend= }`:

| `backend` | Where | Notes |
|---|---|---|
| `nil` (default) | the system keychain when the machine has one, else the file | `store.where` says which |
| `"keychain"` | `secret-tool` (libsecret) on Linux, the login keychain through `security` on macOS, DPAPI through PowerShell on Windows | `Store.new` returns nil and why when there is none |
| `"file"` | `dir/secrets.json`, mode 0600, in `dir` made 0700 | **not encrypted**: `store.warning` is a sentence for the settings screen to show |
| `"memory"` | this process | tests, and a value typed for one session |
| a table | any backend `{ name, get, set, delete, names? }` | a fake for a test (`modules/secrets/backends.lua` documents the shape) |

`dir` is the store's own directory in the save directory, never in the project. With a
keychain it holds `secrets-index.json`, the list of names (no values), because a keychain
cannot be listed without printing its values. Keychain entries are filed under `service`
with the name as the account.

## The store

```lua
store:set(name, value)        -- true, where | false, why. value is a string or a Value; one line
store:get(ref)                -- the value | nil, why
store:has(ref)                -- true | false
store:delete(ref)             -- true | false, why (true when there was nothing to delete)
store:list()                  -- { "camera/front-door", "mqtt/home" }: names, sorted, never values
store:secret(ref)             -- a Value (prints "<secret>") | nil, why
store:redact(text)            -- every value this store has seen replaced by [redacted]
```

A name is segments of letters, digits, `_`, `-` and `.` joined by `/`: `camera/front-door`,
`mqtt/home`, `web/weather`, `llm/openai`. `get`, `has` and `delete` take a name or a
reference. `set` reads the value back and fails if the backend did not keep it (a pipe to a
keychain tool does not report its exit status). No error the store returns contains a value.

Every call is synchronous, and a keychain call starts a process (and may wait for the
keychain to unlock). Call them when the program connects or a setting is saved, never every
frame. A Store can be built on a worker thread from the same options when that matters.

## References and values

```lua
"secret:camera/front-door"              -- a reference, as a string
{ secret = "camera/front-door" }        -- the same reference, as a table
Secrets.Ref.make("camera/front-door")   -- "secret:camera/front-door"
Secrets.Ref.name(config.password)       -- "camera/front-door", or nil for a literal
Secrets.resolve(store, field)           -- reference -> value; Value -> its string; literal -> itself
```

`resolve` returns nil and why for a reference that is not stored, so a missing password is
a message for the player ("no secret is stored as mqtt/home"), not a failed login.

`Secrets.Value.new(s)` wraps a value that has to be held in program state: `tostring` and `..`
give `"<secret>"`, the string is not a field (so `pairs`, `json.encode`, a state snapshot
or the dev panel see nothing), and `value:reveal()` gives it back at the one place that
needs it.

## How each consumer takes its secret

None of these modules knows about `modules/secrets`: each takes the plain value in its
options, and the program resolves the reference right before.

**MQTT** (`modules/iot`, `docs/IOT.md`): `username` and `password` are options of
`Client.new`. The password crosses to the worker and to the broker, never into an event.

```lua
local MQTT = require("modules.iot.mqtt.client")
local password, why = Secrets.resolve(store, settings.mqtt.password)     -- "secret:mqtt/home"
if not password then return show_problem(why) end
local mqtt = assert(MQTT.new({
  jobs = jobs, host = settings.mqtt.host, port = 1883, client_id = "lamp-panel",
  username = settings.mqtt.user, password = password,
}))
```

**Video** (`modules/video`, `docs/VIDEO.md`): a camera takes its login in the URL.
`Secrets.url(url, user, password, store)` percent-encodes both into it (`p@ss:w/rd%`
becomes `p%40ss%3Aw%2Frd%25`), so a character in a password cannot change the host. The
user and password may each be a literal, a reference or a Value. The stream's label and
events are redacted by `modules/video`; the URL you built is a secret, so do not log it.

```lua
local video = require("modules.video")
local url, why = Secrets.url("rtsp://192.168.1.64:554/Streaming/Channels/102",
  settings.camera.user, "secret:camera/front-door", store)
if not url then return show_problem(why) end
local cam = assert(video.Stream.new({ jobs = jobs, url = url, width = 640, height = 360, fps = 15 }))
```

`modules/video` still puts that URL on ffmpeg's command line (see the limitation in
`docs/VIDEO.md`): use a view-only camera account on a shared machine.

**Web** (`modules/web`, `docs/WEB.md`): a token goes in a header, which is never logged.
Never in a URL.

```lua
local Http = require("modules.web.http")
local WS = require("modules.web.ws.client")
local http = Http.new({ jobs = jobs })
local token = assert(Secrets.resolve(store, "secret:web/home-assistant"))
local states = http:get("http://192.168.1.10:8123/api/states",
  { headers = { Authorization = "Bearer " .. token }, json = true })
local feed = WS.new({ jobs = jobs, url = "ws://192.168.1.10:8123/api/websocket",
  headers = { Authorization = "Bearer " .. token } })
```

Run any error text from a server through `store:redact(text)` before showing or logging
it: a server may echo the token back.

**LLM** (`modules/llm`, `docs/LLM.md`): `LLM.setup{ secrets = store }` keeps a provider's
`"key:<id>"` in the store as `llm/<id>`, beside the environment (`"env:NAME"`). Without
`secrets`, llm keeps its own keychain entries or `credentials.json`, through the same
backends.

```lua
local kit = LLM.setup({ dir = Persist.save_path("llm"), jobs = jobs, secrets = store })
```

## Rules

Each is a case in `modules/secrets/tests/`:

- **A value is never on a command line.** The keychain tools get it on standard input; the
  file is written by `cat` on standard input. `keychain_suite` checks every command line of
  all three tools with a fake command runner, for a value full of shell metacharacters.
- **The file is 0600 in a 0700 directory.** It is written to a new file beside the target
  under `umask 077`, `chmod 600`, then moved over the target, so an old file with wider
  permissions is replaced rather than kept and a crash leaves the old file whole. It is read
  back to check. A file that does not parse is never overwritten.
- **`list` gives names, never values.**
- **Nothing logs, and errors carry no value.** A backend error that repeats the value is
  redacted.

## What is tested

The file backend on a real disk (permissions, round trip, replacement, delete, list), the
memory backend, and the exact command lines and standard input of `secret-tool`, `security`
and the PowerShell path through an injected `popen`. The keychain backends are **untested against
a real keychain**. On Windows the file is written without a mode (the save directory is the
account's own).

## Pieces

`modules/secrets/manifest.lua` lists them as data. `require("modules.secrets")` gives lazy
access: `Secrets.Store`, `Backends`, `Private`, `Ref`, `Value`, `Url`, and the functions
`Secrets.resolve` and `Secrets.url`.

| Module | Kind | What |
|---|---|---|
| `ref`, `value`, `url` | pure | references; the `"<secret>"` value; credentials in a URL |
| `store` | adapter | the store over one backend |
| `backends` | adapter | keychain, file, memory |
| `private` | adapter | 0700 directories and 0600 files |
