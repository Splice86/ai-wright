#!/bin/sh
# Install the agent setup into a program directory, under the names the tools look for.
#
#   agent/install.sh DIR
#
# Writes DIR/.mcp.json (Claude Code), DIR/.pi/ (Pi: tools, settings, prompts) and
# DIR/.agents/skills/ (the workflow skill). An existing file is left alone.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: agent/install.sh DIR" >&2; exit 2; }
dir=$1

put() {
  [ -e "$2" ] && return 0
  mkdir -p "$(dirname -- "$2")"
  cp "$1" "$2"
}

put "$here/claude-code/mcp.json" "$dir/.mcp.json"
put "$here/pi/mcp.json" "$dir/.pi/mcp.json"
put "$here/pi/settings.json" "$dir/.pi/settings.json"
for f in "$here"/prompts/*.md; do put "$f" "$dir/.pi/prompts/${f##*/}"; done
put "$here/skills/ai-wright-program-dev/SKILL.md" "$dir/.agents/skills/ai-wright-program-dev/SKILL.md"
