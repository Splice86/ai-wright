---
description: Build a new AI-first LÖVE program with the ai-wright development platform
argument-hint: "[program idea]"
---
Read START_HERE.md, AGENTS.md and .agents/skills/ai-wright-program-dev/SKILL.md first.

Build or extend a LÖVE program for this idea: ${@:-a small playable program}.

Requirements:
- Keep mechanics in pure Lua modules with no love.* calls.
- Put all rendering, input and audio behind adapters and ai-wright UI.
- Use stable IDs, explicit rects, and the existing ai-wright widgets.
- Add a startup path that calls host.dev (the ` panel, pins, hot reload) and at least one worker-thread test suite.
- Add structured ledger logs for commands, state changes, reloads and errors.
- Put every definition (unit, item, level) in its own data file under modules/program/content/<kind>/ and media under assets/<kind>/.
- Build only what the idea asks for: no extra screens, controls, options or effects.
- Verify with `love . --test`, a reload, and one screenshot if the result is visible, before reporting.
- Report changed files, reload report, test results, and screenshot paths.
