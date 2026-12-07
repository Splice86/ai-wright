---
description: Review a program against the AI-first architecture rules
argument-hint: "[paths or feature]"
---
Read START_HERE.md, AGENTS.md and .agents/skills/ai-wright-program-dev/SKILL.md.
Review ${@:-the current program} for:
- love.* calls in mechanics modules
- program rules hidden in UI or rendering code
- module-level mutable state and hidden dependencies
- graphics resources without a rebuild/dispose path
- stale closures that would break hot reload
- behaviour added to main.lua, conf.lua or the host adapter instead of a module, so every
  such change needs a restart
- a watch list of individual files instead of the program layer, so a new module needs a
  bootstrap edit (and a restart) to reload
- missing tests for rules and missing screenshots for visuals
- unstructured logging or missing correlation IDs
- content written in code (branches on a kind's name) instead of data files under content/<kind>/
- media loaded by path instead of by id through modules.core.assets
- slow work (network, saving, generation) on the main thread instead of a job
- screens, controls or options that PROGRAM_SPEC.md does not ask for
Return a prioritized list with file references and a minimal fix for each.
