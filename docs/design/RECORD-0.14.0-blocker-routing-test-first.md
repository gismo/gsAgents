# Design record: blockers that reach the owner, test-first bug fixes, `expect_red.sh` (0.14.0)

**Date:** 2026-12-02 · **Branch:** `release-0.14.0` (developed as 0.11.0 on `release-0.11.0`,
renumbered on 2026-12-22 because 0.12.0 and 0.13.0 go first)
**Status:** implemented as text and one script; the decisions below were settled with the
maintainer. Whether agents now behave differently is not yet shown (section 6).

This record states why 0.14.0 changes how a blocked task is routed and how a bug fix is
ordered, and what it changes in the existing texts. The agent and skill files describe the
behaviour; this file is where the history lives.

---

## 1. Evidence

Two behaviours were to be stopped.

1. **Working around a defect outside the task.** While implementing A, an agent finds a defect
   or design flaw B in code it was not asked to touch, reports it, and keeps A working around B
   (an extra parameter, a branch, a test pinning B's behaviour). Wanted: A stops, B reaches the
   owner, the owner decides.
2. **Tests fitted to the code.** A test that fails against the implementation gets its expected
   value, tolerance or assertion changed until it passes.

Neither was a rule being ignored; both were what the earlier text asked for.

- The stop rule fired only "if the spec turns out to be impossible or wrong". A defect that can
  be worked around makes the spec neither. The implementer stopped only when it could not go on
  without input, and was invited to report any deviation from the spec with its reason.
- A blocked task did not reach the owner. On `CYCLE: BLOCKED` the orchestrator repaired the task
  file itself and re-dispatched, and surfaced a problem only if the plan had to change direction.
  `Files` and acceptance criteria are corrected in place, so an accommodation could enter the
  spec without a trace and then pass review as conformant.
- Nothing said what a test-writer does when a new test fails against the implementation. The
  nearest rule sent it the wrong way: a verification that runs and fails is a defect in the
  artifact, reported `RESULT: DONE` and routed to a repair round. The artifact of a test task is
  the test, so the repair went to the test.
- The test-writer was told to `git stash` the fix to see a regression test fail, while the
  standing rules forbid `stash`.

Measured on 132 past run directories, as lower bounds from a keyword filter over reports and
reviews (a passage the filter did not match is not counted):

- 35 report passages name a defect outside the task: 15 worked around it, 20 only reported it,
  none stopped. Nine of the 15 mention a test added or changed for the workaround.
- 73 reports were `BLOCKED` at some point and 53 of those later ended `DONE`; the traces do not
  record whether the owner was asked.
- The most frequent test defect in per-task review is the falsification record itself (22
  required fixes), ahead of all substantive test defects together (12). Eight tests that cannot
  fail or assert the code's own output reached `/gismo:review`.
- Tests changed to fit the code were seen twice. That mechanism leaves no trace when it happens
  before the report is written, so Change 3 rests on the reading of the text, not on a count.

## 2. The changes as they landed

**Change 1: a defect outside the task is a blocker that reaches the owner.**

- The stop rule now also covers meeting the spec only by accommodating a defect in code outside
  the task's `## Files`; an accommodation (a parameter, overload, branch or test whose purpose is
  to work despite that defect) is the blocker, not a deviation to report afterwards. The same
  sentence is in the implementer, example-writer and test-writer.
- A blocked report carries a `## Blocker` section: `Kind: spec | prerequisite | verification`,
  `Where`, `Reproducer`, `Needed`, `Accommodation not made`, `Files changed so far`. The
  completion line stays `RESULT: BLOCKED`, so no string an agent or `harvest.py` matches changes.
  A `prerequisite` blocker without `Where` and `Reproducer` is a `spec` blocker. Partial work
  stays in the tree untouched: what happens to it is part of the owner's decision.
