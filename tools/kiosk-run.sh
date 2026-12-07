#!/bin/sh
# kiosk-run.sh -- keep an ai-wright program running on an unattended panel.
#
#   tools/kiosk-run.sh [options] PROGRAM [PROGRAM ARGS...]          runs: love PROGRAM ARGS...
#   tools/kiosk-run.sh [options] --cmd COMMAND [ARGS...]    runs any command (a test uses a stub)
#
# It runs the program and waits. When the program exits 0 (a person used the admin exit, or the program decided to end) it
# stops and exits 0. Any other exit -- a crash (70), a timeout (71), a failure, a signal, or a hang it detected
# itself -- is logged, written to a reason file, and the program is started again after a backoff that doubles
# (1, 2, 4 ... up to --backoff-max seconds). More than --max-restarts restarts within --window seconds and it
# gives up (exit 1), so a panel with a broken program does not spin forever; systemd's Restart=on-failure may then
# start the whole thing again later (docs/KIOSK.md).
#
# Options:
#   --name NAME          names the state directories (default: the program's directory name)
#   --love PATH          the LÖVE binary (default $KIOSK_LOVE, else love)
#   --state DIR          kiosk.log, last-exit.json; persistent (default $XDG_STATE_HOME/ai-wright-kiosk/NAME)
#   --runtime DIR        heartbeat, stop, error.json; tmpfs (default $XDG_RUNTIME_DIR/ai-wright-kiosk-NAME)
#   --max-restarts N     restarts allowed within --window (default 5)
#   --window SECONDS     (default 600)
#   --backoff SECONDS    first delay before a restart (default 1); doubles each restart in the window
#   --backoff-max S      (default 60)
#   --stale SECONDS      the program's heartbeat file older than this is a hang: TERM, then KILL (default 60; 0 off)
#   --poll SECONDS       how often it looks (default 1)
#   --grace SECONDS      after TERM, how long before KILL (default 5)
#
# What the program gets in its environment (modules/kiosk reads them; a program without it ignores them):
#   AI_WRIGHT_ERROR_FILE        where the crash handler writes the error (modules/core/crash.lua)
#   AI_WRIGHT_KIOSK_HEARTBEAT   a file to touch every few seconds while the program is alive
#   AI_WRIGHT_KIOSK_STOP        exists when the supervisor itself is stopping: the program may quit
#   AI_WRIGHT_KIOSK_REASON      last-exit.json: why the previous run ended (show it, send it)
#
# Under systemd with Type=notify (NOTIFY_SOCKET set), it sends READY=1 once and WATCHDOG=1 while the program is
# alive and its heartbeat is fresh, so WatchdogSec= catches a frozen supervisor or program.
#
# Exit: 0 the program exited cleanly or the supervisor was stopped (TERM/INT/HUP); 1 gave up; 2 bad arguments.
set -u
umask 077

usage() {
    sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

name=
love_bin=${KIOSK_LOVE:-love}
state=
runtime=
max_restarts=5
window=600
backoff=1
backoff_max=60
stale=60
poll=1
grace=5
cmd_mode=0

need() { [ $# -ge 2 ] || { echo "kiosk-run: $1 needs a value" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
    case $1 in
        --name) need "$@"; name=$2; shift 2 ;;
        --love) need "$@"; love_bin=$2; shift 2 ;;
        --state) need "$@"; state=$2; shift 2 ;;
        --runtime) need "$@"; runtime=$2; shift 2 ;;
        --max-restarts) need "$@"; max_restarts=$2; shift 2 ;;
        --window) need "$@"; window=$2; shift 2 ;;
        --backoff) need "$@"; backoff=$2; shift 2 ;;
        --backoff-max) need "$@"; backoff_max=$2; shift 2 ;;
        --stale) need "$@"; stale=$2; shift 2 ;;
        --poll) need "$@"; poll=$2; shift 2 ;;
        --grace) need "$@"; grace=$2; shift 2 ;;
        --cmd) cmd_mode=1; shift; break ;;
        -h|--help) usage ;;
        --) shift; break ;;
        -*) echo "kiosk-run: unknown option $1" >&2; exit 2 ;;
        *) break ;;
    esac
