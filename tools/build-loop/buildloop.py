#!/usr/bin/env python3
"""Drives headless Claude Code through tools/build-loop/roadmap.md."""
import argparse
import copy
import hashlib
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time
import traceback
from datetime import datetime, timezone
from dataclasses import dataclass, field, replace
from pathlib import Path
from types import SimpleNamespace

REPOS = {"gutter": "rthaines211/spinrack", "gutter-server": "rthaines211/local-comic-server"}
REPO_PATHS = {name: Path.home() / "Projects" / name for name in REPOS}

HERE = Path(__file__).parent
DATA = Path.home() / "Projects/.build-loop"  # all runtime data (state, results, logs, worktrees); tests patch it
STEPS = ["plan", "build", "review", "prove", "ship"]
MODEL = "claude-opus-5-5"
LIMIT = re.compile(r"(?i)(usage|rate) limit|limit reached|resets at")
LIMIT_SLEEP = 900
STEP_TIMEOUT = 4 * 3600  # seconds; a hung `claude -p` step stops as stuck
PR_WAIT = Path.home() / ".claude/skills/babysit-pr/scripts/pr-wait"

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


# git config keys a step's own work writes: push -u / gh pr create (branch.claude/<x>.remote/.merge) and the
# CodeRabbit CLI (coderabbit.basebranch). Matched on the exact key of each NUL-separated entry, so a value
# can't pose as one of these.
OWN_GIT_KEY = re.compile(r"^(branch\.claude/[A-Za-z0-9._/-]+\.(remote|merge)|coderabbit\.basebranch)$")


def fingerprint(own_result=None):
    """Hash of everything a step must not change: the loop's data except worktrees/logs and the step's own
    result file, the loop's own code, and both repos' git config and hooks. The local twin of guard(): it
    stops a step that got past bash_guard. An unreadable file raises GuardTripped."""
    h = hashlib.sha256()
    roots = [(DATA, ("worktrees", "logs", "qa-artifacts")), (HERE, ("__pycache__", "qa-artifacts"))]
    roots += [(REPO_PATHS[r] / ".git", ()) for r in REPOS]
    for root, skip in roots:
        if not root.exists():
            continue
        for d, dirs, files in os.walk(root):
            rel = Path(d).relative_to(root)
            if rel == Path("."):
                dirs[:] = [x for x in dirs if x not in skip]
            if root.name == ".git":  # config files only: refs and objects change on every commit
                dirs[:] = [x for x in dirs if x in ("worktrees", "hooks") or rel.parts[:1] in (("worktrees",), ("hooks",))]
                if rel.parts[:1] != ("hooks",):
                    files = [f for f in files if f in ("config", "config.worktree")]
            for f in sorted(files):
                fp = Path(d) / f
                if own_result and fp == own_result:
                    continue
                h.update(str(fp).encode())
                try:
                    h.update(str(fp.lstat().st_mode).encode())
                except OSError as err:
                    raise GuardTripped(f"cannot read {fp}: {err}")
                if fp.is_symlink():
                    h.update(os.readlink(fp).encode())
                elif root.name == ".git" and rel.parts[:1] != ("hooks",):  # a step's push/PR adds branch.claude/<x>.*
                    out = subprocess.run(["git", "config", "--file", str(fp), "--list", "-z"], capture_output=True, text=True)
                    keep = "\0".join(e for e in out.stdout.split("\0") if not OWN_GIT_KEY.match(e.split("\n", 1)[0]))
                    if out.returncode != 0:
                        raise GuardTripped(f"cannot parse {fp}")
                    h.update(keep.encode())
                else:
                    try:
                        h.update(fp.read_bytes())
                    except OSError as err:
                        raise GuardTripped(f"cannot read {fp}: {err}")
            dirs.sort()
    return h.hexdigest()


