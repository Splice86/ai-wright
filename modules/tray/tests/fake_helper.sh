#!/bin/sh
# A stand-in tray helper for the suites: speaks the protocol of docs/TRAY.md and shows nothing.
#
#   sh fake_helper.sh MODE MARK [--probe | --id ID]
#
# MARK is a file it appends each command line it reads to, then "quit" or "eof" as it leaves
# ("-" for none). MODE:
#   normal       ready, then "applied" per command; a menu with an item "open" is "chosen" at once
#   click        as normal, and the icon is clicked once after ready
#   garbage      as normal, after lines that are not the protocol, then one good "activated"
#   die          ready, then exits 3 with a line on stderr
#   stubborn     ignores quit (only TERM or KILL ends it)
#   unavailable  answers --probe with ok false
mode=$1
mark=$2
shift 2

note() { if [ "$mark" != "-" ]; then printf '%s\n' "$1" >> "$mark"; fi; }

if [ "$1" = "--probe" ]; then
  if [ "$mode" = "unavailable" ]; then
    echo '{"event":"probe","ok":false,"reason":"no tray host (fake)"}'
    exit 1
  fi
  echo '{"event":"probe","ok":true,"backend":"fake","protocol":1}'
  exit 0
fi

echo "{\"event\":\"ready\",\"backend\":\"fake\",\"pid\":$$,\"protocol\":1}"
case "$mode" in
  die) echo "boom: the fake helper fell over" >&2; exit 3 ;;
  click) echo '{"event":"activated"}' ;;
  garbage)
    echo 'not json at all'
    echo '{"event":"nonsense"}'
    echo '{"event":"chosen"}'
    echo '[1,2]'
    echo '{"event":"activated"}' ;;
esac

while IFS= read -r line; do
  note "$line"
  case "$line" in
    *'"cmd":"quit"'*)
      if [ "$mode" != "stubborn" ]; then note quit; exit 0; fi ;;
    *'"cmd":"menu"'*)
      echo '{"event":"applied","cmd":"menu"}'
      case "$line" in *'"id":"open"'*) echo '{"event":"chosen","id":"open"}' ;; esac ;;
    *'"cmd":"set"'*) echo '{"event":"applied","cmd":"set"}' ;;
    *'"cmd":"hide"'*) echo '{"event":"applied","cmd":"hide"}' ;;
    *'"cmd":"show"'*) echo '{"event":"applied","cmd":"show"}' ;;
  esac
done
note eof
exit 0
