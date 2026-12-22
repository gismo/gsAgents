"""pytest suite for the machine-wide limits: gismo_limits.sh, run_capped.sh, the job pool and
memory retry of build_target.sh, and how expect_red.sh reads a memory kill.

Every test has its own systemd slice, pool directory and G+Smo-like checkout under
``tmp_path``; nothing touches ``gismo-build.slice``. Tests of the cap are skipped where the
user session cannot create capped scopes, tests of the pool where make is older than 4.4.
"""

from __future__ import annotations

import os
import re
import signal
import subprocess
import time
import uuid
from pathlib import Path
from typing import Dict, Iterator, List

import pytest

SKILLS = Path(__file__).resolve().parents[2]
CONFIG = SKILLS / "dev-config" / "scripts"
CAPPED = CONFIG / "run_capped.sh"
LIMITS = CONFIG / "gismo_limits.sh"
BUILD = SKILLS / "build-target" / "scripts" / "build_target.sh"
EXPECT_RED = SKILLS / "run-tests" / "scripts" / "expect_red.sh"

#: Allocates and touches 200 MiB (bytearray zero-fills), then holds it.
HOG = "python3 -c \"import time; x = bytearray(200 << 20); time.sleep(0.8)\""

MAKEFILE = """\
JOBS := 1 2 3 4 5 6
timed: $(JOBS)
$(JOBS): ; @echo "T $$(date +%s.%N) +"; sleep 0.4; echo "T $$(date +%s.%N) -"
two_hogs: hog_a hog_b
hog_a hog_b: ; @HOG@
too_big: ; @python3 -c "x = bytearray(600 << 20)"
broken: ; @echo "error: no such thing"; false
leaves_process: ; @sleep 3 >/dev/null 2>&1 &
quick: ; @echo built
""".replace("@HOG@", "@" + HOG)


def systemd_ok() -> bool:
    cmd = ["systemd-run", "--user", "--scope", "--quiet", "--collect", "-p", "OOMPolicy=continue", "true"]
    try:
        return subprocess.run(cmd, capture_output=True).returncode == 0
    except FileNotFoundError:
        return False


def make_version() -> tuple:
    out = subprocess.run(["make", "--version"], capture_output=True, text=True).stdout
    m = re.match(r"GNU Make (\d+)\.(\d+)", out)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)


needs_cap = pytest.mark.skipif(not systemd_ok(), reason="no usable systemd user session")
needs_pool = pytest.mark.skipif(make_version() < (4, 4), reason="make has no FIFO jobserver")


@pytest.fixture
def env(tmp_path: Path) -> Iterator[Dict[str, str]]:
    """Environment of a throwaway checkout with a 0.3 GiB cap and a pool of 2."""
    root, build = tmp_path / "root", tmp_path / "root" / "build"
    (root / "src" / "gsCore").mkdir(parents=True)
    build.mkdir()
    (tmp_path / "logs").mkdir()
    (root / "CMakeLists.txt").write_text("")
    (build / "CMakeCache.txt").write_text("")
    (build / "Makefile").write_text(MAKEFILE)
    slice_name = f"gismotest{uuid.uuid4().hex[:12]}.slice"
    e = {k: v for k, v in os.environ.items() if not k.startswith(("GISMO_", "MAKE"))}
    e.update(GISMO_ROOT=str(root), GISMO_BUILD_DIR=str(build), GISMO_SLICE=slice_name,
             GISMO_POOL_DIR=str(tmp_path / "pool"), GISMO_MEMORY_MAX_GIB="0.3", GISMO_POOL_JOBS="2",
             TMPDIR=str(tmp_path / "logs"), XDG_CONFIG_HOME=str(tmp_path / "config"))
    yield e
    for verb in ("stop", "revert"):
        subprocess.run(["systemctl", "--user", verb, slice_name], capture_output=True)