def notify(message):
    esc = message.replace("\\", "\\\\").replace('"', '\\"')
    try:
        subprocess.run(["osascript", "-e", f'display notification "{esc}" with title "SpinRack loop"'])
    except OSError as e:  # no osascript, or it can't start: the message still reaches the terminal
        print(f"notify failed ({e}): {message}", file=sys.stderr)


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
    state = {"entry": None, "step": None, "attempts": {}, "pr": None, "handoff_at": None, "done": [],
             "splits": {}, "status": "running", "verified": {}}
    if Path(path).exists():
        state.update(json.loads(Path(path).read_text()))
    if not isinstance(state["attempts"], dict):  # older state files kept an unused int here
        state["attempts"] = {}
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


def _sha(path):
    try:
        return hashlib.sha256(Path(path).read_bytes()).hexdigest()
    except OSError:
        return None


def _forget(state, path):
    """Delete a result and its verified mark together, so identical bytes written back later aren't trusted."""
    Path(path).unlink(missing_ok=True)
    state.setdefault("verified", {}).pop(Path(path).name, None)


def _result_path(eid, step):
    return DATA / "results" / f"{eid}-{step}.json"


def claude_cmd(step, ctx, claude="claude"):
    ctx = {**ctx, "repo_full": REPOS[ctx["repo"]], "result_path": str(_result_path(ctx["entry_id"], step)),
           "log_dir": str(DATA / "logs")}
    return [claude, "-p", render_prompt(step, ctx), "--output-format", "json", "--permission-mode", "auto",
            "--settings", str(HERE / "settings.json"), "--model", MODEL, "--add-dir", ctx["worktree"],
            "--add-dir", str(DATA / "results"), "--add-dir", str(DATA / "logs"), "--add-dir", str(DATA / "context")]


def run_step(step, ctx, *, claude="claude", sleep=time.sleep):
    """One `claude -p` call per attempt; returns the Result the call wrote."""
    eid = ctx["entry_id"]
    result_path = _result_path(eid, step)
    log_dir = DATA / "logs"
    result_path.parent.mkdir(parents=True, exist_ok=True)
    log_dir.mkdir(parents=True, exist_ok=True)
    cmd = claude_cmd(step, ctx, claude)
    env = {**os.environ, "BUILDLOOP_HOOK": str(HERE / "hooks" / "bash_guard.py")}
    result_path.unlink(missing_ok=True)
    n = runs = 0
    while True:
        n += 1
        try:
            p = subprocess.run(cmd, cwd=ctx["worktree"], capture_output=True, text=True, env=env, timeout=STEP_TIMEOUT)
        except subprocess.TimeoutExpired as e:
            out = "".join(x.decode(errors="replace") if isinstance(x, bytes) else x or "" for x in (e.stdout, e.stderr))
            (log_dir / f"{eid}-{step}-{n}.log").write_text(out)
            return {"status": "stuck", "summary": f"claude -p timed out after {STEP_TIMEOUT / 3600:g} h",
                    "question": None, "pr": None}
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


def wait_for_pr(repo, pr, since_iso, *, gh="gh", sleep=time.sleep, interval=300, timeout=60, info=None):
    """info, if given, gets polled_at: when the poll that returned started."""
    fails = 0
    while True:
        if info is not None:
            info["polled_at"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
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


# --- the loop ---------------------------------------------------------------

SPEC_REL = "docs/superpowers/specs/2026-12-14-spinrack-mac-app-design.md"
ROADMAP_REL = "tools/build-loop/roadmap.md"
SPLIT = re.compile(r"^split:\s*([\w-]+),\s*([\w-]+)\s*$", re.M)
RETRY_SLEEP = 300


class _Stop(Exception):
    def __init__(self, code):
        self.code = code


def _wt(eid):
    return DATA / "worktrees" / eid


def read_main(rel, *, fetch=True):
    """rel from gutter's origin/main; this checkout's copy until it's merged there."""
    repo = str(REPO_PATHS["gutter"])
    if fetch:
        try:
            subprocess.run(["git", "-C", repo, "fetch", "origin"], check=True, capture_output=True, timeout=300)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError):
            print(f"note: fetch of gutter origin failed; reading {rel} from the last-fetched origin/main", file=sys.stderr)
    try:
        return subprocess.run(["git", "-C", repo, "show", f"origin/main:{rel}"], check=True, capture_output=True,
                              text=True, timeout=60).stdout
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError):
        print(f"note: {rel} not readable from gutter origin/main; using {HERE.parent.parent / rel}", file=sys.stderr)
        return (HERE.parent.parent / rel).read_text()


