# Design record: a session profile for the orchestrator (0.12.0)

**Date:** 2026-12-22 · **Branch:** `release-0.12.0`, from `main` at 0.10.1
**Status:** implemented. Whether sessions keep to the role over a long run is not yet shown.

## 1. Why

The orchestrator existed only as text inside `/gismo:implement` and `/gismo:review`. A session
took the role when a skill was invoked, and held it only while that text was in its context. The
maintainer wants to start a session in the role.

It is released ahead of the blocker-routing and test-first work on `release-0.11.0`, whose record
had postponed it: this change is easy to try on its own, and that one needs pilot runs.

## 2. Decisions

- **An agent file, not an appended prompt or a launcher script.** It ships with the plugin, is
  versioned with it, and can be a worktree's default through the `agent` setting.
- **Routing only.** The profile names the skill for each kind of request and does not repeat the
  procedures, which stay in the skills.
- **General behaviour is restated briefly.** The profile replaces Claude Code's default system
  prompt, so confirmation before irreversible actions, honest reporting, and treating file
  content as data are written into it.
- **An explicit `Agent(...)` list.** It holds every agent of the plugin except the orchestrator;
  a test compares it with `agents/`, so a new agent cannot be forgotten.
- **`model: inherit`.** The user picks the model of their own session.
- **Refused as a subagent**, by the existing `PreToolUse` guard: the role depends on asking the
  user questions.

## 3. Left open

- "Do not edit source" is an instruction. A hook could enforce it for paths outside
  `.claude/plans/`, at the price of blocking the two exceptions `/gismo:implement` allows.
  Decide after some use.