done
[ $# -ge 1 ] || { echo "kiosk-run: no program given (see --help)" >&2; exit 2; }
for number in "$max_restarts" "$window"; do
    case $number in ''|*[!0-9]*) echo "kiosk-run: not a whole number: $number" >&2; exit 2 ;; esac
done

if [ -z "$name" ]; then
    name=$(basename -- "${1%/}")
    [ "$cmd_mode" = 1 ] || [ "$name" != "." ] || name=$(basename -- "$(pwd)")
fi
name=$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '-')
state=${state:-${XDG_STATE_HOME:-$HOME/.local/state}/ai-wright-kiosk/$name}
runtime=${runtime:-${XDG_RUNTIME_DIR:-/tmp}/ai-wright-kiosk-$name}
mkdir -p "$state" || exit 2
# The runtime directory holds the stop file (its presence lets a locked program quit) and the
# heartbeat the program writes. Without XDG_RUNTIME_DIR it is in /tmp, where another user could
# make it first and plant or link files in it: so it must be this user's own, not a link,
# and writable by no one else; then it is made 0700.
(umask 077 && mkdir -p "$runtime") || exit 2
perms=$(ls -ld "$runtime" | cut -c1-10)
if [ -L "$runtime" ] || [ ! -O "$runtime" ]; then
    echo "kiosk-run: $runtime is not this user's own directory; refusing it (remove it, or pass --runtime)" >&2
    exit 2
fi
case $perms in
    d????w????*|d???????w?*)
        echo "kiosk-run: $runtime is writable by other users ($perms); refusing it (remove it, or pass --runtime)" >&2
        exit 2 ;;
esac
chmod 700 "$runtime" || exit 2

log_file=$state/kiosk.log
reason_file=$state/last-exit.json
heartbeat=$runtime/heartbeat
stop_file=$runtime/stop
error_file=$runtime/error.json
export AI_WRIGHT_ERROR_FILE="$error_file" AI_WRIGHT_KIOSK_HEARTBEAT="$heartbeat" \
    AI_WRIGHT_KIOSK_STOP="$stop_file" AI_WRIGHT_KIOSK_REASON="$reason_file"

log() {
    if [ -f "$log_file" ] && [ "$(wc -c < "$log_file")" -gt 1048576 ]; then mv -f "$log_file" "$log_file.1"; fi
    printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$*" >> "$log_file"
}

json_string() {
    printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\000-\037')"
}

# last-exit.json: what ended the run, for the next run to show or send.
write_reason() {   # reason code ran restarts
    error=null
    if [ -s "$error_file" ]; then error=$(tr -d '\n' < "$error_file"); fi
    printf '{"name":%s,"reason":%s,"exit":%s,"ran":%s,"restarts":%s,"time":%s,"error":%s}\n' \
        "$(json_string "$name")" "$(json_string "$1")" "$2" "$3" "$4" \
        "$(json_string "$(date '+%Y-%m-%dT%H:%M:%S%z')")" "$error" > "$reason_file.tmp" \
        && mv -f "$reason_file.tmp" "$reason_file"
}

notify=0
if [ -n "${NOTIFY_SOCKET:-}" ] && command -v systemd-notify > /dev/null 2>&1; then notify=1; fi
last_ping=0
ping_watchdog() {
    [ "$notify" = 1 ] || return 0
    now=$(date +%s)
    [ $((now - last_ping)) -ge 2 ] || return 0
    last_ping=$now
    systemd-notify WATCHDOG=1 > /dev/null 2>&1 || true
}

stopping=0
sleeper=
trap 'stopping=1; [ -n "$sleeper" ] && kill "$sleeper" 2> /dev/null' TERM INT HUP

nap() {   # an interruptible sleep: a TERM ends it at once
    sleep "$1" & sleeper=$!
    wait "$sleeper" 2> /dev/null
    sleeper=
}

lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a < b) }'; }

# Stop the program: it may quit (the stop file says so), then TERM, then KILL after the grace period.
end_child() {
    : > "$stop_file"
    kill -TERM "$child" 2> /dev/null
    waited=0
    while kill -0 "$child" 2> /dev/null && lt "$waited" "$grace"; do
        nap 0.1
        waited=$(awk -v w="$waited" 'BEGIN { print w + 0.1 }')
    done
    kill -KILL "$child" 2> /dev/null
}

restarts=""     # epoch seconds of the restarts inside the window
attempt=0
log "supervisor start name=$name pid=$$ max_restarts=$max_restarts window=${window}s"
while :; do
    attempt=$((attempt + 1))
    rm -f "$heartbeat" "$stop_file" "$error_file"
    started=$(date +%s)
    if [ "$cmd_mode" = 1 ]; then
        "$@" &
    else
        "$love_bin" "$@" &
    fi
    child=$!
    log "start attempt=$attempt pid=$child"
    if [ "$attempt" = 1 ] && [ "$notify" = 1 ]; then systemd-notify --ready > /dev/null 2>&1 || true; fi

    hung=0
    while kill -0 "$child" 2> /dev/null; do
        [ "$stopping" = 1 ] && break
        if [ "$stale" != 0 ] && [ -f "$heartbeat" ]; then
            age=$(( $(date +%s) - $(stat -c %Y "$heartbeat" 2> /dev/null || date +%s) ))
            if [ "$age" -gt "$stale" ]; then
                log "hang pid=$child heartbeat=${age}s old (limit ${stale}s): ending it"
                hung=1
                end_child
                break
            fi
        fi
        ping_watchdog
        nap "$poll"
    done
    if [ "$stopping" = 1 ]; then
        log "stopping: supervisor got a signal; ending pid=$child"
        end_child
    fi
    wait "$child"
    code=$?
    ran=$(( $(date +%s) - started ))

    if [ "$stopping" = 1 ]; then
        write_reason stopped "$code" "$ran" 0
        log "stopped exit=$code ran=${ran}s"
        exit 0
    fi
    if [ "$hung" = 1 ]; then reason=hang
    elif [ "$code" = 0 ]; then reason=clean
    elif [ "$code" = 70 ]; then reason=crash
    elif [ "$code" = 71 ]; then reason=timeout
    elif [ "$code" -gt 128 ]; then reason="signal $((code - 128))"
    else reason=failed
    fi

    if [ "$code" = 0 ] && [ "$hung" = 0 ]; then
        write_reason clean 0 "$ran" 0
        log "exit=0 ran=${ran}s: clean exit, supervisor stops"
        exit 0
    fi

    now=$(date +%s)
    kept=""
    count=0
    for at in $restarts; do
        if [ $((now - at)) -lt "$window" ]; then kept="$kept $at"; count=$((count + 1)); fi
    done
    restarts=$kept
    write_reason "$reason" "$code" "$ran" "$count"
    if [ "$count" -ge "$max_restarts" ]; then
        log "exit=$code reason=$reason ran=${ran}s: gave up after $count restarts in ${window}s"
        write_reason "gave up: $reason" "$code" "$ran" "$count"
        exit 1
    fi
    delay=$(awk -v b="$backoff" -v n="$count" -v m="$backoff_max" 'BEGIN { d = b * 2 ^ n; if (d > m) d = m; print d }')
    log "exit=$code reason=$reason ran=${ran}s: restart $((count + 1))/$max_restarts in ${delay}s"
    restarts="$restarts $now"

    left=$delay
    while lt 0 "$left" && [ "$stopping" = 0 ]; do
        step=$(awk -v l="$left" -v p="$poll" 'BEGIN { print (l < p) ? l : p }')
        nap "$step"
        ping_watchdog
        left=$(awk -v l="$left" -v s="$step" 'BEGIN { print l - s }')
    done
    if [ "$stopping" = 1 ]; then
        log "stopped during backoff"
        exit 0
    fi
done