def worktree_for(entry):
    repo, wt = str(REPO_PATHS[entry.repo]), _wt(entry.id)
    subprocess.run(["git", "-C", repo, "fetch", "origin"], check=True)
    if not wt.exists():
        wt.parent.mkdir(parents=True, exist_ok=True)
        # --no-track: no branch tracks origin/main, so a bare push can never land on main
        subprocess.run(["git", "-C", repo, "worktree", "add", "--no-track", "-B", f"claude/{entry.id}",
                        str(wt), "origin/main"], check=True)
    # pre-push backstop for this worktree only; Ryan's checkout and other worktrees keep their hooks
    subprocess.run(["git", "-C", repo, "config", "extensions.worktreeConfig", "true"], check=True)
    subprocess.run(["git", "-C", str(wt), "config", "--worktree", "core.hooksPath", str(_githooks())], check=True)
    return str(wt)


def remove_worktree(eid, repo, path):
    p = subprocess.run(["git", "-C", str(REPO_PATHS[repo]), "worktree", "remove", "--force", path],
                       capture_output=True, text=True)
    if p.returncode:
        print(f"warning: worktree remove failed for {eid}: {p.stderr.strip()}", file=sys.stderr)


def default_deps():
    return SimpleNamespace(run_step=run_step, wait_for_pr=wait_for_pr, handoff=handoff, ask=ask, notify=notify,
                           requires_met=requires_met, remote_head=remote_head, worktree_for=worktree_for,
                           remove_worktree=remove_worktree, sleep=time.sleep,
                           read_roadmap=lambda: read_main(ROADMAP_REL), read_spec=lambda: read_main(SPEC_REL))


def apply_splits(entries, splits):
    """Expand split entries recursively, in order. A cycle or a repeated id raises ValueError."""
    def expand(e, seen):
        if e.id in seen:
            raise ValueError(f"split cycle at {e.id}")
        if e.id not in splits:
            return [e]
        return [y for i in splits[e.id] for y in expand(replace(e, id=i), seen | {e.id})]
    out = [y for e in entries for y in expand(e, frozenset())]
    ids = [e.id for e in out]
    dup = next((i for i in ids if ids.count(i) > 1), None)
    if dup:
        raise ValueError(f"split id {dup} appears twice")
    return out


def _leaves(splits, eid):
    return [y for i in splits[eid] for y in _leaves(splits, i)] if eid in splits else [eid]


def _split_note(state, eid):
    for x, parts in state["splits"].items():
        if eid in parts[1:]:
            a = parts[parts.index(eid) - 1]
            if all(i in state["done"] for i in _leaves(state["splits"], a)):
                return f"This entry is the second part of {x}; part {a} is merged. Plan only what remains."
    return ""


def _context_dir():
    return DATA / "context"


def _lcs_check():
    return DATA / "bin" / "lcs-check"


def _githooks():
    return DATA / "githooks"