- The task-lead's `CYCLE: BLOCKED` return carries `Blocker kind: <kind>` and the section verbatim.
- The orchestrator handles `spec` and `verification` as before. For `prerequisite` it edits no
  task file, re-dispatches nothing, dispatches nothing that depends on the task, and puts three
  courses to the owner: fix the defect first, accept the accommodation as tracked debt (written
  into `Files` and the criteria), or descope. The choice is a dated `Update` paragraph in
  `plan.md` and the task file. Quick mode refers to the same handling.
- A correction to `Files` or the criteria made after a block is still made in place and is also
  recorded as a dated `Update` naming the blocker it answers.
- The reviewer's scope check judges the surface: a public signature, overload or `TEST` the spec
  does not name is a finding whatever reason the report gives, and one that exists to accommodate
  an outside defect is a `FAIL`. The advisor answers a defect outside the task with
  `ADVICE: BLOCKED`.

**Change 2: bug fixes test-first, in two tasks.** A bug fix whose regression test compiles
against the unfixed code is a red test task (`gismo:test-writer`) followed by a fix task
(`gismo:implementer`) that depends on it; the fix task lists the source files only and names the
test file under `Context` as read-only. A fix that changes an interface keeps the order
implement, then test, and the plan says so. In quick mode the pair is dispatched one after the
other. The red task verifies with `expect_red.sh <TestName>... -- <test file>...` through
`run_logged.sh`; the fix task's test command prints the same checksum and runs the suite. A test
that looks wrong to the fix author is `RESULT: BLOCKED` with `Kind: spec`, sent back to the test
task, and the red run is repeated. The reviewer checks that the red log ends `STATUS: OK` and names
the test, that the green log shows it passing, that the checksum lines are identical, that a test
red by a signal is read once more, and where the red task's expected value comes from. The
`git stash` method is gone from the test-writer.

**Change 3: a failing test with an independent oracle is a finding against the code.** A new test
whose oracle is independent of the code (an analytic value, a manufactured solution, a
convergence order) and which fails against the implementation is not repaired: the oracle is
checked once and the task ends `RESULT: BLOCKED` with `Kind: prerequisite`, the failing log as the
reproducer. The rule that a failing verification is a defect in the artifact carries the exception.
When the failing test belongs to a task of the same run and the defective file was changed by an
earlier task of that run, the orchestrator reopens that earlier task once, with the failing log as
the required fix, re-runs the test task's verification, and tells the owner in one line without
waiting. A second failure of the same test, and a defect in code the run did not change, go to
the owner.

**`expect_red.sh`** (`skills/run-tests/scripts/`, test in `test_expect_red.sh`). It prints the
`md5sum` of the test files, runs `run_unittests.sh --no-build <TestName>` once per name, prints
`RED: <TestName> (exit N)` or `(signal N)`, or `NOT RED: <TestName> (<reason>)` (setup error, no
matching test, could not execute for exit 126 or 127, passed), and ends `STATUS: OK` only if
every named test is red. An empty name is a usage error. Its test uses a stub binary that exits 0,
1, 2, 126, 127 or 139 or prints the no-match string.

## 3. Decisions

- **D1. Two tasks for a bug fix** (maintainer, 2026-12-02): a red test task by the test-writer,
  then a fix task by the implementer. More robust than one task because the fix author cannot
  shape the test.
- **D2. A failing test against code from the same run** (maintainer, 2026-12-02): the orchestrator
  reopens the earlier task once and gives the owner a notice when it does.
- **D3. Release** (maintainer, 2026-12-02): its own version, through a pull request.
- **D4. How a task may end red** (maintainer, 2026-12-02): an exit-status gate, so the expected
  failure is a success of the verification command and every existing `STATUS: OK` check keeps
  working. Rejected: a script that parses failure lines to accept assertion failures only (it
  cannot be specified from this repository and would reject tests that are red by a crash or a
  throw), and a text-only `Expect: red` marker (an exception in about ten rules, and no check of
  the red log before the fix task).
