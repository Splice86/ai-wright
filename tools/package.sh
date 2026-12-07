#!/bin/sh
# Package a LÖVE program that uses ai-wright.
#
#   tools/package.sh programs/starter --platform linux --name Starter
#   tools/package.sh programs/starter --platform windows --love-zip love-11.5-win64.zip
#   tools/package.sh programs/starter --platform macos --love-bundle love.app
#
# The program is copied into a staging directory, the library is added if the program does not carry
# its own copy, and a .love zip is built. Platform-specific wrappers then add the runtime.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
platform=${PLATFORM:-linux}
program=
name=
out=${OUT:-"$PWD/dist"}
love_zip=
love_bundle=
love_bin=
icon=
version=1.0

usage() {
  echo "usage: $0 PROGRAM_DIR [--platform linux|windows|macos] [--name Name] [--out DIR]"
  echo "       [--love-zip love-win64.zip] [--love-bundle love.app] [--love-bin love]"
  echo "       [--icon file] [--version 1.0]"
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --platform) platform=$2; shift 2 ;;
    --name) name=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --love-zip) love_zip=$2; shift 2 ;;
    --love-bundle) love_bundle=$2; shift 2 ;;
    --love-app) love_bundle=$2; shift 2 ;;  # the deprecated name of --love-bundle
    --love-bin) love_bin=$2; shift 2 ;;
    --icon) icon=$2; shift 2 ;;
    --version) version=$2; shift 2 ;;
    -h|--help) usage ;;
    -*) echo "unknown option: $1" >&2; usage ;;
    *) program=$1; shift ;;
  esac
done

[ -n "$program" ] || usage
program=$(cd "$program" && pwd)
[ -f "$program/main.lua" ] || { echo "error: $program/main.lua not found" >&2; exit 1; }
[ -n "$name" ] || name=$(basename "$program")
# One line of printable text: a newline in Name= would add keys of its own to the .desktop file.
name=$(printf '%s' "$name" | tr -d '\000-\037\177' | tr ' ' '-')
[ -n "$name" ] || name=program
safe=$(printf '%s' "$name" | tr -cd 'A-Za-z0-9._-')
case "$safe" in *[!.]*) ;; *) safe=program ;; esac
mkdir -p "$out"
out=$(cd "$out" && pwd)

work="$out/$safe-$platform"
stage="$work/stage"
rm -rf "$work"
mkdir -p "$stage"
cp -R "$program"/. "$stage/"
if [ ! -d "$stage/modules/core" ]; then
  mkdir -p "$stage/modules"
  cp -R "$here/modules/core" "$stage/modules/core"
fi
# Development only: the specs, the dev layer (the ` panel, the agent's tools, the test
# runner), every module's suites, and the project's guidance. A program asks for the dev layer
# through host.dev, which returns nil when it is not there.
rm -rf "$stage/modules/core/spec" "$stage/modules/core/dev" "$stage/modules/core/dev.lua" "$stage/spec" "$stage/.git" \
  "$stage/.ai-wright" "$stage/.pi" "$stage/.mcp.json" "$stage/.agents" "$stage/tools/bridge" \
  "$stage/AGENTS.md" "$stage/START_HERE.md" "$stage/docs" "$stage/PROGRAM_SPEC.md"
