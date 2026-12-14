#!/usr/bin/env python3
"""Drives headless Claude Code through tools/build-loop/roadmap.md."""
import json
import os
import re
from dataclasses import dataclass, field
from pathlib import Path

REPOS = {"gutter": "rthaines211/gutter", "gutter-server": "rthaines211/gutter-server"}
REPO_PATHS = {name: Path.home() / "Projects" / name for name in REPOS}

HEADING = re.compile(r"^## \d+\.\s*(\S+)\s*$")
KEY = re.compile(r"^(repo|requires|done when):\s*(.*)$")


@dataclass
class Entry:
    id: str
    repo: str
    requires: list = field(default_factory=list)
    scope: str = ""
    done_when: str = ""


def parse_roadmap(text):
    entries, cur, scope = [], None, []

    def close():
        if cur:
            cur.scope = "\n".join(scope).strip()
            entries.append(cur)

    for line in text.splitlines():
        m = HEADING.match(line)
        if m:
            close()
            cur, scope = Entry(id=m.group(1), repo=""), []
            continue
        if cur is None:
            continue
        k = KEY.match(line)
        if k:
            key, val = k.groups()
            if key == "repo":
                cur.repo = val.strip()
            elif key == "requires":
                cur.requires = [r.strip() for r in val.split(",") if r.strip()]
            else:
                cur.done_when = val.strip()
        elif line.strip():
            scope.append(line.strip())
    close()
    return entries


def load_state(path):
    state = {"entry": None, "step": None, "attempts": 0, "pr": None, "handoff_at": None, "done": []}
    if Path(path).exists():
        state = json.loads(Path(path).read_text())
    state.setdefault("splits", {})
    return state


def save_state(path, state):
    path = Path(path)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(state, indent=2))
    os.replace(tmp, path)
