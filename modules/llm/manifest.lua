-- Machine-readable index of modules.llm, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.llm.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
--- kind: "pure" (no love.*, no I/O), "adapter" (network, files, processes, threads), "ui"
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "llm"

Manifest.modules = {
  {
    name = "llm", path = "modules/llm/init.lua", kind = "adapter", deterministic = false,
    summary = "Entry point: lazy access to every piece, and setup() that wires providers, credentials and clients for the common case.",
    entry = "LLM.setup({dir=, jobs=, secrets=}) -> kit; kit:client(id); LLM.store(path)",
    dependencies = { "core.persist", "core.fileio" }, tests = "modules/llm/tests/providers_suite.lua",
  },
  {
    name = "llm.message", path = "modules/llm/message.lua", kind = "pure", deterministic = true,
    summary = "The neutral multimodal message model: text, image, tool_call and tool_result parts as plain data.",
    entry = "Message.system/user/assistant(...); text; image(mime, base64); tool_call; tool_result; text_of; tool_calls; check; summary",
    dependencies = { "none" }, tests = "modules/llm/tests/dialect_suite.lua",
  },
  {
    name = "llm.sse", path = "modules/llm/sse.lua", kind = "pure", deterministic = true,
    summary = "Incremental server-sent-events parser: bytes in any pieces, whole events out.",
    entry = "SSE.new(); feed(chunk) -> events; finish()",
    dependencies = { "none" }, tests = "modules/llm/tests/dialect_suite.lua",
  },
  {
    name = "llm.dialects.openai", path = "modules/llm/dialects/openai.lua", kind = "pure", deterministic = true,
    summary = "OpenAI chat-completions wire format (llama.cpp, vLLM, Ollama, LM Studio, OpenRouter, OpenAI): request, response, stream folding, tools, images.",
    entry = "Dialect.request(provider, request, key); response(body); stream_new/stream_event/stream_finish; models_request/models_response",
    dependencies = { "core.json", "llm.message" }, tests = "modules/llm/tests/dialect_suite.lua",
  },
  {
    name = "llm.dialects.anthropic", path = "modules/llm/dialects/anthropic.lua", kind = "pure", deterministic = true,
    summary = "Anthropic Messages wire format: content blocks, tool_use/tool_result, typed stream events.",
    entry = "same functions as llm.dialects.openai",
    dependencies = { "core.json", "llm.message" }, tests = "modules/llm/tests/dialect_suite.lua",
  },
  {
    name = "llm.tools", path = "modules/llm/tools.lua", kind = "pure", deterministic = true,
    summary = "Tool registry with JSON-schema argument checks; from_commands exposes an allow-list of program commands as tools.",
    entry = "Tools.new(); add{name, description, parameters, handler}; call(name, args); specs; Tools.from_commands(commands, allow)",
    dependencies = { "none (a commands instance is passed in)" }, tests = "modules/llm/tests/agent_suite.lua",
  },
  {
    name = "llm.agent", path = "modules/llm/agent.lua", kind = "pure", deterministic = true,
    summary = "The agent loop as a state machine: ask, run tools, ask again, with limits; watches an event bus; JSON-safe snapshot.",
    entry = "Agent.new({client=, system=, tools=, state=, limits=}); send; update(dt); observe; watch(bus, names); cancel; snapshot/restore",
    dependencies = { "core.json", "llm.message" }, tests = "modules/llm/tests/agent_suite.lua",
  },
  {
    name = "llm.conversation", path = "modules/llm/conversation.lua", kind = "pure", deterministic = true,
    summary = "A character to talk to: a persona (content data) over an agent, with memory.",
    entry = "Conversation.new({client=, persona=}); say(text, callbacks); update(dt); Conversation.system_prompt(persona)",
    dependencies = { "llm.agent" }, tests = "modules/llm/tests/agent_suite.lua",
  },
  {
    name = "llm.transcript", path = "modules/llm/transcript.lua", kind = "pure", deterministic = true,
    summary = "Scripted and recorded replies, replayed through a stand-in client: agent tests with no network.",
    entry = "Transcript.new(); reply(text | parts); fail(code, message); client(); record(client); to_table/from_table",
    dependencies = { "llm.message" }, tests = "modules/llm/tests/agent_suite.lua",
  },
  {
    name = "llm.providers", path = "modules/llm/providers.lua", kind = "pure", deterministic = true,
    summary = "Endpoint registry as data: presets for LAN and remote servers, validation that refuses secrets, save/load through an injected store.",
    entry = "Providers.new({store=}); from_preset(id, fields); add/update/remove/get/list; set_default; save/load; Providers.PRESETS",
    dependencies = { "none (a store is passed in)" }, tests = "modules/llm/tests/providers_suite.lua",
  },
  {
    name = "llm.credentials", path = "modules/llm/credentials.lua", kind = "adapter", deterministic = true,
    summary = "API keys by reference (env:, key:) over modules.secrets backends: environment, OS keychain with the key on stdin, private-file fallback with a warning, a program's shared secrets store, redaction; fails with a clear message when modules/secrets is missing.",
    entry = "Credentials.new({backends=}); get/set/delete(ref); describe(ref); redact(text); Credentials.default_backends; memory/env/keychain/file/store(secrets_store)",
    dependencies = { "secrets.backends", "io.popen (injected)", "core.json" }, tests = "modules/llm/tests/credentials_suite.lua",
  },
  {
    name = "llm.transport", path = "modules/llm/transport.lua", kind = "adapter", deterministic = false,
    summary = "A re-export of modules.web.transport (temporary files labelled llm); fails with a clear message when modules/web is missing.",
    entry = "Transport.run(args, ctx) (a jobs function); pick(url); available(); fake(script); write_private(path, text); temp_files()",
    dependencies = { "web.transport" }, tests = "modules/llm/tests/web_suite.lua",
  },
  {
    name = "llm.client", path = "modules/llm/client.lua", kind = "adapter", deterministic = false,
    summary = "Non-blocking chat and model listing: handles, streaming deltas, bounded retries, usage totals, errors as data, redaction.",
    entry = "Client.new({provider=, credentials=, jobs=, transport=}); chat(request) -> handle; models(); update(); cancel; usage",
    dependencies = { "core.jobs", "web.http", "llm.sse", "a dialect" }, tests = "modules/llm/tests/client_suite.lua",
  },
  {
    name = "llm.media", path = "modules/llm/media.lua", kind = "adapter", deterministic = true,
    summary = "Image parts from a file, bytes, ImageData or a screenshot.",
    entry = "Media.image_file(path, fs); image_bytes(bytes, mime); image_data(imagedata); capture(done)",
    dependencies = { "core.fs", "love.data", "love.graphics (capture only)" }, tests = "modules/llm/tests/client_suite.lua",
  },
  {
    name = "llm.ui.providers", path = "modules/llm/ui/providers.lua", kind = "ui", deterministic = true,
    summary = "Prebuilt settings screen: list, add from a preset, edit, remove and test providers; key entry in a password field; where the key is stored.",
    entry = "Panel.new({providers=, credentials=, client=}); draw(ui, rect); update(dt)",
    dependencies = { "core widgets", "llm.providers", "llm.credentials" }, tests = "modules/llm/tests/providers_ui_suite.lua",
  },
}

Manifest.by_name = {}
for _, module in ipairs(Manifest.modules) do Manifest.by_name[module.name] = module end

--- One module's entry by name; and the whole manifest as plain data.
function Manifest.get(name) return Manifest.by_name[name] end

--- The whole manifest as plain data: { version, audience, modules }.
function Manifest.describe()
  return { version = Manifest.version, audience = Manifest.audience, modules = Manifest.modules }
end

return Manifest
