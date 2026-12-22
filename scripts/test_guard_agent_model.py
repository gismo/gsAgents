"""pytest suite for guard-agent-model.py and the orchestrator's dispatch list.

The guard is run as the hook runs it: a JSON payload on stdin, a JSON decision
(or nothing) on stdout.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Dict, Optional

import pytest

ROOT = Path(__file__).resolve().parent.parent
GUARD = ROOT / "scripts" / "guard-agent-model.py"


def decide(tool_input: Dict[str, str]) -> Optional[str]:
    """Return the guard's reason for denying the call, or None if it lets it through."""
    r = subprocess.run([sys.executable, str(GUARD)], input=json.dumps({"tool_input": tool_input}),
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    if not r.stdout:
        return None
    out = json.loads(r.stdout)["hookSpecificOutput"]
    assert out["permissionDecision"] == "deny"
    return out["permissionDecisionReason"]


@pytest.mark.parametrize("extra", [{}, {"model": "opus"}])
def test_orchestrator_is_refused_as_subagent(extra: Dict[str, str]) -> None:
    reason = decide({"subagent_type": "gismo:orchestrator", **extra})
    assert reason is not None and "claude --agent gismo:orchestrator" in reason


@pytest.mark.parametrize("tool_input", [
    {"subagent_type": "other:orchestrator"},
    {"subagent_type": "gismo:task-lead"},
    {"subagent_type": "gismo:scout", "model": "haiku"},
    {"subagent_type": "Explore", "model": "sonnet"},
])
def test_allowed(tool_input: Dict[str, str]) -> None:
    assert decide(tool_input) is None


@pytest.mark.parametrize("tool_input", [
    {"subagent_type": "gismo:scout", "model": "opus"},
    {"subagent_type": "Explore"},
    {},
])
def test_tier_rules(tool_input: Dict[str, str]) -> None:
    assert decide(tool_input) is not None


def test_orchestrator_can_dispatch_every_other_agent() -> None:
    """The profile's ``Agent(...)`` list names each agent of the plugin except itself."""
    text = (ROOT / "agents" / "orchestrator.md").read_text(encoding="utf-8")
    listed = re.search(r"^tools: Agent\(([^)]*)\)", text, re.M)
    assert listed is not None
    names = {n.strip() for n in listed.group(1).split(",")}
    shipped = {f"gismo:{p.stem}" for p in (ROOT / "agents").glob("*.md")}
    assert names == shipped - {"gismo:orchestrator"}
