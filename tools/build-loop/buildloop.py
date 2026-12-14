#!/usr/bin/env python3
"""Drives headless Claude Code through tools/build-loop/roadmap.md."""
import json
import os
import re
import subprocess
import time
from datetime import datetime, timezone
from dataclasses import dataclass, field
from pathlib import Path

REPOS = {"gutter": "rthaines211/gutter", "gutter-server": "rthaines211/gutter-server"}
REPO_PATHS = {name: Path.home() / "Projects" / name for name in REPOS}

HERE = Path(__file__).parent
DATA = Path.home() / "Projects/.build-loop"  # all runtime data (state, results, logs, worktrees); tests patch it
STEPS = ["plan", "build", "review", "prove", "ship"]
MODEL = "claude-opus-5-5"
LIMIT = re.compile(r"(?i)(usage|rate) limit|limit reached|resets at")
LIMIT_SLEEP = 900

HEADING = re.compile(r"^## \d+\.\s*(\S+)\s*$")
KEY = re.compile(r"^(repo|requires|done when):\s*(.*)$")


class GuardTripped(Exception):
    pass


def remote_head(repo, branch="main", *, gh="gh", sleep=time.sleep):
    """Default-branch sha from GitHub; repo is a REPOS key. No local git config involved."""
    cmd = [gh, "api", f"repos/{REPOS[repo]}/git/ref/heads/{branch}", "--jq", ".object.sha"]
    for i in range(3):
        try:
            p = subprocess.run(cmd, cwd="/", capture_output=True, text=True)
            if p.returncode == 0 and p.stdout.strip():
                return p.stdout.strip()
        except OSError:
            pass
        if i < 2:
            sleep(30)
    raise GuardTripped(f"cannot read remote head of {repo}@{branch}")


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
    result_path = DATA / "results" / f"{eid}-{step}.json"
    log_dir = DATA / "logs"
    result_path.parent.mkdir(parents=True, exist_ok=True)
    log_dir.mkdir(parents=True, exist_ok=True)
    ctx = {**ctx, "repo_full": REPOS[ctx["repo"]], "result_path": str(result_path), "log_dir": str(log_dir)}
    prompt = render_prompt(step, ctx)
    cmd = [claude, "-p", prompt, "--output-format", "json", "--permission-mode", "auto",
           "--settings", str(HERE / "settings.json"), "--model", MODEL, "--add-dir", ctx["worktree"],
           "--add-dir", str(DATA / "results"), "--add-dir", str(DATA / "logs")]
    env = {**os.environ, "BUILDLOOP_HOOK": str(HERE / "hooks" / "bash_guard.py")}
    result_path.unlink(missing_ok=True)
    n = runs = 0
    while True:
        n += 1
        p = subprocess.run(cmd, cwd=ctx["worktree"], capture_output=True, text=True, env=env)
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


RYAN = "rthaines211"
MARK = "<!-- build-loop -->"


def _ts(iso):
    return datetime.fromisoformat(iso.replace("Z", "+00:00"))


def _gh_json(cmd, timeout):
    return json.loads(subprocess.run(cmd, cwd="/", capture_output=True, text=True, check=True, timeout=timeout).stdout)


def pr_snapshot(repo, pr, *, gh="gh", timeout=60):
    return _gh_json([gh, "pr", "view", str(pr), "--repo", repo, "--json", "state,comments,reviews,mergedAt"], timeout)


def new_comments(snap, since_iso):
    since = _ts(since_iso)
    out = []
    for kind, when in (("comments", "createdAt"), ("reviews", "submittedAt")):
        for c in snap.get(kind) or []:
            body = (c.get("body") or "").strip()
            if (c.get("author") or {}).get("login") == RYAN and c.get(when) and _ts(c[when]) > since \
                    and body and MARK not in body:
                out.append(body)
    return out


def handoff(repo, pr, summary, *, gh="gh", entry=""):
    body = (f"{MARK}\n**Ready for you.** What to test:\n{summary}\n\n"
            "Merge when happy; the loop starts the next entry after the merge.")
    subprocess.run([gh, "pr", "comment", str(pr), "--repo", repo, "--body", body], cwd="/", check=True, timeout=60)
    notify(f"{entry} ready, PR #{pr}")
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def wait_for_pr(repo, pr, since_iso, *, gh="gh", sleep=time.sleep, interval=300, timeout=60):
    fails = 0
    while True:
        try:
            snap = pr_snapshot(repo, pr, gh=gh, timeout=timeout)
            fails = 0
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError, ValueError):
            fails += 1
            if fails >= 12:
                raise RuntimeError(f"cannot read {repo}#{pr} after 12 tries")
            sleep(interval)
            continue
        if snap.get("state") == "MERGED":
            return "merged", None
        if snap.get("state") == "CLOSED":
            return "closed", None
        found = new_comments(snap, since_iso)
        if found:
            return "comment", "\n\n".join(found)
        sleep(interval)


def _questions():
    return DATA / "questions.md"


def _parsed_questions():
    try:
        text = _questions().read_text()
    except OSError:
        return []
    out = []
    # questions are written "> "-quoted, so a question can't contain a header or an Answer: line
    for m in re.finditer(r"^## Q(\d+) \((.*?)\)[ \t]*$(.*?)(?=^## Q\d+ \(|\Z)", text, re.M | re.S):
        body = m.group(3)
        a = re.search(r"^Answer:[ \t]*$", body, re.M)
        q = body[:a.start()] if a else body
        q = "\n".join(l[2:] if l.startswith("> ") else l.lstrip(">") for l in q.strip().splitlines() if l.startswith(">"))
        out.append((int(m.group(1)), m.group(2), q, body[a.end():].strip() if a else ""))
    return out


def ask(entry_id, question, where="questions.md"):
    n = max((q[0] for q in _parsed_questions()), default=0) + 1
    DATA.mkdir(parents=True, exist_ok=True)
    quoted = "\n".join(">" + (" " + l if l else "") for l in question.splitlines())
    with _questions().open("a+") as f:
        f.seek(0)
        text = f.read()
        lead = "\n" if text and not text.endswith("\n") else ""
        f.write(f"{lead}## Q{n} ({entry_id})\n{quoted}\nAnswer:\n\n")
    notify(f"{entry_id} has a question, see {where}")
    return n


def answers_for(entry_id):
    got = [f"Q{n}: {q}\nA: {a}" for n, eid, q, a in _parsed_questions() if eid == entry_id and a]
    return "\n\n".join(got) or "none yet"


def requires_met(refs, *, gh="gh", timeout=60):
    for ref in refs:
        try:
            repo, num = ref.rsplit("#", 1)
            if pr_snapshot(repo, int(num), gh=gh, timeout=timeout).get("state") != "MERGED":
                return False
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError, ValueError):
            return False
    return True
