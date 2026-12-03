---
description: Review a game against the AI-first architecture rules
argument-hint: "[paths or feature]"
---
Read START_HERE.md, AGENTS.md and .agents/skills/ai-love-game-dev/SKILL.md.
Review ${@:-the current game} for:
- love.* calls in mechanics modules
- gameplay rules hidden in UI or rendering code
- module-level mutable state and hidden dependencies
- graphics resources without a rebuild/dispose path
- stale closures that would break hot reload
- missing tests for rules and missing screenshots for visuals
- unstructured logging or missing correlation IDs
- content written in code (branches on a kind's name) instead of data files under content/<kind>/
- media loaded by path instead of by id through modules.core.assets
- slow work (network, saving, generation) on the main thread instead of a job
- screens, controls or options that GAME_SPEC.md does not ask for
Return a prioritized list with file references and a minimal fix for each.
