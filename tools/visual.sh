#!/bin/sh
# Capture every visual stress page in every built-in theme.
#
#   tools/visual.sh                 # /tmp/ai-wright-visual
#   tools/visual.sh /path/to/shots
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
program="$here/programs/visual"
out=${1:-/tmp/ai-wright-visual}
mkdir -p "$out"

for theme in dark light midnight ember paper contrast; do
  for page in 1 2 3 4 5 6 7 8; do
    "$here/tools/run-program.sh" "$program" --theme "$theme" --page "$page" \
      --shot "$out/$theme-$page.png"
    echo "wrote $out/$theme-$page.png"
  done
done
