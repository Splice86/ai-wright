#!/bin/sh
# Deprecated name: tools/new-project.sh does this now. Kept so existing habits keep working.
echo "new-game.sh is deprecated; use tools/new-project.sh" >&2
exec "$(dirname -- "$0")/new-project.sh" "$@"
