[![Validate plugin](https://github.com/gismo/gsAgents/actions/workflows/validate-plugin.yml/badge.svg)](https://github.com/gismo/gsAgents/actions/workflows/validate-plugin.yml)

# gsAgents — G+Smo developer agent plugin

A Claude Code plugin providing a cost-tiered, closed-loop agent framework for
developing the [G+Smo](https://github.com/gismo/gismo) isogeometric analysis
library: specialist agents for implementation, testing, examples, docs and
review, plus guarded build / test / syntax-check skills.

Build safety is built in: every compilation goes through a guarded wrapper that
refuses bare `make` (which would build all ~61 examples), and all builds and runs of all
sessions share one job pool and one memory cap (see *Machine-wide limits*).

## What's in the plugin

**Agents** (dispatched via the Agent tool as `gismo:<name>`):

| Agent | Tier | Role |
|---|---|---|
| `gismo:implementer` | sonnet | Library code in `src/`, `optional/*/src` |
| `gismo:test-writer` | sonnet | UnitTest++ suites |
| `gismo:example-writer` | sonnet | Runnable drivers in `examples/` |
| `gismo:task-reviewer` | opus | Adversarial per-task gate: PASS / PASS (fix-ups) / FAIL (attacks the change; no routine test re-runs); also the reviewer and debate panelist behind `/gismo:review` and `/gismo:design` |
| `gismo:task-lead` | sonnet | Per-task loop-driver: implement → lint gate → review → repair cycles |
| `gismo:spec-writer` | opus | Expands one decomposition line into a grounded task spec |
| `gismo:doc-writer` | sonnet | Doxygen / tutorials / README |
| `gismo:style-checker` | sonnet | Checks a diff against the written conventions (naming, file structure, idioms, doxygen, example/test consistency) for `/gismo:review`; names mode checks a design's or plan's new names for `/gismo:design` and `/gismo:plan` |
| `gismo:builder` | sonnet | Guarded `make` wrapper |
| `gismo:unittest-runner` | sonnet | Build + run + analyse tests |
| `gismo:debugger` | sonnet | GDB / Valgrind |
| `gismo:indexer` | sonnet | Codebase exploration (reads generated maps) |
| `gismo:scout` | haiku | One-shot factual lookups (`file:line`, signatures) |
| `gismo:advisor` | opus | Mid-task consultant for the sonnet implementers |
| `gismo:orchestrator` | your session's model | Main-session profile, started with `claude --agent`; never a subagent (see below) |

The per-task closed loop runs as **nested subagents** (requires Claude Code
>= 2.1.172): `/gismo:implement` dispatches one `gismo:task-lead` per task,
which spawns the task's implementer and then `gismo:task-reviewer`, re-dispatching
the implementer with the review file on `VERDICT: FAIL` — up to 2 repair rounds —
before returning a single `CYCLE: PASS / PASS (fix-ups applied) / PASS (review deferred) / FAIL / FAIL (evidence) / BLOCKED` verdict. A review whose only
blocking findings are textual (a report claim the diff does not support, a stale
comment) returns the third verdict, `VERDICT: PASS (fix-ups)`: the correction is
applied once, with no second review and no repair round, because a wrong sentence
over correct code should not cost what a wrong tolerance costs. The round-by-round
reports and reviews stay out of the main session's context; the files under
`.claude/plans/<slug>/tasks/` remain the audit trail.

### Starting a session as the orchestrator

```bash
cd /path/to/gismo
claude --agent gismo:orchestrator --name <slug>
claude --agent gismo:orchestrator --name <slug> "/gismo:implement <slug>"   # with a first prompt
```

The whole session then runs as `gismo:orchestrator`: it routes each request to the
matching `/gismo:*` skill, dispatches the agents above and leaves source files to them.
Without the profile a session takes that role only once a skill such as
`/gismo:implement` is invoked, and holds it only as long as the skill's text survives
in the context; the profile puts it in the system prompt.

- To make it the default in one worktree, set `"agent": "gismo:orchestrator"` in that
  worktree's `.claude/settings.json`. `--agent` on the command line overrides it.
- The profile replaces Claude Code's default system prompt. `CLAUDE.md` still loads.
- It can dispatch only this plugin's agents, and has only the tools its `tools:` line
  names, so no MCP tools. Use a normal session for other work, `/gismo:diagnose`
  included.
- Not editing source is an instruction, not a permission: the session holds `Write` and
  `Edit` for the plan files.

### Blocked tasks and bug fixes

An agent that cannot finish its task ends the report `RESULT: BLOCKED` with a
`## Blocker` section whose `Kind:` is one of three: `spec` (the spec is impossible,
wrong or undecided), `prerequisite` (a defect in code outside the task's `## Files`)
or `verification` (the verification cannot run). Meeting a spec only by adding a
parameter, overload, branch or test that works around such a defect is not a
deviation to report afterwards: it is the blocker. The orchestrator repairs a `spec` or
`verification` blocker itself, except that a fix task blocked on its test goes back to
the test task. A `prerequisite` blocker is not repaired and the task is
not re-dispatched: it goes to you with three courses, **fix the defect first**,
**accept the accommodation** as tracked debt written into the task's `Files` and
criteria, or **descope** the task. The one exception is a test task whose
independent-oracle test fails against code an earlier task of the same run changed:
that earlier task is reopened once, with a one-line notice to you.

A bug fix runs as two tasks: a red test task (`gismo:test-writer`) and a fix task
(`gismo:implementer`) that depends on it. The red task's verification is
`expect_red.sh`, which ends `STATUS: OK` only when every named test fails on the
unfixed code, so the expected failure passes the evidence check. The red task is
reviewed at `Review: full`, before the fix is built on it. The fix task may not
edit the test, and its green log repeats the test file's checksum from the red log. A
fix that changes an interface, so that the test cannot compile before it, keeps the
order implement then test.

### Machine-wide limits

A `-j` per build does not bound what several sessions use together. Everything the plugin's
scripts compile or run therefore shares two limits:

- **One memory cap.** Commands run in the systemd user slice `gismo-build.slice` (no root
  needed). Past the cap the kernel ends a compiler or test in that slice, not a Claude
  session. `build_target.sh` retries such a build once with one job; a kill is always reported
  as `run_capped: memory kill`, so that no agent takes it for a code error.
- **One job pool.** All builds draw from one GNU make jobserver. A build that finds no free
  slot continues with one job, so builds slow down and never queue.

The defaults are a third of RAM and one job per 1.25 GiB of that; `/gismo:dev-config` changes
them. To put your own command under the cap:

```bash
bash <plugin>/skills/dev-config/scripts/run_capped.sh <command>
```

`make` in your own terminal is not covered. Without a systemd user session commands run
uncapped after a notice, and with GNU make older than 4.4 the per-build `-j` cap applies.
`systemctl --user status gismo-build.slice` shows what runs in it and its memory use.

### Two gears: quick and standard

A one-line request should not pay for a twelve-task orchestration. `/gismo:plan`
triages every request against a checkable rubric — at most 2 tasks, no new public API,
no numerical algorithm change, nothing later builds on it, ≲ 5 files — and records the
verdict as a `Mode:` line in `plan.md` (`--quick` / `--full` overrides it).

- **quick** — the orchestrator writes the task file itself when the plan is already
  grounded, dispatches the implementer directly, runs one `gismo:task-reviewer` and at
  most one repair round. No spec-writer wave, no task-lead, no `summary.md`;
  `light`/`none` tasks still get the one-reviewer batch review at final
  verification.
- **standard** — the full machinery below.

`Review: full|measurement|light|none` still scales the *review* within a run; `Mode:` scales the
*machinery around it*. They are independent dials.

### Grounding once instead of N times

In standard mode the spec-writers run concurrently, and left to themselves they
re-scout the same facts — the class everyone extends, the pattern everyone imitates.
So the orchestrator runs a **grounding pre-pass**: one batch of haiku scouts for the
facts more than one task needs, written to `.claude/plans/<slug>/context.md` with
`file:line` citations. Spec-writers read the ledger, scout only what is specific to
their own task, and return `New facts:` in their report. They are dispatched in **waves
of ~4**; between waves the orchestrator — the ledger's single writer, so no append race —
folds the new facts in, and the next wave starts warmer.

### Evidence by reference, standing rules, append-only plans

A report that retypes command output can carry a number that is plausible and
wrong, so every command whose output a report quotes runs through
`/gismo:evidence-log` (`run_logged.sh`): it keeps a verbatim, numbered log under
`.claude/plans/<slug>/tasks/logs/` (command, UTC start and end, interleaved
stdout and stderr, exit code, and a final `STATUS:` line) and prints the log's path, line count and md5. A
report cites `logs/NNN-<slug>.log:L1-L2 (md5 <hash>)` and fences are copies of
those lines, nothing retyped; the reviewer diffs each fence against its log. A
check that failed to start is logged too but is not evidence.

Facts that hold for the whole plan live once, in `.claude/plans/<slug>/rules.md`:
**standing rules**, each factual sentence paired with the command that verifies
it. A task spec never copies them; it names `rules.md` and the md5 the
spec-writer verified it at, and its `## Standing rules check` cites the logged
run that confirmed each rule the task relies on. (These are unrelated to the
*Session rules* section at the top of `/gismo:plan` and `/gismo:implement`, which
govern how the orchestrator behaves in that session, not what is true of the
code.) `plan.md`, `rules.md` and specs are **append-only for premises and
status**: a correction is a dated `Update YYYY-MM-DD (reason): …` paragraph under
the original, so what was believed, and when it stopped being believed, survives;
instruction lines (`Review:`, `Files`, acceptance criteria) are still corrected
in place. The reviewer appends a `## Round N` section per repair round rather
than overwriting, and `dispatches.log` records every implementer pass (`impl`,
`repair`, `fixup`, `lint`, `evidence`), every review and every review verdict with a UTC
timestamp; spec-writers, scouts and advisor consults are not logged.

### Adjacent sessions and native task tracking

Before dispatching anything, `/gismo:implement` calls `ListAgents` (Claude Code
>= 2.1.224) to see whether another local session is working in the same
worktree or on the same plan, and asks how the two relate. A session is matched
by working directory or by name, so name sessions after the plan:
`claude --name <slug>` (or `/rename <slug>`).

The run's progress is also mirrored into Claude Code's native task list, one task
per task file (subject = the file's basename, dependencies from the
decomposition), with `completed` meaning *reviewed*: the implementer marks its
task `in_progress` and the orchestrator marks it `completed` when the cycle
passes. A task whose review was deferred (`Review: light`/`none`) stays
`in_progress` until the end-of-run batch review passes it. This is optional and never load-bearing — the task files remain the
record. The Task tools are off by default on current models; to enable them add
to `~/.claude/settings.json` (a plugin cannot set it, and it takes effect in new
sessions only, since subagents get the tools only if it was set at session start):

```json
{ "env": { "CLAUDE_CODE_ENABLE_TODO_TOOLS": "1" } }
```

Without it the framework says so once and runs with the task files alone. For
multi-session work on one plan, `CLAUDE_CODE_TASK_LIST_ID=<slug>` stores the
list in `~/.claude/tasks/<slug>/`, and every session started with the same ID
shares it.

### Comments that survive the commit

Agents narrate their diffs in comments: "removed the old loop because…", "added for
task 3". That is useful scaffolding while implementing and noise once it lands. The
framework handles it twice over. **Prevention**: the implementer protocol puts change
reasoning in `NN-report.md`, where it already belongs, and the reviewer flags
scaffolding left in the source, and every implementer runs `review_lint.sh` on its
files before building, so the mechanical forms (`CM-NARR`, `CM-LINEREF`, `CM-DEAD`,
`CM-EMPH`) are caught for free. **Safety net**: `/gismo:tidy` runs over the run's diff
before the final conformance check (or standalone on any dirty tree), stripping diff
narration while keeping doxygen, theory links, complexity notes and real TODOs.

### Conventions, the lint gate, and `/gismo:review`

What G+Smo code looks like is written once, in `skills/review/CONVENTIONS.md`: every
rule has an ID (`WS-TRAIL`, `CM-NARR`, `ID-INTLOOP`, `EX-PLOT`, `UT-NDEBUG`, ...), a
severity and a checker. The writers (implementer, example-writer, test-writer,
doc-writer) follow it; the reviewers check against it; a rule that is not written there
is not a finding. Only lines a change added or modified are ever reported.
Names are checked earlier as well: `/gismo:design` and `/gismo:plan` dispatch the style
checker in names mode over the names they introduce, since implementers copy a plan's
names verbatim and a rename after review has to follow every caller.
The rules that hold in every `/gismo:implement` run (no shell file duplication, no git
writes, builds only through the scripts, a denied command is reported and not replaced,
assertions read from `GISMO_NDEBUG`) are in `skills/implement/STANDING_RULES.md`, so a
plan's `rules.md` carries only facts about that plan.

**The lint gate.** `review_lint.sh` decides every rule a script can decide, with no model
involved. It runs three times in a task: the implementer runs it before building, the
task-lead runs it before the first reviewer dispatch and bounces the task back once
if it finds anything (a *lint pass*, which does not cost a repair round), and the reviewer
receives whatever is left. Text-only defects were the main driver of repair rounds, and a
script finds them in seconds.

**`/gismo:review <level> [<base-ref> | pr <N> | <path>...]`** reviews a change and writes one
ranked report. The review itself never edits source (its one touch on the tree is the
ultra-level mutation proof, run only after you confirm, which restores every file
byte-for-byte). Every finding carries a rule ID where one applies, an evidence label —
`MEASURED` (a command ran), `REASONED` (derived from reading) or `UNVERIFIED` — and an
action class (`mechanical`, `local`, `confirm`, `decision` or `info`) that says how it can
be dealt with.
Everything a run produces sits in one dated directory, so a change can be reviewed again
after it is fixed without overwriting the first run:

```
.claude/plans/<slug>/review/<YYYYMMDD-HHMM>/
  review.md        the report
  decisions.md     your answers from the resolve step, which also writes fix-plan.md,
                   handover-R<n>-*.md and comment-R<n>.md
  input/           scope.tsv  lines.tsv  lint.tsv  syntax.txt  diff.md5  args
                   budget.tsv (budget check)  intrusion.tsv (design audit)
  findings/        one file per reviewer (style.md, correctness.md, ...)
  debate/          topics.md and one file per position
  logs/            verbatim output of every command a finding quotes
```

The level sets what runs and what it costs:

| Level | What runs | Models | Cost |
|---|---|---|---|
| `light` | `review_lint.sh`, syntax-check, `gismo:style-checker`; no build | sonnet only | Cheap: seconds of scripts plus one sonnet pass |
| `medium` | light + one correctness review of the diff; no build | + one opus | One opus pass over the diff |
| `large` | medium + numerics/performance review, tests/docs review, design audit (the reach outside the feature's own directory is measured, and reviewed when there is any), build of the affected targets, filtered unit tests, changed examples run with their defaults; debate panel with `--debate` | + two opus, two sonnet (builder, test runner); two or three more opus with `--debate`; one more opus when the change reaches outside its directory | Several opus passes plus build and test time |
| `ultra` | large + the full unit-test suite, valgrind via `gismo:debugger` on changed examples, `gismo:indexer` for callers outside the diff, an opus refutation pass over every finding, the debate panel on contested findings, and mutation proof of the new tests after you confirm | + two to eight opus, scaling with the number of findings, and two sonnet | The most expensive: use it before a merge, not on every commit |

`--build` at light or medium adds the build, the filtered tests and the example runs, and
no extra reviewer; `--no-build` at large or ultra drops every step that needs a binary (a
no-build run reports whatever it would have executed as `REASONED`, and says so under
*Not checked*). A review that runs
no correctness agent lists that under *Not checked* rather than implying a clean bill.
Findings from past reviews feed `/gismo:diagnose`, which ranks recurring rule IDs so a
rule that keeps being broken gets reworded.

**Designing before planning: `/gismo:design <feature>`.** A generated feature tends to reach
further into the core library than it needs to: each step is reasonable where it is taken,
and after a few iterations core classes and their API have changed. The design skill makes
that reach a choice. It maps which core classes the feature must touch (`gismo:indexer`,
`gismo:scout`), proposes two or three interfaces along a ladder — module only, an extension
point core already has, one small general new extension point, modifying core classes —
counts what each would change (core files, public signatures, new virtuals and the classes
that inherit them, callers, includes, instantiation files, Python bindings, behaviour that
changes for existing code), and asks you to choose. A debate panel is offered, never run
unasked, when the recommended interface adds to or modifies core or you cannot decide: two
opus positions, one round, with a third position only for an interface on a hot path. The result is two files in `.claude/plans/<slug>/`:
`design.md`, with the chosen interface as declarations, and `budget.tsv`:

```
home    optional/gsKLShell/                 the feature lives here
base    .                     stable
base    optional/gsKLShell    main
allow   src/gsCore/gsFunctionSet.h          one new virtual with a default body
```

The budget is the ceiling for the feature across every plan made for it; a plan's file
inventory is what one run touches and must fit inside it. `intrusion.sh check` compares the
whole change with the budget (rule `DS-BUDGET`) at four points: `/gismo:plan` checks its
inventory before anything is built, `/gismo:implement` checks after every task cycle and at
the end of the run and stops to ask you on a violation, and `/gismo:review` at every level
reports one as a major finding that always comes to you. From `large` up the review also
runs a design audit, with or without a budget: it measures what the change touches outside
the feature's directory and, when that is more than new examples, tests and docs, has one
more opus reviewer place each file (rule `DS-REACH`). Work on the core library itself has
no such directory and is not audited. Only you widen a budget; no agent adds an `allow`
row. `/gismo:design audit [<base-ref>]` does the reverse for a branch that already exists:
it measures the real diff outside the feature's directory and proposes, file by file,
whether to move the change into the module, use an existing extension point, generalise it,
keep it or revert it.

**Proposing the change: `/gismo:pr [<base-ref>]`.** The last step writes the pull-request
description from what the earlier steps left on disk, one file per repository, since an
optional module is its own repository and needs its own pull request. It follows G+Smo's
template (`NEW:`, `IMPROVED:`, `FIXED:`, `API:` lines and the doxygen and tests checklist),
always carries a section on API and semantic changes (which says "None" and how that is
known when there are none), reports the reach into core against the budget, and cites the
review: its level, what it found, what was fixed or accepted, and what it did not check.
It warns you first when no review was run, when a blocker or major is still open, or when
the review predates the latest commits, and the description then says the same. A note
states which parts were AI-generated and what a person reviewed; the skill asks you for
that and never writes it on your behalf. It never commits. Pushing the branch and opening
the pull request are separate steps that each need an explicit yes, and the pull request
is opened as a draft unless you say otherwise.

**Processing a report: `/gismo:review resolve [<review-dir>]`.** A report mixes trivia with
real decisions, so each finding is triaged when the report is written. `mechanical` findings
were decided by a script and change no executable token (whitespace, doxygen tag form, a
narration comment). `local` findings are measured defects with one evident remedy inside
the change (a missing doxygen block, `int` for an index, an uncommented test). `confirm`
findings are reasoned rather than measured but have one evident remedy inside the change (a
doxygen sentence that omits a new precondition). Everything else that asks for a change —
anything unverified, any debate topic, anything touching a public interface or admitting
more than one fix — is a `decision`. A note that asks for nothing is `info`. The resolve
step works from the report file, right after the review or in a later session: it names the
`info` findings, shows the `confirm` findings as one list and asks once, then asks you the
decisions, a few at a time and in plain words. You answer `fix`, `accept`, `defer` or
`elsewhere` (recorded in `decisions.md`); `elsewhere` is for a finding that is real but
belongs in another branch or with the maintainers, and produces a handover file or the
text of a comment for you to post. It then turns the `local` findings, the confirmed ones
and your `fix` answers into a plan for `/gismo:implement`, applies the mechanical batch
through `gismo:doc-writer`, and finally re-runs the lint. Each of those
steps waits for your yes, and the reviewers never fix their own findings.

**Commented examples and tests.** Examples and unit tests are reviewed by reading, so the
rulebook holds them to a higher commenting standard than library code (`EX-COMMENT`,
`UT-COMMENT`): each `TEST` states the property it verifies and where its expected values
come from, each block says what it sets up, does or checks, and each tolerance states its
origin. The writers are told so, `gismo:style-checker` checks that the comments are there
and say something, `gismo:task-reviewer` checks that what they claim is true, and
`/gismo:tidy` keeps them.

**One-off tree cleanup.** The existing tree predates the whitespace and doxygen-tag
rules, and the review never reports old lines. `/gismo:review cleanup whitespace` and
`/gismo:review cleanup doxygen-tags` (backed by `tree_cleanup.sh`) bring it in line in
two mechanical passes: a dry run by default, `--apply` only on a clean working tree, and a
proof afterwards, made by a tokenizer separate from the one that did the rewriting (the
whitespace pass leaves the token stream equal, with every string and character literal
byte for byte the same; the tag pass differs from the old blobs only in a `\` that became
`@` before a doxygen command, outside code and verbatim blocks). It never commits; add each cleanup commit
to `.git-blame-ignore-revs`. A clang-format pass comes later, with a fitted config.

Cost control rests on an asymmetry: **writing is cheap, checking is expensive.**
A well-grounded spec (opus `gismo:spec-writer`) lets the three implementers run
on sonnet, while the adversarial gate that has to catch what they missed stays
on opus (`gismo:task-reviewer`). The loop-driver is sonnet — it dispatches,
reads verdicts and steers a running agent back on course, but implements
nothing itself.

Every working agent may delegate lookups downward instead of reading the library
itself: `gismo:scout` (haiku) answers one settled fact per call with a
`file:line` citation, and `gismo:indexer` (sonnet) handles questions that need
real exploration. Spawn rules: the orchestrator spawns spec-writers and
task-leads; a task-lead spawns its task's agent and the reviewer, and may
message those two — and only those two — while they run; spec-writer,
the implementers, the reviewer, doc-writer and debugger may spawn scout and
indexer; the three implementers may additionally spawn `gismo:advisor` (opus,
capped at 2 per task); scout, indexer, advisor and style-checker spawn nothing.

Each agent also pins an `effort:` tier in its frontmatter, the reasoning-effort
counterpart of `model:`: `high` for `gismo:task-reviewer`; `low` for the
mechanical `gismo:builder`, `gismo:unittest-runner` and `gismo:scout`; `medium`
for every other agent. These follow the starting points in the
[Opus 5.6](https://platform.claude.com/docs/en/models/opus-5-6/migration-guide) and
[Sonnet 5.6](https://platform.claude.com/docs/en/models/sonnet-5-6/migration-guide)
migration guides: `medium` by default, higher only where checking is the job.

The `opus` and `sonnet` aliases resolve to Opus 5.6 and Sonnet 5.6 on Claude Code
>= 2.1.354; an older CLI, a provider or an organization setting can resolve them to
an earlier version.

### Verifying the tiers actually held

The `model:` line in an agent file states an intention, not an outcome: an
explicit `model` argument on the `Agent` call overrides the frontmatter, and a
`subagent_type` that fails to resolve falls back to a generic agent running at
the caller's tier. Neither is visible in the agent definition, so the tiering —
and the cost model that rests on it — has to be checked against the transcripts,
which record the resolved model on every message.

```
/gismo:audit-models                      # or, directly:
scripts/audit-agent-models.py            # every session for this project
scripts/audit-agent-models.py --quiet    # mismatches only; exit 1 if any
```

Transcripts are per-machine, so this audits runs that happened where you run
it — not another machine, and not a cloud session.

Each run is reported as `declared=<tier> ran=<tier>`, and a mismatch names the
cause — whether the dispatching call passed a `model` argument or the harness
resolved something else.

The first case is caught before it costs anything: the plugin ships a
`PreToolUse` hook (`hooks/hooks.json` → `scripts/guard-agent-model.py`) that
denies any `Agent` call passing a `model` that contradicts the target agent's
frontmatter, with a reason the caller sees. It needs no configuration and does
nothing to calls that pass no model, or that target an agent outside this
plugin. The same hook refuses `gismo:orchestrator` as a subagent. The prose rule it enforces is in `TASK_CONTRACT.md`; the hook exists
because that rule has been broken in practice — an orchestrator once appended
"use opus for the implementer and reviewer sub-dispatches" to a task-lead
prompt, silently reverting the sonnet/opus split for a whole run.

The ceremony also scales with risk: each task spec carries a `Review:` level,
fixed by the orchestrator at decomposition time. `full` tasks get the
in-cycle adversarial review. `measurement` tasks — a data file plus an analysis
script — are also reviewed in-cycle, but there is nothing to attack in a CSV, so
the reviewer re-derives the headline numbers and diffs every fence in the report
against its log instead. `light`/`none` tasks defer their review into
ONE end-of-run batch pass (diff-vs-spec read for `light`, evidence sanity
for `none`, plus a cross-task consistency look the per-task reviews can't
give) — so trivial tasks are cheap, nothing ships unreviewed, and a task
that fails its batch review is repaired under the full cycle.

The orchestrator therefore never writes the bulk artifacts: it decomposes the
plan into one compact line per task and dispatches a `gismo:spec-writer` to
ground each one against the real tree (exact paths, signatures, patterns to
imitate). A pointer the plan names but the tree lacks comes back as a
**grounding gap** before any opus agent is dispatched.

### Advice for the sonnet implementers — exactly one advisor

The sonnet tiers assume a good spec. Where the spec runs out, the implementers
get advice rather than guessing — from **one** source, never two. Which one is
**detected, not configured**: `gismo_env.sh` reads `advisorModel` out of the
project and user settings files and surfaces the answer to every agent as
`GISMO_ADVISOR`.

| `GISMO_ADVISOR` | Who advises | Detected when |
|---|---|---|
| `agent` (default) | The `gismo:advisor` subagent, at three trigger points | No `advisorModel` in settings, or `CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1` |
| `native` | Claude Code's own advisor, inherited by every subagent | `advisorModel` is set — including via `/advisor` |

So `/advisor opus` and `/advisor off` take effect on the next agent run with no
config edit. The value is detected rather than set by hand because a hand-set
`agent` while an advisor is in fact configured would advise every implementer
twice — precisely what the switch exists to prevent.
The `advisor` key in `.claude/gismo-dev.local.json` survives for the one
undetectable case, `claude --advisor <model>`, which touches no file; it can
only escalate to `native`, never talk the detector out of one it found.

Worth knowing before you enable it: subagents inherit the advisor and apply the
[pairing check](https://code.claude.com/docs/en/advisor#choose-an-advisor-model)
against their own model, so `advisorModel: opus` attaches an opus advisor to
*every* gismo subagent that accepts one — the haiku scout included. A one-fact
lookup does not need an opus second opinion; if that shows up in your bill,
that is where it comes from.

**`gismo:advisor` (opus) — the shipped fallback.** Three trigger points, capped
at 2 consults per task — the first two fire on need, the third on risk:

| Trigger | When |
|---|---|
| Open decision | About to commit to a numerical or API approach the spec left open — before the code is written |
| Stuck loop | Two failed build/test cycles on the same error, before a third attempt |
| Completion check | Before writing the report — mandatory on `Review: full`, optional on `light`/`none` |

The middle trigger mirrors a heuristic Claude's native advisor uses, and it is
where a cheaper model gains most: told which *layer* the problem is in rather
than handed a third variation of the same fix. The third is risk-scaled for the
same reason `Review:` is — a trivial change should not buy an opus opinion to
bless it. Unlike a reviewer it
is consultative, not binding, and it runs *during* the work so a defect is
fixed before the report rather than bouncing back through a repair round. It
reads the task spec and the working diff itself instead of trusting the
caller's summary, and answers with one of three verdicts:

| Verdict | Meaning |
|---|---|
| `ADVICE: PROCEED` | The call is within the implementer's latitude — recommendation + next step |
| `ADVICE: SPEC DECIDES` | The spec already settles it; the implementer misread it |
| `ADVICE: BLOCKED` | The spec is genuinely defective — report `RESULT: BLOCKED`, orchestrator repairs it |

That third verdict is the point: the advisor never invents a decision the spec
should have made, so consulting it cannot quietly paper over a spec defect.
Verdict lines go into the report, where the reviewer can see what was advised
and whether it was followed.

**Claude Code's native [advisor](https://code.claude.com/docs/en/advisor) — the
better mechanism when you have it.** Set

```json
{ "advisorModel": "opus" }
```

(or `/advisor opus`, or `claude --advisor opus`) and **subagents inherit it**,
so every sonnet agent runs the canonical *Sonnet main + Opus advisor* pairing.
It sees the full conversation, so it costs no context handoff and needs no
summarising by the caller. Its one limitation is that Claude decides when to
call it — there is no way to force a consult — which is why the framework ships
`gismo:advisor` for setups that don't have it.

Note the pairing rule cuts the other way for the opus agents: an Opus 5+ main
accepts only another Opus 5+ (or Fable) as advisor, so `spec-writer` and
`task-reviewer` gain nothing from `advisorModel: sonnet`.

### Overriding the model tiers

The `model:` values above are **defaults**, not hard constraints — each is just a
pin in the agent's frontmatter (`agents/*.md`). You can override them without
editing any files:

- **Session-wide:** set `CLAUDE_CODE_SUBAGENT_MODEL=<alias>` to force *every*
  agent onto one model for that session — e.g. `CLAUDE_CODE_SUBAGENT_MODEL=sonnet`
  to run the whole framework cheaper, or `=opus` for maximum capability. This
  takes precedence over the frontmatter pins.
- **Per agent, permanently:** edit the `model:` line in that agent's file (valid
  aliases: `opus`, `sonnet`, `haiku`, `fable`, or a full model id).
- **Unpin entirely:** remove the `model:` line (or set `model: inherit`) and that
  agent runs on your **main session's** model instead of a fixed tier.

### Prompting standards

The agent and skill prompts follow Anthropic's official model-specific
prompting guides — [Opus 5.6](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-6),
[Sonnet 5.6](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-6),
[Fable 5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5).
In particular: reviewers report with coverage first and filter downstream
(never "only high-severity"); verification lives in an independent
fresh-context reviewer rather than "double-check your work" instructions;
subagent spawning is explicitly capped; task specs carry the full
specification up front (zero-discovery rule); and reports must ground every
claim in tool-result evidence. Keep these properties when editing prompts.

**Skills** (invoke as `/gismo:<name>`):

| Skill | Purpose |
|---|---|
| `/gismo:design` | Choose a feature's interface before planning: alternatives from least to most intrusive, measured, with an intrusion budget of core files; `audit` measures an existing branch |
| `/gismo:plan` | Triage (quick/standard) + planning conventions → `plan.md` (+ decomposition) |
| `/gismo:implement` | Closed-loop orchestration of an approved plan, in either mode |
| `/gismo:evidence-log` | Run a command through a verbatim numbered logger; reports cite log path and line range |
| `/gismo:review` | Review of a change at four depths (`light`, `medium`, `large`, `ultra`) into one triaged report; `resolve` to process a report with you; `cleanup` for the one-off tree cleanup |
| `/gismo:tidy` | Strip change-narration comments from the diff before committing |
| `/gismo:pr` | Write the pull-request description from the design, plan and review records, per repository; opens a draft pull request only on an explicit yes |
| `/gismo:dev-config` | Set the build dir, and the machine-wide memory cap and job pool |
| `/gismo:build-target` | Guarded `make <target>` — the only sanctioned build |
| `/gismo:syntax-check` | Per-file `-fsyntax-only` gate via `compile_commands.json` |
| `/gismo:run-tests` | Build + run unit tests, optionally filtered; `expect_red.sh` checks that named tests fail (the red run of a bug fix) |
| `/gismo:tree` | Core-library map (src/, examples/, unittests/) |
| `/gismo:module-map` | Per-submodule context for `optional/` modules |
| `/gismo:audit-models` | Check each subagent ran on the tier its definition declares |
| `/gismo:diagnose` | Mine past runs, transcripts and memory for recurring agent defects |

## Installation

### Via the Claude Code CLI

```bash
claude plugin marketplace add gismo/gsAgents
claude plugin install gismo@gsagents
```

Or, from a local checkout of this repo:

```bash
claude plugin marketplace add /path/to/gsAgents
claude plugin install gismo@gsagents
```

### Via the G+Smo CMake flag (optional)

For developers who want the install driven from their G+Smo build configuration:

```bash
cmake -DGISMO_INSTALL_AGENTS=ON \
      -DGISMO_AGENTS_SOURCE=/path/to/gsAgents \
      -DGISMO_AGENTS_SCOPE=user .
cmake --build . --target install-agents
```

`GISMO_AGENTS_SCOPE` is `user` (default), `project`, or `local`. The target
validates the manifest before touching your configuration and is safe to re-run.
Opting out (the default, `GISMO_INSTALL_AGENTS=OFF`) leaves your tree untouched.

## Repository layout

```
gsAgents/
├── .claude-plugin/
│   ├── plugin.json         # plugin manifest
│   └── marketplace.json    # this repo doubles as its own marketplace
├── agents/*.md             # agent definitions (Claude format)
├── skills/<name>/          # SKILL.md + scripts/, per the Agent Skills standard
│   ├── design/             #   scripts/ (intrusion measure and budget check, with tests)
│   ├── implement/          #   TASK_CONTRACT.md (protocol), STANDING_RULES.md (every-run rules)
│   └── review/             #   CONVENTIONS.md (the rulebook), scripts/ (scope, lint, tree cleanup)
├── hooks/hooks.json        # PreToolUse guard against model overrides
├── scripts/                # guard-agent-model.py, audit-agent-models.py
├── docs/design/            # dated design records
├── cmake/InstallPlugin.cmake
└── CMakeLists.txt          # optional install flag
```

There is **no build or generation step**: the repository *is* the plugin. Skills
reference their bundled scripts via `${CLAUDE_PLUGIN_ROOT}`, which the CLI
resolves at load time.

## Generated context maps

`/gismo:tree` and `/gismo:module-map` generate per-checkout maps into
`<gismo-root>/.claude/gismo-maps/` — they are project data, not shipped with the
plugin (one install serves many worktrees). On a fresh checkout the maps do not
exist yet; the skills generate them on first use.

## Scope

gsAgents currently targets **Claude Code only**. GitHub Copilot CLI and OpenCode
were evaluated and deferred — see `PLUGIN_MIGRATION_BRIEF.md` for the provider
research and the rationale.
