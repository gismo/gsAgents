#!/usr/bin/env bash
# build_target.sh — the ONLY sanctioned way for agents to build G+Smo targets.
#
# Usage: build_target.sh <target> [jobs] [--yes-really]
#
# Guards (each one has crashed machines or wasted hours before):
#   * an explicit target is REQUIRED — bare `make` builds ALL examples and takes forever
#   * `all` / `examples` are refused unless --yes-really is passed
#   * jobs come from one pool shared by all builds of this user (GISMO_POOL_JOBS slots, see
#     gismo_limits.sh); a build that finds no free slot goes on with its one implicit job
#   * the build runs under the memory cap shared by all builds and runs (run_capped.sh)
#
# [jobs]: 1 builds serially, without the pool. Any other value counts only where the pool
# is unavailable (GNU make older than 4.4, no flock, no XDG_RUNTIME_DIR); there, jobs are
# clamped to the configured cap (default 4, hard cap nproc/2).
#
# A build that lost a process to the memory cap is retried once, serially.
#
# Exit codes: 0 build OK, 2 bad usage/refused, else make's own non-zero code.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="$SCRIPT_DIR/../../dev-config/scripts"
source "$CONFIG_DIR/gismo_env.sh"
source "$CONFIG_DIR/gismo_limits.sh"
gismo_env || exit 2
gismo_limits

TARGET="${1:-}"
shift || true
JOBS_ARG=""
YES_REALLY=0
for a in "$@"; do
    case "$a" in
        --yes-really) YES_REALLY=1 ;;
        *[!0-9]*) echo "build_target: unknown argument '$a'" >&2; echo "STATUS: FAIL"; exit 2 ;;
        *) JOBS_ARG="$a" ;;
    esac
done

if [ -z "$TARGET" ]; then
    echo "build_target: no target given. Bare 'make' builds ALL examples — always name a target." >&2
    echo "usage: build_target.sh <target> [jobs] [--yes-really]" >&2
    echo "STATUS: FAIL"
    exit 2
fi
case "$TARGET" in
    all|examples)
        if [ "$YES_REALLY" -ne 1 ]; then
            echo "build_target: refusing target '$TARGET' (builds everything, very slow)." >&2
            echo "Pass --yes-really if this is intentional." >&2
            echo "STATUS: FAIL"
            exit 2
        fi ;;
esac

# Optional explicit jobs, still clamped by gismo_env's cap logic.
if [ -n "$JOBS_ARG" ]; then
    GISMO_JOBS="$JOBS_ARG"
    np="$(nproc 2>/dev/null || echo 4)"; cap=$(( np / 2 )); [ "$cap" -lt 1 ] && cap=1
    [ "$GISMO_JOBS" -gt "$cap" ] && { echo "build_target: clamping jobs $JOBS_ARG -> $cap (nproc/2 cap)"; GISMO_JOBS="$cap"; }
    [ "$GISMO_JOBS" -lt 1 ] && GISMO_JOBS=1
fi

# --- job pool -------------------------------------------------------------------------
# One GNU make FIFO jobserver for all builds. A FIFO forgets its slots once nobody has it
# open, and a make ended by SIGKILL never returns the slots it holds. Both are repaired on
# entry: init.lock serialises entries, and every build holds users.lock shared while it
# runs, so an entry that gets users.lock exclusively is alone and refills the pool.
POOL_DIR="${GISMO_POOL_DIR:-${XDG_RUNTIME_DIR:+$XDG_RUNTIME_DIR/gismo-build}}"

make_has_fifo() {
    local v
    v="$(make --version 2>/dev/null | sed -n '1s/^GNU Make \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')"
    [ -n "$v" ] && [ "${v% *}" -gt 4 ] || { [ "${v% *}" = 4 ] && [ "${v#* }" -ge 4 ]; }
}

pool_enter() { # opens fd 7 (the FIFO) and fd 9 (users.lock, held shared)
    [ -n "$POOL_DIR" ] && command -v flock >/dev/null 2>&1 && make_has_fifo || return 1
    mkdir -p "$POOL_DIR" 2>/dev/null || return 1
    { exec 8>"$POOL_DIR/init.lock"; } 2>/dev/null || return 1
    if flock -w 10 8 && { [ -p "$POOL_DIR/pool" ] || mkfifo "$POOL_DIR/pool"; } 2>/dev/null &&
       { exec 7<>"$POOL_DIR/pool" 9>"$POOL_DIR/users.lock"; } 2>/dev/null; then
        if flock -xn 9; then
            timeout 0.1 cat <&7 >/dev/null 8>&- 9>&-
            printf '%*s' "$GISMO_POOL_JOBS" '' | tr ' ' '+' >&7
        fi
        flock -s 9
        exec 8>&-
        return 0
    fi
    exec 8>&-
    return 1
}

# run_make MODE LOGFILE: MODE is `pool`, or a number of jobs. The pool goes through MAKEFLAGS
# because -j on the command line resets the jobserver. make must not inherit users.lock:
# a process it leaves behind would keep the pool from being refilled.
run_make() {
    (
        cd "$GISMO_BUILD_DIR" || exit 1
        if [ "$1" = pool ]; then
            exec 7>&- 9>&-
            export MAKEFLAGS="-j$(( GISMO_POOL_JOBS + 1 )) --jobserver-auth=fifo:$POOL_DIR/pool"
            bash "$CONFIG_DIR/run_capped.sh" make "$TARGET"
        else
            bash "$CONFIG_DIR/run_capped.sh" make "$TARGET" -j"$1"
        fi
    ) >"$2" 2>&1
}

memory_kill() { grep -q '^run_capped: memory kill' "$LOG"; }

if [ "$JOBS_ARG" != 1 ] && pool_enter; then
    MODE=pool; how="pool of $GISMO_POOL_JOBS jobs shared by all builds"
else
    MODE="$GISMO_JOBS"; how="-j$GISMO_JOBS"
fi

LOG="$(mktemp "${TMPDIR:-/tmp}/gismo_build_XXXXXX.log")"
echo "build_target: make $TARGET, $how, memory cap $GISMO_MEMORY_MAX_GIB GiB for all builds  (in $GISMO_BUILD_DIR)"
start=$SECONDS
run_make "$MODE" "$LOG"
rc=$?
[ "$MODE" = pool ] && exec 7>&- 9>&-
if [ $rc -ne 0 ] && memory_kill; then
    echo "build_target: a process was killed for memory; retrying once with -j1 (first log: $LOG)"
    LOG="$(mktemp "${TMPDIR:-/tmp}/gismo_build_XXXXXX.log")"
    run_make 1 "$LOG"
    rc=$?
fi
elapsed=$(( SECONDS - start ))
grep '^run_capped: .*without a memory cap' "$LOG" | head -n1

if [ $rc -eq 0 ]; then
    tail -n 3 "$LOG"
    echo "build_target: '$TARGET' built in ${elapsed}s"
    echo "STATUS: OK"
else
    echo "build_target: '$TARGET' FAILED after ${elapsed}s — last 40 lines:" >&2
    tail -n 40 "$LOG" >&2
    if grep -q "No rule to make target" "$LOG"; then
        echo "hint: unknown target — if you added a new .cpp file, reconfigure first: (cd $GISMO_BUILD_DIR && cmake .)" >&2
    fi
    if memory_kill; then
        echo "hint: killed for memory again with one job. This is a resource problem, not a code error: wait for other builds to finish, or raise the cap (see $GISMO_LIMITS_FILE, /gismo:dev-config)" >&2
    fi
    echo "full log: $LOG" >&2
    echo "STATUS: FAIL"
fi
exit $rc
