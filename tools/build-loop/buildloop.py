#!/usr/bin/env python3
"""Drives headless Claude Code through tools/build-loop/roadmap.md."""
import json
import os
import re
import subprocess
import time
from dataclasses import dataclass, field
from pathlib import Path

REPOS = {"gutter": "rthaines211/gutter", "gutter-server": "rthaines211/gutter-server"}
REPO_PATHS = {name: Path.home() / "Projects" / name for name in REPOS}

HERE = Path(__file__).parent
BASE = HERE  # logs/ and results/ live here; tests patch it
STEPS = ["plan", "build", "review", "prove", "ship"]
MODEL = "claude-opus-5-5"
LIMIT = re.compile(r"(?i)(usage|rate) limit|limit reached|resets at")
LIMIT_SLEEP = 900

HEADING = re.compile(r"^## \d+\.\s*(\S+)\s*$")
KEY = re.compile(r"^(repo|requires|done when):\s*(.*)$")


class GuardTripped(Exception):
    pass


def remote_head(repo_path, branch="main"):
    out = subprocess.run(["git", "ls-remote", "origin", f"refs/heads/{branch}"], cwd=repo_path,
                         capture_output=True, text=True, check=True).stdout.split()
    return out[0] if out else ""


def guard(before, after, step):
    if before != after:
        raise GuardTripped(f"default branch moved during {step}: {before[:8]} -> {after[:8]}")


def notify(message):
    esc = message.replace("\\", "\\\\").replace('"', '\\"')
    subprocess.run(["osascript", "-e", f'display notification "{esc}" with title "SpinRack loop"'])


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


def render_prompt(step, ctx):
    ctx = {k: ("" if v is None else v) for k, v in ctx.items()}
    text = "\n".join((HERE / "prompts" / f"{n}.md").read_text() for n in ("common", step))
    return text.format_map(ctx)


def _read_result(path):
    try:
        r = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return None
    return r if isinstance(r, dict) and r.get("status") in ("done", "stuck", "needs-ryan") else None


def _is_error(stdout):
    try:
        return bool(json.loads(stdout).get("is_error"))
    except (ValueError, AttributeError):
        return False


def run_step(step, ctx, *, claude="claude", sleep=time.sleep):
    """One `claude -p` call per attempt; returns the Result the call wrote."""
    eid = ctx["entry_id"]
    result_path = BASE / "results" / f"{eid}-{step}.json"
    log_dir = BASE / "logs"
    result_path.parent.mkdir(parents=True, exist_ok=True)
    log_dir.mkdir(parents=True, exist_ok=True)
    ctx = {**ctx, "result_path": str(result_path), "log_dir": str(log_dir)}
    prompt = render_prompt(step, ctx)
    cmd = [claude, "-p", prompt, "--output-format", "json", "--permission-mode", "auto",
           "--settings", str(HERE / "settings.json"), "--model", MODEL, "--add-dir", ctx["worktree"], "--add-dir", str(BASE)]
    result_path.unlink(missing_ok=True)
    n = runs = 0
    while True:
        n += 1
        p = subprocess.run(cmd, cwd=ctx["worktree"], capture_output=True, text=True)
        (log_dir / f"{eid}-{step}-{n}.log").write_text(p.stdout + p.stderr)
        if (p.returncode != 0 or _is_error(p.stdout)) and LIMIT.search(p.stdout + p.stderr):
            sleep(LIMIT_SLEEP)  # not counted as an attempt, no cap
            continue
        runs += 1
        r = _read_result(result_path)
        if r:
            return r
        result_path.unlink(missing_ok=True)
        if runs == 2:
            return {"status": "stuck", "summary": "no result file after 2 runs", "question": None, "pr": None}
