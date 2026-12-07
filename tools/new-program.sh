#!/bin/sh
# Start an application from an ai-wright starter.
#
#   tools/new-program.sh myprogram
#   tools/new-program.sh "My Program" ~/Projects/myprogram
#   tools/new-program.sh --kind dashboard "Hall Sensors" ~/Projects/hall-sensors
#
# Kinds:
#   desktop    (default) programs/starter: the desktop shell (menubar, toolbar, sidebar, fields, lists, dialogs,
#              theme switching, keyboard shortcuts) and an automation plan. Run it with tools/run-program.sh, which
#              stages this repository's modules beside it.
#   dashboard  programs/dashboard_starter: one chart fed by a placeholder series, kept on disk by the recorder.
#              Carries modules/core, charts, recorder, web and iot.
#   kiosk      programs/kiosk_starter: a full-screen touch panel with one big button and the admin-exit gesture.
#              Carries modules/core, kiosk, and tools/kiosk-run.sh, kiosk-install.sh and kiosk-gen/.
#   llm        programs/llm_starter: a chat with a language model, and the provider settings screen. Carries
#              modules/core, llm, web and secrets.
#
# A dashboard, kiosk or llm project is self-contained, like one made by tools/new-project.sh: the toolkit (without
# its specs), the packages its kind needs, the dev platform's bridge and agent wiring, AGENTS.md, START_HERE.md,
# docs/, and a git repository. `love . --test` runs its suites and `love .` runs it. The program's own code is
# main.lua (the host adapter) and modules/program/ (its screen and suites).
set -eu

usage() {
    echo "usage: new-program.sh [--kind desktop|dashboard|kiosk|llm] NAME [DIR]"
    echo "  copies the kind's starter into DIR (default ./NAME) and renames the identity"
    echo "  desktop (default): programs/starter, run with tools/run-program.sh"
    echo "  dashboard, kiosk, llm: a self-contained project with the toolkit and the packages it needs"
    exit 2
}

here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
kind=desktop
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage ;;
        --kind) [ $# -ge 2 ] || usage; kind=$2; shift 2 ;;
        --kind=*) kind=${1#--kind=}; shift ;;
        --) shift; break ;;
        -*) echo "unknown option: $1" >&2; usage ;;
        *) break ;;
    esac
done
case $kind in
    desktop) ;;
    dashboard) packages="charts recorder web iot"; label=dashboard ;;
    kiosk) packages="kiosk"; label=kiosk ;;
    llm) packages="llm web secrets"; label=LLM ;;
    *) echo "refusing: unknown kind '$kind' (desktop, dashboard, kiosk or llm)" >&2; exit 2 ;;
esac
[ $# -ge 1 ] || usage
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

if [ "$kind" = desktop ]; then
    mkdir -p "$dir"
    cp -a "$here/programs/starter/." "$dir/"

    sed -i "s|t.identity = \"ai-wright-starter\"|t.identity = \"$slug\"|;
            s|t.window.title = \"ai-wright starter\"|t.window.title = \"$name\"|" "$dir/conf.lua"
    sed -i "s|ai-wright starter|$name|g; s|Starter application|$name|g" "$dir/main.lua"
    sed -i "s|/tmp/ai-wright-starter-report.json|/tmp/$slug-report.json|;
            s|/tmp/ai-wright-starter.png|/tmp/$slug.png|" "$dir/plan.json"
    sed -i "1s|.*|# $name|" "$dir/README.md"

    echo "created $dir"
    echo "  run:     tools/run-program.sh $dir"
    echo "  drive:   tools/run-program.sh $dir --drive $dir/plan.json"
    echo "  package: tools/package-linux.sh $dir --name \"$name\" --out dist"
    exit 0
fi

# A self-contained project: the starter, the toolkit and the kind's packages, the platform, the guides.
mkdir -p "$dir"
cp -a "$here/programs/${kind}_starter/." "$dir/"
cp -a "$here/modules/core" "$dir/modules/core"
rm -rf "$dir/modules/core/spec"
for package in $packages; do
    cp -a "$here/modules/$package" "$dir/modules/$package"
done
mkdir -p "$dir/tools"
cp -a "$here/tools/bridge" "$dir/tools/"
cp -a "$here/tools/run-program.sh" "$here/tools/task.sh" "$here/tools/package.sh" \
  "$here/tools/package-linux.sh" "$here/tools/package-macos.sh" "$here/tools/package-windows.sh" "$dir/tools/"
if [ "$kind" = kiosk ]; then
    cp -a "$here/tools/kiosk-run.sh" "$here/tools/kiosk-install.sh" "$here/tools/kiosk-gen" "$dir/tools/"
fi
cp -a "$here/AGENTS.md" "$here/START_HERE.md" "$here/docs" "$dir/"
"$here/agent/install.sh" "$dir"
rm -rf "$dir/.ai-wright"

sed -i "s|t.identity = \"ai-wright-$kind-starter\"|t.identity = \"$slug\"|;
        s|ai-wright $label starter|$name|g" "$dir/conf.lua"
sed -i "s|ai-wright $label starter|$name|g;
        s| (in the toolkit repository: love programs/${kind}_starter)||" "$dir/main.lua"
sed -i "s|/tmp/ai-wright-$kind-starter|/tmp/$slug|g" "$dir/plan.json"
sed -i "1s|.*|# $name|;
        s| (in the toolkit repository: love programs/${kind}_starter)||" "$dir/README.md"

# What the starter's README says about the toolkit is not true of the new project.
sed '/^<!-- toolkit only -->$/,/^<!-- \/toolkit only -->$/d' "$dir/README.md" | cat -s > "$dir/README.md.new"
mv "$dir/README.md.new" "$dir/README.md"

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

if command -v git >/dev/null 2>&1 && [ ! -d "$dir/.git" ]; then
    ( cd "$dir" && { git init -q -b main 2>/dev/null || git init -q; }
      git add -A
      git -c user.name="LLM" -c user.email="llm@localhost" commit -q -m "Initial ai-wright $kind program scaffold"
    )
fi

echo "created $dir"
echo "  run:   cd $dir && love ."
echo "  test:  cd $dir && love . --test"
echo "  drive: cd $dir && love . --drive plan.json"
echo "  agent: start your tool (pi, or any MCP client) in $dir; .pi/mcp.json wires the program's tools"
