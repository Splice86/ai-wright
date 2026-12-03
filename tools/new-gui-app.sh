#!/bin/sh
# Deprecated name: tools/new-program.sh does this now. Kept so existing habits keep working.
echo "new-gui-app.sh is deprecated; use tools/new-program.sh" >&2
exec "$(dirname -- "$0")/new-program.sh" "$@"