def _install(src, dst):
    """Copy src to dst, mode 0755, via tmp + os.replace: never write through a planted symlink."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_name(f".{dst.name}.{os.getpid()}")
    tmp.unlink(missing_ok=True)
    shutil.copy(src, tmp)
    tmp.chmod(0o755)
    os.replace(tmp, dst)


def write_context(spec, roadmap):
    _context_dir().mkdir(parents=True, exist_ok=True)
    (_context_dir() / "spec.md").write_text(spec)
    (_context_dir() / "roadmap.md").write_text(roadmap)
    _install(HERE / "lcs-check", _lcs_check())  # the hook blocks tools/build-loop, so steps run this copy
    _install(HERE / "hooks" / "pre-push", _githooks() / "pre-push")


def _ctx(state, e):
    return dict(entry_id=e.id, repo=e.repo, repo_path=str(REPO_PATHS[e.repo]),
                worktree=state.get("worktree") or str(_wt(e.id)), branch=state.get("branch") or f"claude/{e.id}",
                scope=e.scope, done_when=e.done_when, spec_path=str(_context_dir() / "spec.md"),
                roadmap_path=str(_context_dir() / "roadmap.md"), lcs_check=str(_lcs_check()), answers=answers_for(e.id), pr=state.get("pr"),
                comment=state.get("comment"), split_note=_split_note(state, e.id),
                server_repo=str(REPO_PATHS["gutter-server"]), lcs_worktree=str(_wt(f"lcs-{e.id}")), pr_wait=str(PR_WAIT))


def _pr_number(pr):
    if isinstance(pr, str) and pr.strip().isdigit():
        pr = int(pr)
    return pr if type(pr) is int and pr > 0 else None


def _halt(state, deps, status, msg):
    state["status"] = status
    deps.notify(msg)
    raise _Stop(2)


def _run(state, e, step, deps):
    """One claude step inside the guard; returns a done result or stops."""
    path = _result_path(e.id, step)
    r = _read_result(path)
    # resume only from a result this loop checked: not one a killed step, or a forged write, left behind
    if not (r and r["status"] == "done" and state["verified"].get(path.name) == _sha(path)):
        before = {repo: deps.remote_head(repo) for repo in REPOS}  # both: macos-target builds from both repos
        state["verified"].pop(path.name, None)  # single use: this run must earn its own mark
        files_before = fingerprint(path)
        t0 = time.monotonic()
        print(f"build-loop: {e.id} {step} started", file=sys.stderr)
        r = deps.run_step(step, _ctx(state, e))
        mins = (time.monotonic() - t0) / 60
        print(f"build-loop: {e.id} {step} ended ({r.get('status')}) after {mins:.0f} min", file=sys.stderr)
        try:
            for repo in REPOS:
                guard(before[repo], deps.remote_head(repo), f"{step} ({repo})")
            if fingerprint(path) != files_before:
                raise GuardTripped(f"the loop's own files, results or git config/hooks changed during {step}")
        except BaseException:
            _forget(state, path)  # never resume a step whose after-checks didn't pass
            raise
        if path.exists():
            state["verified"][path.name] = _sha(path)
    if r["status"] == "needs-ryan":
        state["status"] = "needs-ryan"
        deps.ask(e.id, r.get("question") or r.get("summary") or "", str(DATA / "questions.md"))
        raise _Stop(2)
    if r["status"] != "done":
        _halt(state, deps, "stuck", f"{e.id} {step} stuck: {r.get('summary')}")
    return r


def _start(state, entries, deps):
    left = [e for e in entries if e.id not in state["done"]]
    if not left:
        deps.notify("LCS for Mac v1 roadmap complete")
        raise _Stop(0)
    e = left[0]
    if not deps.requires_met(e.requires):
        if state.get("waiting_on") != e.requires:
            deps.notify(f"waiting on {', '.join(e.requires)}")
            state["waiting_on"] = e.requires
        deps.sleep(RETRY_SLEEP)
        return state
    try:
        wt = deps.worktree_for(e)
    except (subprocess.CalledProcessError, OSError) as err:
        _halt(state, deps, "stuck", f"{e.id}: worktree setup failed: {err}")
    state.update(entry=e.id, step="plan", status="running", waiting_on=None, worktree=wt, branch=f"claude/{e.id}")
    return state


def _merged(state, e, deps):
    deps.remove_worktree(e.id, e.repo, state.get("worktree") or str(_wt(e.id)))
    state["done"].append(e.id)
    gone, cur = [e.id], e.id
    while True:  # the last part of a split finishes its parent too
        parent = next((x for x, parts in state["splits"].items() if parts[-1] == cur), None)
        if parent is None:
            break
        gone.append(parent)
        cur = parent
    for eid in gone:
        state["attempts"].pop(eid, None)
        for step in STEPS + ["fix"]:  # exact names: a <eid>-* glob would also eat entry "<eid>-x"'s results
            _forget(state, _result_path(eid, step))
    state.update(entry=None, step=None, pr=None, handoff_at=None, comment=None, summary=None, seen_at=None,
                 worktree=None, branch=None, status="running")


def _tick(state, entries, deps):
    if state["entry"] is None:
        return _start(state, entries, deps)
    e = {x.id: x for x in entries}.get(state["entry"])
    if e is None:
        _halt(state, deps, "stuck", f"entry {state['entry']} is not in the roadmap")
    step = state["step"]
    if step in STEPS:
        r = _run(state, e, step, deps)
        m = SPLIT.search(r.get("summary") or "") if step == "plan" and e.repo == "gutter-server" else None
        if m:
            a, b = m.groups()
            taken = {x.id for x in entries} | set(state["done"]) | set(state["splits"]) \
                | {i for parts in state["splits"].values() for i in parts}
            if a == b or a in taken or b in taken:  # taken includes e.id; a bad split saved would brick every rerun
                _halt(state, deps, "stuck", f"{e.id} plan proposed split: {a}, {b}, but a gutter-server split needs "
                      f"two new ids, different from each other, from {e.id} and from every roadmap, done or split id. "
                      "Rerun to plan again.")
            state["splits"][e.id] = [a, b]
            _result_path(a, "plan").parent.mkdir(parents=True, exist_ok=True)
            _result_path(a, "plan").write_text(json.dumps(r))
            state.update(entry=a, step="build")
        elif step == "ship":
            pr = _pr_number(r.get("pr"))
            if pr is None:
                _halt(state, deps, "stuck", f"{e.id} ship stuck: ship returned no PR number")
            state.update(pr=pr, summary=r.get("summary"), step="handoff")
        else:
            state["step"] = STEPS[STEPS.index(step) + 1]
    elif step == "fix":
        r = _run(state, e, "fix", deps)
        _forget(state, _result_path(e.id, "fix"))  # the next comment's fix must run, not resume
        state["attempts"][e.id] = state["attempts"].get(e.id, 0) + 1
        state.update(summary=r.get("summary"), comment=None, step="handoff")
    elif step == "handoff":
        try:
            state["handoff_at"] = deps.handoff(REPOS[e.repo], state["pr"], state.get("summary") or "", entry=e.id)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError):
            deps.notify("hand-off comment failed, retrying in 5 min")
            deps.sleep(RETRY_SLEEP)
            return state
        state["step"] = "wait"
    elif step == "wait":
        info = {}
        try:
            # after a fix, look back to when the comment was found, so one posted during the fix isn't lost
            kind, body = deps.wait_for_pr(REPOS[e.repo], state["pr"], state.get("seen_at") or state["handoff_at"],
                                          info=info)
        except RuntimeError as err:
            _halt(state, deps, "stuck", f"can't read PR #{state['pr']}: {err}")
        state["seen_at"] = None
        if kind == "merged":
            _merged(state, e, deps)
        elif kind == "closed":
            _halt(state, deps, "stuck", f"{e.id} PR #{state['pr']} was closed without merging")
        else:
            state.update(step="fix", comment=body, seen_at=info.get("polled_at"))
            if state["attempts"].get(e.id, 0) >= 3:  # stops a fix -> bot reply -> fix cycle
                state["attempts"][e.id] = 0  # a rerun means Ryan looked: three more rounds, starting with this comment
                state["status"] = "needs-ryan"
                deps.ask(e.id, f"3 fix rounds on PR #{state['pr']} without a merge \u2014 please review",
                         str(DATA / "questions.md"))
                raise _Stop(2)
    else:
        _halt(state, deps, "stuck", f"{e.id}: unknown step {step!r}")
    return state


def tick(state, entries, deps):
    """One unit of work. Returns the new state, or None to stop (exit code in state["exit"])."""
    try:
        return _tick(state, entries, deps)
    except GuardTripped as err:
        deps.notify(f"build-loop stopped: {err}")
        code = 3
    except _Stop as s:
        code = s.code
    state["exit"] = code
    return None


def loop(state, deps, path):
    if state.get("status") in ("needs-ryan", "stuck"):
        if state.get("entry") and state.get("step"):
            _forget(state, _result_path(state["entry"], state["step"]))
        state["status"] = "running"
    texts = None
    try:
        while True:
            if texts is None or state["entry"] is None:  # re-read between entries so merged edits take effect
                texts = (deps.read_spec(), deps.read_roadmap())
                roadmap = parse_roadmap(texts[1])
            try:
                entries = apply_splits(roadmap, state["splits"])
            except ValueError as err:
                deps.notify(f"build-loop stopped: bad splits in state.json: {err}")
                state["status"] = "stuck"
                save_state(path, state)
                return 2
            if state["step"] in STEPS + ["fix"]:
                write_context(*texts)
            work = copy.deepcopy(state)  # state stays the last good one; Ctrl-C or a crash saves it
            new = tick(work, entries, deps)
            if new is None:
                code = work.pop("exit")
                save_state(path, work)
                return code
            state = new
            save_state(path, state)
    except KeyboardInterrupt:
        save_state(path, state)
        print("stopped (Ctrl-C); run again to resume")
        return 130
    except Exception as err:
        save_state(path, state)
        deps.notify(f"build-loop crashed: {type(err).__name__}: {err}")
        traceback.print_exc()
        return 1


def _short_refs(refs):
    """o/r#15, o/r#16 -> o/r#15, #16"""
    out, prev = [], None
    for ref in refs:
        repo, _, num = ref.rpartition("#")
        out.append(f"#{num}" if repo == prev else ref)
        prev = repo
    return ", ".join(out)


