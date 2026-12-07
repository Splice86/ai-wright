#!/bin/sh
# kiosk-install.sh -- the files that start a kiosk program at login: a systemd --user unit (default) or an XDG
# autostart entry. By default it only PRINTS them; nothing on the machine changes.
#
#   tools/kiosk-install.sh PROGRAM [PROGRAM ARGS...]                       print both files (a dry run)
#   tools/kiosk-install.sh --out DIR PROGRAM                           write them under DIR (DIR/systemd/user/...)
#   tools/kiosk-install.sh --install [--kind desktop] PROGRAM          write ONE kind under ~/.config
#   tools/kiosk-install.sh --install --enable PROGRAM                  ... and systemctl --user enable it
#
# Options:
#   --dry-run            print (the default)
#   --out DIR            write under DIR instead of printing
#   --install            write under ${XDG_CONFIG_HOME:-~/.config}; needs one --kind (default systemd)
#   --enable             with --install and --kind systemd: daemon-reload and enable (starts at next login)
#   --kind K             systemd | desktop | both (both only for printing or --out)
#   --name NAME          the unit is ai-wright-kiosk-NAME.service (default: the program's directory name)
#   --love PATH          the LÖVE binary the supervisor runs (default: love on the PATH at run time)
#   --watchdog SECONDS   Type=notify + WatchdogSec (the supervisor pings while the program's heartbeat is fresh)
#   --dev                keep the dev panel (the files set AI_WRIGHT_DEV=0 otherwise)
#   --env NAME=VALUE     more environment for the program (repeatable)
#   --run-opt WORD       an option for kiosk-run.sh, e.g. --run-opt --max-restarts --run-opt 10 (repeatable)
#
# The files run tools/kiosk-run.sh from this checkout, by absolute path: keep the checkout where it is.
# docs/KIOSK.md is the step-by-step guide.
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mode=print
kind=
enable=0
out=
gen=""
add() { gen="$gen$(printf '%s' "$1" | sed "s/'/'\\\\''/g; s/^/'/; s/\$/' /")"; }

while [ $# -gt 0 ]; do
    case $1 in
        --dry-run) mode=print; shift ;;
        --out) [ $# -ge 2 ] || { echo "kiosk-install: --out needs a directory" >&2; exit 2; }; mode=out; out=$2; shift 2 ;;
        --install) mode=install; shift ;;
        --enable) enable=1; shift ;;
        --kind) [ $# -ge 2 ] || { echo "kiosk-install: --kind needs a value" >&2; exit 2; }; kind=$2; shift 2 ;;
        --name|--love|--watchdog|--env|--run-opt)
            [ $# -ge 2 ] || { echo "kiosk-install: $1 needs a value" >&2; exit 2; }
            add "$1"; add "$2"; shift 2 ;;
        --dev) add --dev; shift ;;
        -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        --) shift; break ;;
        -*) echo "kiosk-install: unknown option $1" >&2; exit 2 ;;
        *) break ;;
    esac
done
[ $# -ge 1 ] || { echo "kiosk-install: no program given (see --help)" >&2; exit 2; }
[ -d "$1" ] || [ -f "$1" ] || { echo "kiosk-install: no program at $1" >&2; exit 2; }
program=$(CDPATH= cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")
program=${program%/.}
shift

case $mode in
    install)
        kind=${kind:-systemd}
        [ "$kind" != both ] || { echo "kiosk-install: install one kind (systemd or desktop), not both: both would start the program twice" >&2; exit 2; }
        out=${XDG_CONFIG_HOME:-$HOME/.config} ;;
    *) kind=${kind:-both} ;;
esac
if [ "$enable" = 1 ] && { [ "$mode" != install ] || [ "$kind" != systemd ]; }; then
    echo "kiosk-install: --enable goes with --install --kind systemd" >&2; exit 2
fi

add --runner; add "$here/tools/kiosk-run.sh"; add --kind; add "$kind"
[ "$mode" = print ] || { add --out; add "$out"; }
add "$program"
for word in "$@"; do add "$word"; done

love_bin=${KIOSK_LOVE:-love}
eval "set -- $gen"
written=$("$love_bin" "$here/tools/kiosk-gen" "$@")
printf '%s\n' "$written"

if [ "$mode" = install ]; then
    if [ "$kind" = systemd ]; then
        unit=$(printf '%s\n' "$written" | sed -n 's|^wrote .*/systemd/user/\(.*\.service\)$|\1|p')
        if [ "$enable" = 1 ]; then
            systemctl --user daemon-reload
            systemctl --user enable "$unit"
            echo "enabled $unit: it starts at the next graphical login (now: systemctl --user start $unit)"
        else
            echo "next: systemctl --user daemon-reload && systemctl --user enable --now $unit"
        fi
    else
        echo "next: log out and in again; the session starts it from $out/autostart"
    fi
fi
