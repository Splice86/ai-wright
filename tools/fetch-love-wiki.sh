#!/bin/sh
# Fetch/update the offline LÖVE wiki text snapshot.
#
# The archive is 83.5 MB and the source host throttles a single stream. This script
# downloads it in parallel byte ranges, verifies the Git blob SHA, extracts it, and
# converts the 1,984 HTML pages to text for grep/LLM use.
#
#   tools/fetch-love-wiki.sh
#   tools/fetch-love-wiki.sh --from /tmp/love2d.org.7z
#
# Requires: curl, 7z, lynx, git. The wiki's text is under the GNU Free Documentation License 1.3.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TARGET=${WIKI_TARGET:-"$ROOT/docs/love2d-wiki"}
CACHE=${WIKI_CACHE:-"${TMPDIR:-/tmp}/ai-wright-wiki"}
URL=${WIKI_URL:-'https://raw.githubusercontent.com/lua-rocks/love2d-wiki-archive/main/love2d.org.7z'}
SIZE=83500030
BLOB_SHA=98fc881b7040ec8ca4777b42b8d74e50ec480e32
CHUNKS=${WIKI_CHUNKS:-16}
PARALLEL=${WIKI_PARALLEL:-8}
ARCHIVE="$CACHE/love2d.org.7z"

case "${1:-}" in
  -h|--help)
    echo "usage: tools/fetch-love-wiki.sh [--from ARCHIVE]"
    echo "  downloads the LÖVE wiki archive, verifies its blob SHA, extracts and converts it"
    exit 0
    ;;
  --from)
    [ $# -ge 2 ] || { echo "fetch-love-wiki: --from needs a path" >&2; exit 2; }
    ARCHIVE=$2
    ;;
  "") ;;
  *) echo "fetch-love-wiki: unknown argument: $1" >&2; exit 2 ;;
esac

for tool in curl 7z lynx git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "fetch-love-wiki: missing $tool" >&2; exit 2; }
done

if [ ! -f "$ARCHIVE" ]; then
  mkdir -p "$CACHE"
  chunk=$(( (SIZE + CHUNKS - 1) / CHUNKS ))
  fetch_one() {
    i=$1
    start=$(( i * chunk ))
    end=$(( start + chunk - 1 ))
    [ "$end" -ge "$SIZE" ] && end=$((SIZE - 1))
    out=$(printf '%s/part-%02d' "$CACHE" "$i")
    curl -L --fail --silent --show-error --retry 8 --retry-delay 2 \
      --range "$start-$end" -o "$out" "$URL"
  }
  i=0
  while [ "$i" -lt "$CHUNKS" ]; do
    j=0
    while [ "$j" -lt "$PARALLEL" ] && [ "$i" -lt "$CHUNKS" ]; do
      fetch_one "$i" &
      i=$((i + 1)); j=$((j + 1))
    done
    wait
  done
  cat "$CACHE"/part-* > "$ARCHIVE"
  rm -f "$CACHE"/part-*
fi

actual=$(git hash-object "$ARCHIVE")
if [ "$actual" != "$BLOB_SHA" ]; then
  echo "fetch-love-wiki: archive hash mismatch" >&2
  echo "  expected $BLOB_SHA" >&2
  echo "  actual   $actual" >&2
  exit 1
fi

rm -rf "$CACHE/extract" "$CACHE/text"
mkdir -p "$CACHE/extract" "$CACHE/text"
7z x -y -o"$CACHE/extract" "$ARCHIVE" >/dev/null
html="$CACHE/extract/love2d.org/wiki"
[ -d "$html" ] || { echo "fetch-love-wiki: wiki HTML not found in archive" >&2; exit 1; }

find "$html" -name '*.html' -print0 | xargs -0 -P "$PARALLEL" -I{} sh -c '
  f="$1"; rel=${f#"$2"/}; out="$3/${rel%.html}.txt"
  mkdir -p "$(dirname "$out")"
  lynx -dump -nolist -width=100 "$f" > "$out" 2>/dev/null
' sh {} "$html" "$CACHE/text"

rm -rf "$TARGET/pages"
mkdir -p "$TARGET"
cp -a "$CACHE/text/." "$TARGET/pages/"
(cd "$TARGET/pages" && find . -type f -printf '%P\n' | sort) > "$TARGET/INDEX.txt"

echo "wiki: $(find "$TARGET/pages" -type f | wc -l) pages"
echo "target: $TARGET"
echo "archive: $ARCHIVE"