def dry_run(state, entries):
    try:
        entries = apply_splits(entries, state["splits"])
    except ValueError as err:
        print(f"bad splits in state.json: {err}")
        return 2
    if state["entry"] is None:
        left = [e for e in entries if e.id not in state["done"]]
        if not left:
            print("next: none, roadmap complete")
            return 0
        e, step = left[0], "plan"
        if not requires_met(e.requires):  # same check the loop makes before starting an entry
            print(f"waiting on {_short_refs(e.requires)}")
            return 0
    else:
        e, step = next((x for x in entries if x.id == state["entry"]), None), state["step"]
        if e is None:
            print(f"next: {state['entry']} (not in roadmap: check splits/roadmap)")
            return 2
    ctx = _ctx(state, e)
    print(f"next: {e.id} {step}")
    print(f"worktree: {ctx['worktree']}")
    print(f"command: {shlex.join(claude_cmd(step, ctx)) if step in STEPS + ['fix'] else 'none (' + step + ')'}")
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(
        prog="run", usage="run [--dry-run] [--roadmap PATH]",
        description="Drive headless Claude Code through the build-loop roadmap.",
        epilog="exit codes: 0 roadmap done, 1 crashed, 2 stopped for Ryan, 3 guard tripped, 130 Ctrl-C")
    ap.add_argument("--dry-run", action="store_true",
                    help="print the next entry, step, worktree and claude command, then exit without running anything")
    ap.add_argument("--roadmap", type=Path, metavar="PATH",
                    help="roadmap to use (default: gutter's origin/main copy, else this checkout's)")
    args = ap.parse_args(argv)
    state_path = DATA / "state.json"
    state = load_state(state_path)
    if args.dry_run:  # read-only: no fetch, no writes
        text = args.roadmap.read_text() if args.roadmap else read_main(ROADMAP_REL, fetch=False)
        return dry_run(state, parse_roadmap(text))
    missing = [t for t in ("claude", "gh") if not shutil.which(t)]
    if missing:
        print(f"build-loop: {', '.join(missing)} not on PATH", file=sys.stderr)
        return 2
    DATA.mkdir(parents=True, exist_ok=True)
    deps = default_deps()
    if args.roadmap:
        deps.read_roadmap = args.roadmap.read_text
    return loop(state, deps, state_path)


def _term_as_interrupt(signum, frame):
    raise KeyboardInterrupt  # kill <pid> takes the Ctrl-C path: subprocess.run kills the claude -p child, state is saved


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, _term_as_interrupt)
    sys.exit(main())
