#!/usr/bin/env bash
# run_capped.sh — run a command under the memory cap shared by all G+Smo builds and runs.
#
# Usage: run_capped.sh <command> [args...]
#
# The command runs in the foreground in its own systemd scope inside one user slice
# (gismo-build.slice). The cap (GISMO_MEMORY_MAX_GIB, see gismo_limits.sh) sits on the
# slice, so it bounds the sum over all sessions of this user. Swap is off for the slice:
# with zram, swapped pages stay in RAM.
#
# Over the cap, the kernel kills the largest process in the slice, which may belong to
# another session's command. OOMPolicy=continue keeps the rest of the scope alive, so make
# reports the failed job itself; systemd's default would end the whole scope.
#
# Exit code, stdin, stdout, stderr, environment and working directory are the command's
# own. If the kernel killed one of its processes for memory, one line starting with
#     run_capped: memory kill
# follows on stderr; callers look for it to tell a resource problem from a code error.
#
# Without a usable systemd user session the command runs uncapped, after a one-line notice.
#
# While other commands run in the slice the cap is only ever raised: lowering it below
# their usage would kill them.
#
# Overrides for tests: GISMO_SLICE (slice name).
set -u

if [ "${1:-}" = "--in-scope" ]; then
    shift
    signalled=""
    ( trap - INT QUIT; exec "$@" ) <&0 &
    child=$!
    for s in TERM INT HUP; do
        # shellcheck disable=SC2064  # child and s are fixed here
        trap "signalled=1; kill -$s $child 2>/dev/null" "$s"
    done
    # A trapped signal interrupts wait; wait again until the command itself is gone.
    { wait "$child"; rc=$?
      while [ -n "$signalled" ] && kill -0 "$child"; do wait "$child"; rc=$?; done
    } 2>/dev/null
    events="/sys/fs/cgroup$(sed -n 's/^0:://p' /proc/self/cgroup)/memory.events"
    if [ -r "$events" ]; then
        kills="$(awk '$1 == "oom_kill" { print $2 }' "$events")"
        [ "${kills:-0}" -gt 0 ] &&
            echo "run_capped: memory kill: $kills process(es) of this command ended by the kernel (cap: $GISMO_MEMORY_MAX_GIB GiB for all G+Smo builds and runs together)" >&2
    else
        echo "run_capped: no memory controller for user sessions; the command ran without a memory cap" >&2
    fi
    exit "$rc"
fi

[ $# -gt 0 ] || { echo "usage: run_capped.sh <command> [args...]" >&2; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/gismo_limits.sh"
gismo_limits
SLICE="${GISMO_SLICE:-gismo-build.slice}"
SCOPE=(systemd-run --user --scope --quiet --collect "--slice=$SLICE" -p OOMPolicy=continue)
# systemd-run would replace $NAME in the command's arguments. Versions without the option
# do not do that for scopes.
systemd-run --help 2>/dev/null | grep -q -- --expand-environment && SCOPE+=(--expand-environment=no)

# apply_cap: put the cap on the slice; non-zero if the user manager cannot do it.
apply_cap() {
    local want cur dir
    want="$(LC_ALL=C awk -v g="$GISMO_MEMORY_MAX_GIB" 'BEGIN { printf "%.0f", g * 1073741824 }')"
    dir="$(systemctl --user show -p ControlGroup --value "$SLICE" 2>/dev/null)" || return 1
    if [ -n "$dir" ] && grep -qx 'populated 1' "/sys/fs/cgroup$dir/cgroup.events" 2>/dev/null; then
        cur="$(cat "/sys/fs/cgroup$dir/memory.max" 2>/dev/null)"
        [[ "$cur" =~ ^[0-9]+$ ]] && [ "$cur" -ge "$want" ] && return 0
    fi
    systemctl --user set-property --runtime "$SLICE" "MemoryMax=$want" MemorySwapMax=0 2>/dev/null
}

if command -v systemd-run >/dev/null 2>&1 && apply_cap && "${SCOPE[@]}" true 2>/dev/null; then
    exec "${SCOPE[@]}" -- bash "$SCRIPT_DIR/run_capped.sh" --in-scope "$@"
fi
echo "run_capped: no usable systemd user session; running without a memory cap" >&2
exec "$@"
