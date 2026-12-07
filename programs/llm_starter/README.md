# ai-wright LLM starter

A chat with a language model, and `modules/llm`'s settings screen to choose the provider: a server on the LAN
(llama.cpp, vLLM, Ollama, LM Studio: no key) or a hosted one (OpenAI, Anthropic, OpenRouter: a key, typed into
the settings screen and kept in the system keychain, never in the code or the project). With no provider yet
it opens on the settings screen.

<!-- toolkit only -->
`tools/new-program.sh --kind llm NAME` makes a project from it, with `modules/core`, `modules/llm`,
`modules/web` and `modules/secrets` beside it.
<!-- /toolkit only -->

```sh
love .                       # run it (in the toolkit repository: love programs/llm_starter)
love . --test                # every suite on worker threads, no window and no network
love . --shot /abs/out.png   # one frame, then exit
love . --drive plan.json     # a first run, with no provider: the settings screen, the chat waiting
```

| File | What |
|---|---|
| `main.lua` | the host adapter: the kit (providers and keys in the save directory, `llm/`), the shell, the dev layer |
| `modules/program/chat.lua` | the conversation: what was said, one request at a time to the default provider |
| `modules/program/ui.lua` | the one screen: the chat (`chat:log`, `chat:input`, `chat:send`, `program:settings`) or the settings (`llm:providers:*`, `program:chat`) |
| `modules/program/tests/` | the press-everything test and the chat against a fake transport |

The guide is `docs/LLM.md`; keys are `docs/SECRETS.md`.
