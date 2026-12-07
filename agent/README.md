# Agent setup

General configuration and prompts for working on an `ai-wright` program with a coding agent. Nothing
here is needed to use the toolkit itself.

| file | installed as | what |
|---|---|---|
| `claude-code/mcp.json` | `.mcp.json` | gives Claude Code the program's tools through `tools/bridge` |
| `pi/mcp.json`, `pi/settings.json` | `.pi/` | the same for Pi |
| `prompts/*.md` | `.pi/prompts/` | prompt templates: build, fix a visible bug, review the architecture |
| `skills/ai-wright-program-dev/SKILL.md` | `.agents/skills/` | the step-by-step workflow |

`tools/new-project.sh` and `tools/new-program.sh` install these into every program they create. To
install them somewhere else, including in this repository:

```sh
agent/install.sh DIR
```

The installed copies are personal to a checkout: this repository ignores them. The rules an agent
follows are in [`AGENTS.md`](../AGENTS.md).
