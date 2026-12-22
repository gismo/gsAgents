# Design record: one memory cap and one job pool for all sessions (0.13.0)

**Date:** 2026-12-22 · **Branch:** `release-0.13.0`, on top of `release-0.12.0`
**Status:** implemented and tested on one machine (Fedora 44, systemd 259, GNU make 4.4.1).
Not yet used in a real `/gismo:implement` run.

## 1. Why

`-j` was capped per build, and nothing bounded the sum over sessions. On the maintainer's machine
(30.6 GiB RAM, zram swap) swap was full with about 10 GiB available, while four sessions at `-j4`
could ask for about 13 GiB: single G+Smo files peaked at 0.50 to 0.84 GiB in a release build.

## 2. Decisions

Settled with the maintainer: a default cap of a third of RAM; tests and example runs under the
same cap; no per-build `-j` limit any more.

- **In the scripts, not in `gismo:builder`.** Implementers, test-writers and `run_unittests.sh`
  call `build_target.sh` without that agent.
- **The cap sits on a systemd user slice**, which bounds the sum. Limits on each scope would not.
- **`OOMPolicy=continue` per scope.** With systemd's default one killed compiler ends the whole
  build: `make` exited 143 instead of reporting the failed job.
- **No swap and no `MemoryHigh`.** zram swap is RAM. Without swap little can be reclaimed, so a
  soft limit would stall builds rather than end them.
- **The cap is not lowered while something runs in the slice**, because that would kill it.
- **The pool goes through `MAKEFLAGS`.** `-j` on make's command line resets the jobserver.
- **The pool is refilled by the first build that finds itself alone.** A `make` ended by SIGKILL
  does not return its slots, and a FIFO loses its content when nobody holds it open.
- **Limits live in `~/.config/gismo-dev/limits.json`**: they describe the machine, not a checkout.
- **A memory kill is named.** `run_capped.sh` reads the scope's kernel counter (`oom_kill`) and
  prints `run_capped: memory kill`. An exit code alone cannot tell it from a crash of the program.

## 3. Found while testing

- `systemd-run` expands `$NAME` in the command's arguments; the wrapper turns that off.

## 4. Left open

- The kernel ends the largest process in the slice, which can belong to another session. The one
  serial retry is the answer to that for builds; a test run is repeated by the agent.
- Memory of debug builds and of the heaviest G+Smo files was not measured. If kills are common,
  lower `pool_jobs` before raising the cap.
- `make` typed in a terminal is not covered.
- `expect_red.sh`, on `release-0.11.0`, counts a crash as a red test. When that work lands on top
  of this, it must reject a run that reports a memory kill, or such a run passes as proof of a bug.
