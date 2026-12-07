---
description: Diagnose and fix a visible bug in the running program
argument-hint: "[what looks wrong]"
---
Use the program development tools to inspect the current moment before editing:
1. program_screenshot (and program_state/program_context if available).
2. Identify the layer: mechanics, content, UI, or adapter.
3. Make the smallest change that fixes the cause.
4. Save the change; a watched module reloads by itself (program_reload forces it). Restart
   only for main.lua, conf.lua, the host adapter, window settings or the bridge, and say why.
   If the cause is behaviour in the host, move it into a module first.
5. Capture a new screenshot and compare it with the before image.
6. Run program_test if the change affects logic.
7. If reload fails, read the rollback error and fix it; do not report success.

Problem: ${@:-there is a visible problem}
