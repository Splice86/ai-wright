#!/bin/sh
# Create a self-contained AI-first LÖVE project, including the dev platform.
#
#   tools/new-project.sh myproject
#   tools/new-project.sh "My Project" ~/Projects/myproject
#
# The result has:
#   modules/core/             the toolkit + dev platform
#   modules/program/             the program: rules, a reloadable screen, and tests
#   modules/program/tests/       worker-thread suites; `love . --test` runs them with no window
#   tools/bridge/             the MCP bridge (run by LÖVE): the agent's tools into the running program
#   .pi/mcp.json, .mcp.json   Pi and Claude Code wiring
#   assets/                   images, sounds, music, fonts: media only, found by id
#   START_HERE.md, AGENTS.md, docs/, skill   what an agent reads, in that order
set -eu

usage() {
  echo "usage: new-project.sh NAME [DIR]"
  echo "  creates a self-contained project with the AI development platform"
  exit 2
}

here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ $# -ge 1 ] || usage
case "$1" in -h|--help) usage ;; esac
name=$1
# The name is written into Lua strings, JSON, Markdown and sed replacements. Refuse the
# characters that would break any of them, rather than escaping for each one.
case $name in
  ''|*[\"\\\|\&\`\$/]*)
    echo "refusing: the name must not be empty or contain \" \\ | & \` \$ or /: $name" >&2
    exit 2 ;;
esac
if [ "$(printf '%s' "$name" | LC_ALL=C tr -d '\000-\037\177')" != "$name" ]; then
  echo "refusing: the name must not contain control characters (newline, tab, ...)" >&2
  exit 2
fi
dir=${2:-$PWD/$name}
slug=$(printf '%s' "$name" | tr '[:upper:] ' '[:lower:]-' | tr -cd 'a-z0-9._-')
[ -n "$slug" ] || slug=program

if [ -e "$dir" ]; then
  echo "refusing: $dir already exists" >&2
  exit 1
fi

mkdir -p "$dir"
cp -a "$here/programs/dev_console/." "$dir/"
mkdir -p "$dir/modules"
cp -a "$here/modules/core" "$dir/modules/core"
rm -rf "$dir/modules/core/spec"
mkdir -p "$dir/tools"
cp -a "$here/tools/bridge" "$dir/tools/"
cp -a "$here/tools/run-program.sh" "$here/tools/task.sh" "$here/tools/package.sh" \
  "$here/tools/package-linux.sh" "$here/tools/package-macos.sh" "$here/tools/package-windows.sh" "$dir/tools/"
cp -a "$here/AGENTS.md" "$here/START_HERE.md" "$here/docs" "$dir/"
"$here/agent/install.sh" "$dir"
rm -rf "$dir/.ai-wright"

sed -i "s|t.identity = \"ai-wright-dev-console\"|t.identity = \"$slug\"|;
        s|t.window.title = \"ai-wright dev console\"|t.window.title = \"$name\"|" "$dir/conf.lua"
sed -i "s|ai-wright dev console|$name|g; s|ai-wright-dev-console|$slug|g" "$dir/modules/program/init.lua"

cat > "$dir/.gitignore" <<'EOF'
dist/
*.love
*.tar.gz
*.zip
.ai-wright/run/
.ai-wright/pi-sessions/
.ai-wright/sessions/
.vscode/
.idea/
.DS_Store
EOF

cat > "$dir/README.md" <<EOF
# $name

An AI-first LÖVE program created with the ai-wright development platform.

\`\`\`sh
love .                 # run the program
love . --test          # every suite on worker threads, no window; exit code is the verdict
\`\`\`

Work on it with an agent in a terminal beside the program: start your tool (\`pi\`, or any
MCP client) in this directory. \`.pi/mcp.json\` and \`.mcp.json\` already give it the program's tools.

- Press \` in the program to pause and open the dev panel: a log, STEP, RELOAD, TEST.
- PIN captures the moment you are looking at, with a note. Tell the agent "look at my pin".
- Everything under \`modules/program/\` reloads when it is saved; the host adapter
  (\`modules/program/init.lua\`) and \`main.lua\` do not. Add behaviour as a module and call it
  from the host; then the program does not restart.
- An agent reads \`START_HERE.md\` first.

The toolkit is \`modules/core\` and is vendored, not edited per program. The program's own code is
\`modules/program\`: mechanics in \`rules.lua\` (pure Lua), definitions as data in
\`content/<kind>/\`, presentation in \`ui.lua\` (reloadable), and suites in \`tests/\`.
Media go in \`assets/<kind>/\`. The host is a tiny bootstrap in \`main.lua\`.
EOF

if command -v git >/dev/null 2>&1 && [ ! -d "$dir/.git" ]; then
  ( cd "$dir" && git init -q -b main 2>/dev/null || git init -q
    git add -A
    git -c user.name="LLM" -c user.email="llm@localhost" commit -q -m "Initial AI-first project scaffold"
  )
fi

echo "created $dir"
echo "  run:   cd $dir && love ."
echo "  test:  cd $dir && love . --test"
echo "  agent: start your tool (pi, or any MCP client) in $dir; .pi/mcp.json wires the program's tools"
