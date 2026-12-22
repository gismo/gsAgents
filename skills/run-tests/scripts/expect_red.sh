#!/usr/bin/env bash
# expect_red.sh — check that the named unit tests FAIL (the "red" run of a regression test
# written before its fix), and report that as STATUS: OK.
#
# Usage: expect_red.sh <TestName>... -- <test file>...
#   TestName    selector handed to run_unittests.sh --no-build (prefix-matched by the binary)
#   test file   the file(s) holding the tests; their md5sum is printed first, so the red
#               run is tied to the exact test source it ran against
#
# Each name is run once; the runner's output is passed through. A test is red when the
# runner started the binary, a test matched, and the binary exited non-zero other than 126
# or 127 (the binary could not be executed, e.g. a missing shared library; a status above
# 128 is a crash and is labelled with its signal). A run that lost a process to the memory
# cap is not red: it says nothing about the test. Only the exit status and the strings
# `run_unittests: finished in`, `Did not find any matching test` and
# `run_capped: memory kill` are read; failure
# messages are not parsed and other failing tests do not matter. Every name is run. An
# empty name is a usage error: an empty selector matches every test.
#
# Exit: 0 every named test is red (last line STATUS: OK), 1 some test is not red
#       (STATUS: FAIL; reasons: setup error, killed for memory, no matching test, could not
#       execute, passed),
#       2 bad usage, an empty name or a missing test file (STATUS: FAIL).
#
# Known limits: the binary exits with its number of failed checks, so a test with 129 or
# more failed checks is labelled as a signal (still red), one with exactly 256 wraps to
# status 0 and reads as passed, and one with exactly 126 or 127 failed checks reads as not
# executable.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$SCRIPT_DIR/run_unittests.sh"

usage() {
    echo "Usage: expect_red.sh <TestName>... -- <test file>..." >&2
    echo "STATUS: FAIL"
    exit 2
}

names=(); files=(); seen=0
for a in "$@"; do
    if [ "$seen" -eq 0 ] && [ "$a" = "--" ]; then seen=1
    elif [ "$seen" -eq 0 ]; then names+=("$a")
    else files+=("$a"); fi
done
[ "$seen" -eq 1 ] && [ "${#names[@]}" -gt 0 ] && [ "${#files[@]}" -gt 0 ] || usage
for t in "${names[@]}"; do [ -n "$t" ] || usage; done

md5sum "${files[@]}" || { echo "STATUS: FAIL"; exit 2; }

all_red=1
for t in "${names[@]}"; do
    out="$(bash "$RUNNER" --no-build "$t" 2>&1)"; rc=$?
    printf '%s\n' "$out"
    reason=""
    if ! grep -q '^run_unittests: finished in' <<<"$out"; then reason="setup error"
    elif grep -q '^run_capped: memory kill' <<<"$out"; then reason="killed for memory"
    elif grep -q 'Did not find any matching test' <<<"$out"; then reason="no matching test"
    elif [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ]; then reason="could not execute"
    elif [ "$rc" -eq 0 ]; then reason="passed"; fi
    if [ -n "$reason" ]; then
        echo "NOT RED: $t ($reason)"; all_red=0
    elif [ "$rc" -gt 128 ]; then echo "RED: $t (signal $((rc - 128)))"
    else echo "RED: $t (exit $rc)"; fi
done

if [ "$all_red" -eq 1 ]; then echo "STATUS: OK"; exit 0; fi
echo "STATUS: FAIL"; exit 1
