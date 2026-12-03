#!/bin/sh
# Deprecated name: tools/run-program.sh does this now. Kept so existing habits keep working.
echo "run-app.sh is deprecated; use tools/run-program.sh" >&2
exec "$(dirname -- "$0")/run-program.sh" "$@"
