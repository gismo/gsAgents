#!/usr/bin/env bash
# gismo_limits.sh — machine-wide limits shared by every G+Smo build and test run.
#
# Source it:   source gismo_limits.sh; gismo_limits
# Inspect:     gismo_limits.sh
# Write:       gismo_limits.sh set <memory_max_gib> [pool_jobs]
#
# Exports: GISMO_MEMORY_MAX_GIB  memory cap for the sum of all wrapped commands, in GiB
#                                (may be fractional)
#          GISMO_POOL_JOBS       job slots shared by all builds; each running build also has
#                                make's one implicit job
#
# Resolution order, per value:
#   1. A pre-set environment variable holding a positive number.
#   2. ${XDG_CONFIG_HOME:-~/.config}/gismo-dev/limits.json
#      ({"memory_max_gib": 10, "pool_jobs": 8}); both keys are optional.
#   3. memory: a third of RAM, rounded down, at least 2 GiB.
#      pool: cap / 1.25 GiB per job, at most nproc/2, at least 1.
#
# The limits describe the machine and not a checkout, hence not .claude/gismo-dev.local.json.

GISMO_LIMITS_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/gismo-dev/limits.json"

_gismo_positive() { # value, kind (int|num)
    case "$2" in
        int) [[ "$1" =~ ^[0-9]+$ ]] || return 1 ;;
        *)   [[ "$1" =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1 ;;
    esac
    [[ "$1" =~ [1-9] ]]
}

_gismo_limits_get() { # key
    [ -f "$GISMO_LIMITS_FILE" ] || return 0
    python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],''))" \
        "$GISMO_LIMITS_FILE" "$1" 2>/dev/null
}

gismo_limits() {
    local np half
    if ! _gismo_positive "${GISMO_MEMORY_MAX_GIB:-}" num; then
        GISMO_MEMORY_MAX_GIB="$(_gismo_limits_get memory_max_gib)"
        _gismo_positive "$GISMO_MEMORY_MAX_GIB" num ||
            GISMO_MEMORY_MAX_GIB="$(awk '/^MemTotal:/ { g = int($2 / 1048576 / 3) }
                                         END { print (g < 2 ? 2 : g) }' /proc/meminfo 2>/dev/null || echo 2)"
    fi
    if ! _gismo_positive "${GISMO_POOL_JOBS:-}" int; then
        GISMO_POOL_JOBS="$(_gismo_limits_get pool_jobs)"
        if ! _gismo_positive "$GISMO_POOL_JOBS" int; then
            np="$(nproc 2>/dev/null || echo 4)"; half=$(( np / 2 ))
            GISMO_POOL_JOBS="$(LC_ALL=C awk -v m="$GISMO_MEMORY_MAX_GIB" -v h="$half" \
                'BEGIN { p = int(m / 1.25); if (p > h) p = h; print (p < 1 ? 1 : p) }')"
        fi
    fi
    export GISMO_MEMORY_MAX_GIB GISMO_POOL_JOBS
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -u
    if [ "${1:-}" = "set" ]; then
        _gismo_positive "${2:-}" num && { [ -z "${3:-}" ] || _gismo_positive "$3" int; } || {
            echo "usage: gismo_limits.sh set <memory_max_gib> [pool_jobs]" >&2; echo "STATUS: FAIL"; exit 2; }
        mkdir -p "$(dirname "$GISMO_LIMITS_FILE")" || { echo "STATUS: FAIL"; exit 1; }
        if [ -n "${3:-}" ]; then
            printf '{\n  "memory_max_gib": %s,\n  "pool_jobs": %s\n}\n' "$2" "$3"
        else
            printf '{\n  "memory_max_gib": %s\n}\n' "$2"
        fi > "$GISMO_LIMITS_FILE" || { echo "STATUS: FAIL"; exit 1; }
        echo "Wrote $GISMO_LIMITS_FILE"
    elif [ -n "${1:-}" ]; then
        echo "usage: gismo_limits.sh [set <memory_max_gib> [pool_jobs]]" >&2; echo "STATUS: FAIL"; exit 2
    fi
    gismo_limits
    echo "GISMO_MEMORY_MAX_GIB=$GISMO_MEMORY_MAX_GIB"
    echo "GISMO_POOL_JOBS=$GISMO_POOL_JOBS"
    echo "STATUS: OK"
fi