def run(cmd: List[object], env: Dict[str, str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(["bash", *map(str, cmd)], env=env, capture_output=True, text=True,
                          timeout=60, **kw)


def start(cmd: List[object], env: Dict[str, str], **kw) -> subprocess.Popen:
    return subprocess.Popen(["bash", *map(str, cmd)], env=env, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, **kw)


def fake(tmp_path: Path, env: Dict[str, str], name: str, body: str) -> Dict[str, str]:
    """Put an executable ``name`` in front of PATH."""
    d = tmp_path / "fakebin"
    d.mkdir(exist_ok=True)
    (d / name).write_text("#!/usr/bin/env bash\n" + body)
    (d / name).chmod(0o755)
    return {**env, "PATH": f"{d}:{env['PATH']}"}


def peak_jobs(env: Dict[str, str]) -> int:
    """Largest number of ``timed`` recipes running at once, over all build logs."""
    events = []
    for log in Path(env["TMPDIR"]).glob("gismo_build_*.log"):
        events += [ln.split()[1:] for ln in log.read_text().splitlines() if ln.startswith("T ")]
    now = peak = 0
    for _, sign in sorted(events, key=lambda ev: float(ev[0])):
        now += 1 if sign == "+" else -1
        peak = max(peak, now)
    return peak


def last(r: subprocess.CompletedProcess) -> str:
    return r.stdout.splitlines()[-1]


# --- run_capped.sh ---------------------------------------------------------------------

def test_command_is_transparent(env: Dict[str, str], tmp_path: Path) -> None:
    r = run([CAPPED, "bash", "-c", 'pwd; cat; printf "%s|" "$@"; echo err >&2; exit 7', "_", "a b", "$c"],
            env, cwd=tmp_path, input="from stdin\n")
    assert r.returncode == 7
    assert r.stdout == f"{tmp_path}\nfrom stdin\na b|$c|"
    assert "err\n" in r.stderr and "memory kill" not in r.stderr


def test_missing_command_is_127(env: Dict[str, str]) -> None:
    assert run([CAPPED, "/no/such/binary"], env).returncode == 127


@pytest.mark.parametrize("sig", [signal.SIGTERM, signal.SIGINT])
def test_signal_reaches_the_command(env: Dict[str, str], sig: signal.Signals) -> None:
    code = ("import signal, sys, time\n"
            f"signal.signal({int(sig)}, lambda *a: (print('cleaned up', flush=True), sys.exit(5)))\n"
            "print('ready', flush=True)\ntime.sleep(20)")
    p = start([CAPPED, "python3", "-c", code], env)
    assert p.stdout.readline() == "ready\n"
    p.send_signal(sig)
    out, _ = p.communicate(timeout=10)
    assert out == "cleaned up\n" and p.returncode == 5


@needs_cap
def test_cap_holds_for_the_sum(env: Dict[str, str]) -> None:
    alone = run([CAPPED, "bash", "-c", HOG], env)
    assert alone.returncode == 0 and "memory kill" not in alone.stderr
    both = [start([CAPPED, "bash", "-c", HOG], env) for _ in range(2)]
    errs = [p.communicate(timeout=30)[1] for p in both]
    assert any("run_capped: memory kill" in e for e in errs)


@needs_cap
def test_cap_is_not_lowered_under_running_commands(env: Dict[str, str]) -> None:
    show = "cat /sys/fs/cgroup$(dirname $(sed -n 's/^0:://p' /proc/self/cgroup))/memory.max"
    big = start([CAPPED, "bash", "-c", "echo up; sleep 2"], {**env, "GISMO_MEMORY_MAX_GIB": "0.5"})
    assert big.stdout.readline() == "up\n"
    assert int(run([CAPPED, "bash", "-c", show], env).stdout) == 2**29
    assert int(run([CAPPED, "bash", "-c", show], {**env, "GISMO_MEMORY_MAX_GIB": "1"}).stdout) == 2**30
    big.wait()
    time.sleep(0.2)
    lowered = run([CAPPED, "bash", "-c", show], {**env, "GISMO_MEMORY_MAX_GIB": "0.25"})
    assert int(lowered.stdout) == 2**28


def test_runs_uncapped_without_systemd(env: Dict[str, str], tmp_path: Path) -> None:
    e = fake(tmp_path, env, "systemd-run", "exit 1\n")
    r = run([CAPPED, "bash", "-c", "echo hi; exit 3"], e)
    assert (r.returncode, r.stdout) == (3, "hi\n")
    assert "running without a memory cap" in r.stderr
    b = run([BUILD, "quick"], e)
    assert b.returncode == 0 and last(b) == "STATUS: OK" and "without a memory cap" in b.stdout


# --- build_target.sh: memory -------------------------------------------------------------

@needs_cap
def test_kill_is_retried_serially(env: Dict[str, str]) -> None:
    """Two 200 MiB jobs do not fit under 0.3 GiB together, but do one after the other."""
    r = run([BUILD, "two_hogs"], env)
    assert r.returncode == 0 and last(r) == "STATUS: OK", r.stdout + r.stderr
    assert r.stdout.count("retrying once") == 1


@needs_cap
def test_second_kill_fails_with_a_hint(env: Dict[str, str]) -> None:
    r = run([BUILD, "too_big"], env)
    assert r.returncode == 2 and last(r) == "STATUS: FAIL"
    assert r.stdout.count("retrying once") == 1
    assert "not a code error" in r.stderr
    assert len(list(Path(env["TMPDIR"]).glob("gismo_build_*.log"))) == 2


def test_code_error_is_not_retried(env: Dict[str, str]) -> None:
    r = run([BUILD, "broken"], env)
    assert r.returncode == 2 and last(r) == "STATUS: FAIL"
    assert "retrying" not in r.stdout and "not a code error" not in r.stderr


# --- build_target.sh: job pool -------------------------------------------------------------

@needs_pool
def test_lone_build_uses_the_whole_pool(env: Dict[str, str]) -> None:
    assert run([BUILD, "timed"], env).returncode == 0
    assert peak_jobs(env) == 3


@needs_pool
def test_two_builds_share_the_pool(env: Dict[str, str]) -> None:
    builds = [start([BUILD, "timed"], env) for _ in range(2)]
    for p in builds:
        p.communicate(timeout=30)
        assert p.returncode == 0
    assert 3 <= peak_jobs(env) <= 4


@needs_pool
def test_pool_recovers_from_a_killed_build(env: Dict[str, str], tmp_path: Path) -> None:
    logs = tmp_path / "killed"
    logs.mkdir()
    p = start([BUILD, "timed"], {**env, "TMPDIR": str(logs)}, start_new_session=True)
    time.sleep(0.6)
    os.killpg(p.pid, signal.SIGKILL)
    p.communicate()
    time.sleep(0.5)
    assert run([BUILD, "timed"], env).returncode == 0
    assert peak_jobs(env) == 3


@needs_pool
def test_leftover_process_does_not_hold_the_pool(env: Dict[str, str]) -> None:
    assert run([BUILD, "leaves_process"], env).returncode == 0
    free = subprocess.run(["flock", "-xn", str(Path(env["GISMO_POOL_DIR"]) / "users.lock"), "true"])
    assert free.returncode == 0


def test_one_job_means_serial(env: Dict[str, str]) -> None:
    assert run([BUILD, "timed", "1"], env).returncode == 0
    assert peak_jobs(env) == 1


def test_old_make_falls_back_to_the_job_cap(env: Dict[str, str], tmp_path: Path) -> None:
    real = subprocess.run(["bash", "-c", "command -v make"], capture_output=True, text=True).stdout.strip()
    e = fake(tmp_path, env, "make",
             f'[ "$1" = --version ] && {{ echo "GNU Make 4.3"; exit 0; }}\nexec {real} "$@"\n')
    r = run([BUILD, "timed", "2"], {**e, "GISMO_JOBS": "2"})
    assert r.returncode == 0 and last(r) == "STATUS: OK" and "-j2" in r.stdout
    assert peak_jobs(env) == 2


# --- expect_red.sh ---------------------------------------------------------------------

@needs_cap
def test_memory_kill_is_not_red(env: Dict[str, str], tmp_path: Path) -> None:
    binary = Path(env["GISMO_BUILD_DIR"]) / "bin" / "unittests"
    binary.parent.mkdir()
    binary.write_text('#!/usr/bin/env bash\n[ "$1" = red ] && exit 1\n'
                      'exec python3 -c "x = bytearray(600 << 20)"\n')
    binary.chmod(0o755)
    source = tmp_path / "a_test.cpp"
    source.write_text("")
    r = run([EXPECT_RED, "big", "--", source], env)
    assert r.returncode == 1 and "NOT RED: big (killed for memory)" in r.stdout
    assert last(run([EXPECT_RED, "red", "--", source], env)) == "STATUS: OK"


# --- gismo_limits.sh ---------------------------------------------------------------------

def test_limits_resolution(env: Dict[str, str]) -> None:
    def shown(e: Dict[str, str]) -> List[str]:
        r = run([LIMITS], e)
        assert last(r) == "STATUS: OK"
        return [ln.split("=")[1] for ln in r.stdout.splitlines()[:2]]

    clean = {k: v for k, v in env.items() if k not in ("GISMO_MEMORY_MAX_GIB", "GISMO_POOL_JOBS")}
    default = shown(clean)
    assert float(default[0]) >= 2 and int(default[1]) >= 1
    assert run([LIMITS, "set", "5", "3"], clean).returncode == 0
    assert shown(clean) == ["5", "3"]
    assert shown({**clean, "GISMO_MEMORY_MAX_GIB": "7.5"}) == ["7.5", "3"]
    assert shown({**clean, "GISMO_MEMORY_MAX_GIB": "lots", "GISMO_POOL_JOBS": "0"}) == ["5", "3"]
    for bad in (["set"], ["set", "0"], ["set", "5", "x"], ["show"]):
        assert run([LIMITS, *bad], clean).returncode == 2
    assert shown(clean) == ["5", "3"]
