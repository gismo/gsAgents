---
name: run-tests
description: Build and run G+Smo unit tests, optionally filtered to a suite/test/file prefix. Use after any code change to verify correctness; prefer a filtered run for speed, full run for final verification.
argument-hint: "[suite-or-test-prefix]"
allowed-tools: Bash(bash:*)
---

Build the `unittests` target and run it:

```
bash ${CLAUDE_PLUGIN_ROOT}/skills/run-tests/scripts/run_unittests.sh [prefix ...]
```

- Selectors are **prefix-matched** against suite names, test names, and test source file names (see `unittests/main.cpp`). Suites are conventionally named after their file, e.g. suite `gsMatrixOp_test` lives in `unittests/gsMatrixOp_test.cpp`. So `run_unittests.sh gsKnotVector` runs all knot-vector tests.
- No selector = the full suite (use for final verification; it is slower).
- If the selector matches nothing the binary reports "Did not find any matching test" and exits non-zero — check your prefix against the `unittests/*_test.cpp` (or `optional/<module>/unittests/*_test.cpp`) file names.
- `--no-build` as the first argument skips the build step (only when you *just* built `unittests` yourself).
- Last line is `STATUS: OK|FAIL`.

A regression test is written before the fix and must fail on the unfixed code. To check that red run, name the tests and the file that holds them:

```
bash ${CLAUDE_PLUGIN_ROOT}/skills/run-tests/scripts/expect_red.sh <TestName>... -- <test file>...
```

Run it through the evidence logger like any other verification. It prints the `md5sum` of the test files, runs each named test once with `run_unittests.sh --no-build`, and prints `RED: <TestName> (exit N)` for a test that fails. A crash counts as red and is marked `RED: <TestName> (signal N)`. A test that passes, matches nothing, never reached the binary (setup error) or whose binary could not be executed (exit 126 or 127, for example a missing shared library) prints `NOT RED: <TestName> (<reason>)`. An empty `<TestName>` is a usage error (exit 2), since an empty selector matches every test. The last line is `STATUS: OK` only if every named test is red, so the run passes exactly when the tests fail. Build `unittests` first; the script does not.

Notes:
- Submodule tests (e.g. gsKLShell's) compile into the same `unittests` binary when the submodule is enabled, so the same filtering works for them.
- The build requires `GISMO_BUILD_UNITTESTS=ON` in the configured build dir; the script tells you if that's the likely failure.