for tests in "$stage"/modules/*/tests; do
  [ -d "$tests" ] && rm -rf "$tests"
done
rm -f "$stage"/*.love
( cd "$stage" && zip -q -9 -r "$work/$safe.love" . )

cat > "$work/README.txt" <<TXT
$name $version
Built with ai-wright on LÖVE 11.5.

This package contains $safe.love, a ZIP archive with main.lua and the ai-wright library.
Run it with a LÖVE 11.5 runtime:
  love "$safe.love"

The platform folders contain the same program with a runtime launcher or bundle.
TXT

case "$platform" in
  linux)
    mkdir -p "$work/linux/bin"
    if [ -n "$love_bin" ]; then
      cp "$love_bin" "$work/linux/bin/love"
      chmod +x "$work/linux/bin/love"
    fi
    cp "$work/$safe.love" "$work/linux/$safe.love"
    cat > "$work/linux/run.sh" <<RUN
#!/bin/sh
dir=\$(CDPATH= cd -- "\$(dirname -- "\$0")" && pwd)
if [ -x "\$dir/bin/love" ]; then
  exec "\$dir/bin/love" "\$dir/$safe.love" "\$@"
fi
exec \${LOVE_BIN:-love} "\$dir/$safe.love" "\$@"
RUN
    chmod +x "$work/linux/run.sh"
    cp "$work/linux/run.sh" "$work/linux/$safe"
    chmod +x "$work/linux/$safe"
    if [ -n "$icon" ]; then cp "$icon" "$work/linux/$safe.png"; fi
    {
      printf '%s\n' "[Desktop Entry]" "Type=Application" "Name=$name"
      printf '%s\n' "Comment=ai-wright desktop application" "Exec=$safe" "Terminal=false"
      printf '%s\n' "Categories=Utility;"
      [ -z "$icon" ] || printf '%s\n' "Icon=$safe"
    } > "$work/linux/$safe.desktop"
    ( cd "$work/linux" && tar czf "$out/$safe-linux.tar.gz" . )
    echo "$out/$safe-linux.tar.gz"
    ;;
  windows)
    [ -n "$love_zip" ] || {
      echo "error: --love-zip is required for Windows (download the LÖVE 11.5 win64 zip)" >&2
      exit 1
    }
    mkdir -p "$work/windows"
    unzip -q "$love_zip" -d "$work/windows"
    # The official zip has a single love-* directory; flatten it.
    win_root=$(find "$work/windows" -name love.exe -print -quit)
    [ -n "$win_root" ] || { echo "error: love.exe not found in $love_zip" >&2; exit 1; }
    win_dir=$(dirname "$win_root")
    cp "$work/$safe.love" "$win_dir/$safe.love"
    cat "$win_dir/love.exe" "$work/$safe.love" > "$win_dir/$safe.exe"
    rm -f "$win_dir/love.exe" "$win_dir/$safe.love"
    if [ -n "$icon" ]; then cp "$icon" "$win_dir/$safe.ico"; fi
    ( cd "$win_dir" && zip -q -9 -r "$out/$safe-windows.zip" . )
    echo "$out/$safe-windows.zip"
    ;;
  macos)
    [ -n "$love_bundle" ] || {
      echo "error: --love-bundle is required for macOS (point at love.app)" >&2
      exit 1
    }
    mkdir -p "$work/macos"
    cp -R "$love_bundle" "$work/macos/$safe.app"
    resources="$work/macos/$safe.app/Contents/Resources"
    mkdir -p "$resources"
    cp "$work/$safe.love" "$resources/game.love"
    plist="$work/macos/$safe.app/Contents/Info.plist"
    if [ "$(uname -s)" = "Darwin" ] && command -v plutil >/dev/null 2>&1; then
      plutil -replace CFBundleName -string "$name" "$plist"
      plutil -replace CFBundleDisplayName -string "$name" "$plist"
      plutil -replace CFBundleIdentifier -string "com.example.$safe" "$plist"
      plutil -replace CFBundleShortVersionString -string "$version" "$plist"
      [ -z "$icon" ] || plutil -replace CFBundleIconFile -string "$safe.icns" "$plist"
    else
      echo "warning: plutil not found; edit $plist by hand" >&2
    fi
    if [ -n "$icon" ]; then cp "$icon" "$resources/$safe.icns"; fi
    if command -v ditto >/dev/null 2>&1; then
      ditto -c -k --keepParent "$work/macos/$safe.app" "$out/$safe-macos.zip"
    else
      ( cd "$work/macos" && zip -q -9 -r "$out/$safe-macos.zip" "$safe.app" )
    fi
    echo "$out/$safe-macos.zip"
    ;;
  *)
    echo "error: unknown platform $platform" >&2
    exit 2
    ;;
esac
