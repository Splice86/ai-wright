---
description: Diagnose and fix a visible bug in the running game
argument-hint: "[what looks wrong]"
---
Use the game development tools to inspect the current moment before editing:
1. game_screenshot (and game_state/game_context if available).
2. Identify the layer: mechanics, content, UI, or adapter.
3. Make the smallest change that fixes the cause.
4. Call game_reload for reloadable paths; otherwise restart and explain why.
5. Capture a new screenshot and compare it with the before image.
6. Run game_test if the change affects logic.
7. If reload fails, read the rollback error and fix it; do not report success.

Problem: ${@:-there is a visible problem}
