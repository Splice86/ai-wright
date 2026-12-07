#!/bin/sh
# Regenerate docs/LOVE_API_INDEX.md from the maintained love-api tree.
# This does not touch love2d.org (which is Cloudflare-protected).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CACHE=${LOVE_API_CACHE:-"${TMPDIR:-/tmp}/ai-wright-api"}
TARBALL="$CACHE/love-api.tar.gz"
SRC="$CACHE/love-api-master"
URL=${LOVE_API_URL:-'https://codeload.github.com/love2d-community/love-api/tar.gz/refs/heads/master'}

for tool in curl tar love; do
  command -v "$tool" >/dev/null 2>&1 || { echo "fetch-love-api: missing $tool" >&2; exit 2; }
done

mkdir -p "$CACHE"
curl -L --fail --silent --show-error --retry 5 --retry-delay 2 -o "$TARBALL" "$URL"
rm -rf "$SRC"
tar xzf "$TARBALL" -C "$CACHE"
[ -f "$SRC/love_api.lua" ] || { echo "fetch-love-api: love_api.lua not found" >&2; exit 1; }

cd "$ROOT"
love tools/love-api-index --api "$SRC" --out "$ROOT/docs/LOVE_API_INDEX.md"
