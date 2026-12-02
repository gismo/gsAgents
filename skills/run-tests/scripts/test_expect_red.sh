#!/usr/bin/env bash
# Tests for expect_red.sh. Usage: bash test_expect_red.sh
# The real run_unittests.sh runs against a stub `bin/unittests` in a temporary build
# directory (GISMO_ROOT / GISMO_BUILD_DIR are pre-set, which gismo_env.sh honours), so no
# G+Smo tree is needed. The stub's behaviour is chosen per test name:
#   pass -> exit 0, fail1 / fail2 -> exit 1 / 2, crash -> exit 139,
#   nomatch -> print the no-match message and exit 1, noexec126 / noexec127 -> exit 126 / 127.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ER="$HERE/expect_red.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; failn=0
check() { # name, condition exit code
    if [ "$2" -eq 0 ]; then pass=$((pass+1)); echo "ok   $1"; else failn=$((failn+1)); echo "FAIL $1"; fi
}

mkdir -p "$T/root/bin" "$T/empty"
: > "$T/root/CMakeCache.txt"
: > "$T/empty/CMakeCache.txt"
cat > "$T/root/bin/unittests" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    pass)    exit 0 ;;
    fail1)   echo "1 failure"; exit 1 ;;
    fail2)   echo "2 failures"; exit 2 ;;
    crash)   exit 139 ;;
    nomatch) echo "Did not find any matching test."; exit 1 ;;
    noexec126) exit 126 ;;
    noexec127) exit 127 ;;
esac
exit 0
EOF
chmod +x "$T/root/bin/unittests"
printf 'TEST(x) {}\n' > "$T/a_test.cpp"
printf 'TEST(y) {}\n' > "$T/b_test.cpp"

run() { # args to expect_red.sh; sets out, rc
    out="$(GISMO_ROOT="$T/root" GISMO_BUILD_DIR="${BUILD:-$T/root}" bash "$ER" "$@" 2>/dev/null)"; rc=$?
}
last() { printf '%s\n' "$out" | tail -n1; }
has() { printf '%s\n' "$out" | grep -qxF "$1"; }

run fail1 -- "$T/a_test.cpp"
check "exit 1: RED line" $(has "RED: fail1 (exit 1)"; echo $?)
check "exit 1: STATUS OK, exit 0" $([ "$(last)" = "STATUS: OK" ] && [ "$rc" -eq 0 ]; echo $?)

run fail2 -- "$T/a_test.cpp"
check "exit 2: RED line (two failed checks, not a setup error)" $(has "RED: fail2 (exit 2)"; echo $?)
check "exit 2: STATUS OK, exit 0" $([ "$(last)" = "STATUS: OK" ] && [ "$rc" -eq 0 ]; echo $?)

run crash -- "$T/a_test.cpp"
check "exit 139: RED by signal 11" $(has "RED: crash (signal 11)"; echo $?)
check "exit 139: STATUS OK, exit 0" $([ "$(last)" = "STATUS: OK" ] && [ "$rc" -eq 0 ]; echo $?)

run pass -- "$T/a_test.cpp"
check "exit 0: NOT RED (passed)" $(has "NOT RED: pass (passed)"; echo $?)
check "exit 0: STATUS FAIL, exit 1" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 1 ]; echo $?)

run nomatch -- "$T/a_test.cpp"
check "no match: NOT RED (no matching test)" $(has "NOT RED: nomatch (no matching test)"; echo $?)
check "no match: STATUS FAIL, exit 1" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 1 ]; echo $?)

run noexec127 -- "$T/a_test.cpp"
check "exit 127: NOT RED (could not execute)" $(has "NOT RED: noexec127 (could not execute)"; echo $?)
check "exit 127: STATUS FAIL, exit 1" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 1 ]; echo $?)

run noexec126 -- "$T/a_test.cpp"
check "exit 126: NOT RED (could not execute)" $(has "NOT RED: noexec126 (could not execute)"; echo $?)
check "exit 126: STATUS FAIL, exit 1" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 1 ]; echo $?)

BUILD="$T/empty" run fail1 -- "$T/a_test.cpp"
check "binary missing: NOT RED (setup error)" $(has "NOT RED: fail1 (setup error)"; echo $?)
check "binary missing: STATUS FAIL, exit 1" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 1 ]; echo $?)

run fail1 pass -- "$T/a_test.cpp"
check "red + passing: both lines" $(has "RED: fail1 (exit 1)" && has "NOT RED: pass (passed)"; echo $?)
check "red + passing: STATUS FAIL, exit 1" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 1 ]; echo $?)

run pass fail1 -- "$T/a_test.cpp"
check "passing first: later test still run" $(has "NOT RED: pass (passed)" && has "RED: fail1 (exit 1)"; echo $?)

run fail1 crash -- "$T/a_test.cpp"
check "two red: both lines" $(has "RED: fail1 (exit 1)" && has "RED: crash (signal 11)"; echo $?)
check "two red: STATUS OK, exit 0" $([ "$(last)" = "STATUS: OK" ] && [ "$rc" -eq 0 ]; echo $?)

run fail1 -- "$T/a_test.cpp" "$T/b_test.cpp"
check "md5 line of each test file" $(has "$(md5sum "$T/a_test.cpp")" && has "$(md5sum "$T/b_test.cpp")"; echo $?)

run fail1 "$T/a_test.cpp"
check "no --: STATUS FAIL, exit 2" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 2 ]; echo $?)
run fail1 --
check "no test file: STATUS FAIL, exit 2" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 2 ]; echo $?)
run -- "$T/a_test.cpp"
check "no test name: STATUS FAIL, exit 2" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 2 ]; echo $?)
run "" -- "$T/a_test.cpp"
check "empty test name: STATUS FAIL, exit 2" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 2 ]; echo $?)
run fail1 "" -- "$T/a_test.cpp"
check "empty name among others: exit 2, no test was run" $([ "$rc" -eq 2 ] && ! printf '%s\n' "$out" | grep -q 'RED:'; echo $?)
run fail1 -- "$T/missing_test.cpp"
check "missing test file: STATUS FAIL, exit 2" $([ "$(last)" = "STATUS: FAIL" ] && [ "$rc" -eq 2 ]; echo $?)
check "missing test file: no test was run" $(! printf '%s\n' "$out" | grep -q 'RED:'; echo $?)

echo "passed=$pass failed=$failn"
[ "$failn" -eq 0 ]