- **D5. A crash counts as red** (maintainer, 2026-12-02), marked as a signal in the log so the
  reviewer reads it.
- **D6. The red test task is reviewed at `Review: full`** (maintainer, 2026-12-02, after the
  independent review). Under `light` the question "where does the expected value come from" was
  asked only in the end-of-run batch, after the fix had been built on the test. Cost: one
  per-task review per bug fix.
- **D7. A blocked report that names no kind** (maintainer, 2026-12-02) is sent back to its agent
  once for the `## Blocker` section; if it still has none it is returned as
  `Blocker kind: missing` and goes to the user.

**Exit-status finding.** The plan assumed the `unittests` binary might exit 1 on any failure. It
exits with its number of failed checks, while `run_unittests.sh` reserves 2 for a setup error, so
two failed checks and a setup error look alike by status alone. The script therefore tells them
apart by the line `run_unittests: finished in`, printed only after the binary ran. The rule that
follows is two fixed strings and the exit status: `run_unittests: finished in` (the binary ran)
and `Did not find any matching test` (no test matched), nothing else read.

## 4. How it was checked

- `skills/run-tests/scripts/test_expect_red.sh`: 29 checks against the real `run_unittests.sh`
  and a stub binary, including a missing binary, a setup error, an unmatched name, a passing test,
  a crash, a binary that exits 126 or 127, an empty name, two failing tests, and a passing test
  followed by a red one.
- The `RESULT:`, `CYCLE:` and `VERDICT:` strings are unchanged where an agent or script matches
  them, and `skills/implement/STANDING_RULES.md` and `skills/diagnose/` are untouched.
- The existing script tests and the inline check of `validate-plugin.yml` were re-run on the
  branch; the results are in the task report for this change.

## 5. Limits

- The red run proves the test fails on the unfixed code, not that its expected value is right. A
  test that is red for the wrong reason passes the gate. The backstop is the fix task: a correct
  fix cannot turn such a test green, so it ends `BLOCKED` with `Kind: spec`, one wasted cycle later.
- An expected value pasted from the fixed code is not possible in the red task, which runs before
  the fix exists. It is possible when the test is sent back after a `Kind: spec` block; only the
  reviewer's reading catches that.
- The checksum sits in the same log as the test result, but the test binary was built before the
  command ran. An agent that edits the test, rebuilds and restores the file could defeat it; that
  takes intent, not drift.
- Whether an addition exists to accommodate an outside defect is a judgement. The part of the
  scope check that needs none is the first sentence: a signature or `TEST` the spec does not name.
- An agent that never mentions B is not caught by the stop rule. It is caught, if at all, by the
  reviewer's scope check.
- Exit statuses: the binary exits with its number of failed checks, so a test with 129 or more
  failed checks is labelled as a signal (still red), one with exactly 256 wraps to status 0 and
  reads as passed, and one with exactly 126 or 127 reads as not executable.
- `expect_red.sh` and its test are invoked with `bash`, like `run_unittests.sh`.
- No test run on a real G+Smo `unittests` binary: the script test uses a stub, and the exit-status
  finding comes from reading the binary's behaviour, not from a recorded run of this plugin.

## 6. Postponed

Decided after the pilots and the control run:

- **Pilot 1:** the next bug fix run through `/gismo:implement`; its report must cite a red and a
  green log with equal checksums.
- **Pilot 2:** the next task that meets an outside defect; its report must end `RESULT: BLOCKED`
  with `Kind: prerequisite`, and the owner must have been asked.
- **Control run:** `/gismo:diagnose` again after about twenty further runs, compared with the
  counts in section 1.

Postponed until then: a checksum-pinned `tests.tsv` as a test budget, stubs and a red test task
ahead of the implementation for new features, a session profile for the orchestrator, splitting
`agents/task-reviewer.md`, renaming `/gismo:diagnose`, and restructuring the README around tasks.
