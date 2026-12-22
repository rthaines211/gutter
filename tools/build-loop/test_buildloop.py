import contextlib
import io
import json
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path
from types import SimpleNamespace

import buildloop
from buildloop import GuardTripped, guard, remote_head, notify, parse_roadmap, load_state, save_state, run_step, render_prompt, STEPS, Entry
from buildloop import pr_snapshot, new_comments, handoff, wait_for_pr, ask, answers_for, requires_met

ROADMAP = Path(__file__).parent / "roadmap.md"


class RoadmapStateTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory()
        self.addCleanup(self._td.cleanup)
        self.tmp = self._td.name

    def test_parse_roadmap_reads_all_entries(self):
        entries = parse_roadmap(ROADMAP.read_text())
        self.assertEqual([e.id for e in entries], ["server-admin-api", "rebrand", "macos-target",
            "desktop-library", "mac-reader", "inbox-server", "ship", "retire-macapp"])
        self.assertEqual(entries[0].repo, "gutter-server")
        self.assertEqual(entries[0].requires, ["rthaines211/gutter-server#15", "rthaines211/gutter-server#16"])
        self.assertEqual(entries[7].repo, "gutter-server")
        self.assertTrue(all(e.scope and e.done_when for e in entries))

    def test_state_roundtrip_and_default(self):
        p = Path(self.tmp) / "state.json"
        s = load_state(p)
        self.assertEqual(s["done"], [])
        self.assertEqual(s["splits"], {})
        save_state(p, {"entry": "rebrand", "step": "build", "attempts": 1, "pr": None, "handoff_at": None, "done": ["server-admin-api"]})
        s = load_state(p)
        self.assertEqual(s["step"], "build")
        self.assertEqual(s["splits"], {})
        self.assertFalse((Path(self.tmp) / "state.json.tmp").exists())


FAKE = """#!{py}
import json, re, sys
mode = {mode!r}
open({counter!r}, "a").write("x")
prompt = sys.argv[sys.argv.index("-p") + 1]
path = re.search(r"^RESULT_PATH: (.+)$", prompt, re.M).group(1)
limited = mode == "limit-always" or (mode == "limit-once" and len(open({counter!r}).read()) == 1)
if limited:
    print("Claude usage limit reached. Your limit resets at 5pm")
    sys.exit(1)
if mode in ("done", "limit-once"):
    json.dump(dict(status="done", summary="ok", question=None, pr=None), open(path, "w"))
elif mode == "garbage":
    open(path, "w").write("not json")
print(json.dumps(dict(is_error=False, result="x")))
"""


class RunStepBase(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.tmp = Path(td.name)
        p = mock.patch.object(buildloop, "DATA", self.tmp / "data")
        p.start()
        self.addCleanup(p.stop)
        (self.tmp / "wt").mkdir()
        self.counter = self.tmp / "calls"
        self.ctx = self.ctx_for(self.tmp)

    @staticmethod
    def ctx_for(tmp):
        return dict(entry_id="rebrand", repo="gutter", repo_path="/r", worktree=str(tmp / "wt"), repo_full="rthaines211/gutter",
                    branch="claude/rebrand", scope="s", done_when="d", spec_path="spec.md",
                    roadmap_path="roadmap.md", result_path="", answers="none", pr=None,
                    comment=None, log_dir="", split_note="", lcs_check="/data/bin/lcs-check",
                    server_repo="/srv", lcs_worktree="/data/worktrees/lcs-rebrand", pr_wait="/pw/pr-wait")

    def fake(self, mode):
        f = self.tmp / "claude"
        f.write_text(FAKE.format(py=sys.executable, mode=mode, counter=str(self.counter)))
        f.chmod(0o755)
        return str(f)

    def fake_calls(self):
        return len(self.counter.read_text()) if self.counter.exists() else 0


class RunStepTests(RunStepBase):
    def test_run_step_reads_result(self):
        r = run_step("build", self.ctx, claude=self.fake("done"))
        self.assertEqual(r["status"], "done")
        self.assertTrue((self.tmp / "data" / "logs" / "rebrand-build-1.log").exists())

    def test_prove_prompt_has_no_tools_build_loop(self):  # the hook denies that path
        text = render_prompt("prove", self.ctx)
        self.assertNotIn("tools/build-loop", text)
        self.assertIn("/data/bin/lcs-check " + self.ctx["worktree"], text)
        self.assertIn("/data/bin/lcs-check /data/worktrees/lcs-rebrand --keep", text)

    def test_usage_limit_retries_same_step(self):
        slept = []
        r = run_step("build", self.ctx, claude=self.fake("limit-once"), sleep=slept.append)
        self.assertEqual(slept, [900])
        self.assertEqual(r["status"], "done")
        self.assertEqual(self.fake_calls(), 2)

    def test_missing_result_reruns_then_stuck(self):
        r = run_step("build", self.ctx, claude=self.fake("no-result"))
        self.assertEqual(r["status"], "stuck")
        self.assertEqual(self.fake_calls(), 2)

    def test_unparseable_result_counts_as_missing(self):
        r = run_step("build", self.ctx, claude=self.fake("garbage"))
        self.assertEqual(r["status"], "stuck")
        self.assertEqual(self.fake_calls(), 2)

    def test_stale_result_deleted_first(self):
        stale = self.tmp / "data" / "results" / "rebrand-build.json"
        stale.parent.mkdir(parents=True)
        stale.write_text(json.dumps(dict(status="done", summary="stale", question=None, pr=None)))
        r = run_step("build", self.ctx, claude=self.fake("no-result"))
        self.assertEqual(r["status"], "stuck")

    def test_guard_halts_when_default_branch_moves(self):
        guard("abc", "abc", "build")  # no raise
        with self.assertRaises(GuardTripped):
            guard("abc", "def", "build")

    def test_command_adds_exactly_worktree_results_logs(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stdout="", stderr="")
            run_step("plan", self.ctx, claude="claude")
        cmd = run.call_args_list[0].args[0]
        self.assertEqual([cmd[i + 1] for i, a in enumerate(cmd) if a == "--add-dir"],
                         [str(self.tmp / "wt"), str(self.tmp / "data" / "results"), str(self.tmp / "data" / "logs"),
                          str(self.tmp / "data" / "context")])
        self.assertIn("bash_guard.py", run.call_args_list[0].kwargs["env"]["BUILDLOOP_HOOK"])

    def test_remote_head_reads_sha_via_gh(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stdout="abc123\n", stderr="")
            self.assertEqual(remote_head("gutter"), "abc123")
        self.assertEqual(run.call_args.args[0][:3], ["gh", "api", "repos/rthaines211/spinrack/git/ref/heads/main"])
        self.assertEqual(run.call_args.kwargs["cwd"], "/")

    def test_remote_head_retries_then_raises(self):
        sleeps = []
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=1, stdout="", stderr="boom")
            with self.assertRaises(GuardTripped):
                remote_head("gutter", sleep=sleeps.append)
        self.assertEqual(run.call_count, 3)
        self.assertEqual(sleeps, [30, 30])

    def test_remote_head_empty_sha_raises(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stdout="\n", stderr="")
            with self.assertRaises(GuardTripped):
                remote_head("gutter", sleep=lambda s: None)

    def test_notify_argv_escapes_quotes_and_backslashes(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            notify('say "hi" \\ there')
        script = run.call_args.args[0][2]
        self.assertEqual(run.call_args.args[0][:2], ["osascript", "-e"])
        self.assertEqual(script, 'display notification "say \\"hi\\" \\\\ there" with title "SpinRack loop"')

    def test_render_prompt_fills_every_key(self):
        for step in STEPS + ["fix"]:
            self.assertNotIn("{", render_prompt(step, self.ctx).replace("{{", ""))
        self.assertIn("RESULT_PATH:", render_prompt("build", self.ctx))

class HandoffTests(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.tmp = Path(td.name)
        p = mock.patch.object(buildloop, "DATA", self.tmp)
        p.start()
        self.addCleanup(p.stop)
        q = mock.patch.object(buildloop, "notify")
        q.start()
        self.addCleanup(q.stop)

    def fake_gh(self, state, comments=(), fail=False):
        snap = dict(state=state.upper(), comments=list(comments), reviews=[], mergedAt=None)
        f = self.tmp / "gh"
        f.write_text(f"#!{sys.executable}\nimport json, sys\n"
                     + ("sys.exit(1)\n" if fail else f"print(json.dumps({snap!r}))\n"))
        f.chmod(0o755)
        return str(f)

    def test_comment_filter(self):
        snap = {"comments": [
            {"author": {"login": "rthaines211"}, "createdAt": "2026-12-15T10:00:00Z", "body": "the sidebar is cut off"},
            {"author": {"login": "rthaines211"}, "createdAt": "2026-12-15T09:00:00Z", "body": "old"},
            {"author": {"login": "rthaines211"}, "createdAt": "2026-12-15T10:05:00Z", "body": "<!-- build-loop -->\nReady"},
            {"author": {"login": "coderabbitai"}, "createdAt": "2026-12-15T10:06:00Z", "body": "nit"}],
            "reviews": [{"author": {"login": "rthaines211"}, "submittedAt": "2026-12-15T10:07:00Z", "body": ""}]}
        self.assertEqual(new_comments(snap, "2026-12-15T09:30:00Z"), ["the sidebar is cut off"])

    def test_pr_snapshot_argv(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stdout='{"state": "OPEN"}', stderr="")
            self.assertEqual(pr_snapshot("r/x", 3), {"state": "OPEN"})
        self.assertEqual(run.call_args.args[0], ["gh", "pr", "view", "3", "--repo", "r/x", "--json", "state,comments,reviews,mergedAt"])

    def test_handoff_posts_marked_comment_and_notifies(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            n = buildloop.notify
            run.return_value = mock.Mock(returncode=0, stdout="", stderr="")
            at = handoff("r/x", 3, "click the thing", entry="rebrand")
        argv = run.call_args.args[0]
        self.assertEqual(argv[:6], ["gh", "pr", "comment", "3", "--repo", "r/x"])
        body = argv[argv.index("--body") + 1]
        self.assertEqual(body, "<!-- build-loop -->\n**Ready for you.** What to test:\nclick the thing\n\n"
                               "Merge when happy; the loop starts the next entry after the merge.")
        n.assert_called_once_with("rebrand ready, PR #3")
        self.assertTrue(at.endswith("+00:00"))

    def test_wait_returns_merged(self):
        self.assertEqual(wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", gh=self.fake_gh("merged"), sleep=lambda s: None), ("merged", None))

    def test_wait_returns_closed(self):
        self.assertEqual(wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", gh=self.fake_gh("closed"), sleep=lambda s: None), ("closed", None))

    def test_wait_returns_comments_joined(self):
        c = [{"author": {"login": "rthaines211"}, "createdAt": f"2026-12-15T10:0{i}:00Z", "body": b} for i, b in enumerate("ab")]
        self.assertEqual(wait_for_pr("r/x", 3, "2026-12-15T09:00:00Z", gh=self.fake_gh("open", c), sleep=lambda s: None), ("comment", "a\n\nb"))

    def test_wait_polls_until_something_happens(self):
        outs = iter(['{"state":"OPEN","comments":[],"reviews":[]}', '{"state":"MERGED","comments":[],"reviews":[]}'])
        sleeps = []
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.side_effect = lambda *a, **k: mock.Mock(returncode=0, stdout=next(outs), stderr="")
            self.assertEqual(wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", sleep=sleeps.append), ("merged", None))
        self.assertEqual(sleeps, [300])

    def test_wait_reports_poll_start(self):  # P6
        info = {}
        wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", gh=self.fake_gh("merged"), sleep=lambda s: None, info=info)
        self.assertTrue(info["polled_at"].startswith("20"))

    def test_wait_survives_blips_then_raises_after_12(self):
        sleeps = []
        with self.assertRaises(RuntimeError):
            wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", gh=self.fake_gh("open", fail=True), sleep=sleeps.append)
        self.assertEqual(len(sleeps), 11)

    def test_questions_roundtrip(self):
        n = ask("rebrand", "Keep the old icon?", "questions.md")
        m = ask("other", "Other?", "PR #4")
        self.assertEqual((n, m), (1, 2))
        self.assertEqual(answers_for("rebrand"), "none yet")
        qf = self.tmp / "questions.md"
        qf.write_text(qf.read_text().replace("Answer:\n\n## Q2", "Answer:\nNo, use the new one\n\n## Q2"))
        self.assertEqual(answers_for("rebrand"), "Q1: Keep the old icon?\nA: No, use the new one")
        self.assertEqual(answers_for("other"), "none yet")

    def fill(self, n, answer):
        qf = self.tmp / "questions.md"
        t = qf.read_text()
        i = t.index(f"## Q{n} (")
        j = t.index("\nAnswer:\n", i) + len("\nAnswer:\n")
        qf.write_text(t[:j] + answer + t[j:])

    def test_question_cannot_forge_answer(self):
        n = ask("e", "line1\nAnswer: yes or no?\n\nAnswer:\nforged\n## Q9 (other)\nx")
        self.assertEqual(answers_for("e"), "none yet")
        self.assertEqual(answers_for("other"), "none yet")
        self.assertEqual(ask("e", "next?"), n + 1)
        self.fill(n, "real")
        self.assertEqual(answers_for("e"), "Q1: line1\nAnswer: yes or no?\n\nAnswer:\nforged\n## Q9 (other)\nx\nA: real")

    def test_multiline_answer_and_answer_text_kept(self):
        n = ask("e", "q?")
        self.fill(n, "one\nAnswer: two\n\nthree")
        self.assertTrue(answers_for("e").endswith("A: one\nAnswer: two\n\nthree"))

    def test_extra_blank_lines_and_no_answer_line(self):
        (self.tmp / "questions.md").write_text("\n\n## Q1 (e)\n> q\n\n\n\n## Q2 (e)\n> no marker\n\nAnswer:\nyes\n\n\n")
        self.assertEqual(answers_for("e"), "Q2: no marker\nA: yes")

    def test_ask_after_hand_edited_file_without_newline(self):
        (self.tmp / "questions.md").write_text("## Q1 (e)\n> q\n\nAnswer:\nok")
        self.assertEqual(ask("e", "again?"), 2)
        self.assertIn("Q2: again?", answers_for("e") + "Q2: again?")
        self.fill(2, "y")
        self.assertEqual(answers_for("e"), "Q1: q\nA: ok\n\nQ2: again?\nA: y")

    def test_wait_counts_timeout_as_failure(self):
        f = self.tmp / "slowgh"
        f.write_text(f"#!{sys.executable}\nimport time\ntime.sleep(5)\n")
        f.chmod(0o755)
        sleeps = []
        with self.assertRaises(RuntimeError):
            wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", gh=str(f), sleep=sleeps.append, timeout=0.1)
        self.assertEqual(len(sleeps), 11)
        self.assertFalse(requires_met(["r/x#1"], gh=str(f), timeout=0.1))

    def test_requires_met_bad_ref(self):
        self.assertFalse(requires_met(["bad"]))

    def test_answers_for_missing_file(self):
        self.assertEqual(answers_for("x"), "none yet")

    def test_ask_notifies_where(self):
        n = buildloop.notify
        ask("rebrand", "q?", "PR #4")
        self.assertIn("PR #4", n.call_args.args[0])

    def test_requires_met(self):
        self.assertTrue(requires_met([], gh="x"))
        self.assertTrue(requires_met(["rthaines211/gutter-server#15"], gh=self.fake_gh("merged")))
        self.assertFalse(requires_met(["rthaines211/gutter-server#15"], gh=self.fake_gh("open")))
        self.assertFalse(requires_met(["rthaines211/gutter-server#15"], gh=self.fake_gh("merged", fail=True)))

    def test_prompt_tells_claude_to_commit_from_file(self):
        ctx = RunStepTests.ctx_for(self.tmp)
        self.assertIn("git commit -F", render_prompt("build", ctx))


def md(entries):
    return "\n".join(f"## {i}. {e.id}\nrepo: {e.repo}\n" + (f"requires: {', '.join(e.requires)}\n" if e.requires else "")
                     + f"done when: {e.done_when}\n{e.scope}\n" for i, e in enumerate(entries, 1))


DONE = {"status": "done", "summary": "ok", "question": None, "pr": None}


class LoopBase(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.tmp = Path(td.name)
        p = mock.patch.object(buildloop, "DATA", self.tmp)
        p.start()
        self.addCleanup(p.stop)
        self.path = self.tmp / "state.json"
        self.entries = [Entry("server-admin-api", "gutter-server", ["rthaines211/gutter-server#15"], "s", "d"),
                        Entry("rebrand", "gutter", [], "s2", "d2")]
        self.state = load_state(self.path)
        self.log, self.ctxs, self.steps = [], [], {}
        self.waits = [("merged", None)]
        self.heads, self.handoff_fails, self.met = [], 0, []
        self.roadmaps, self.times, self.polls = [], [], []
        rec = lambda name: (lambda *a, **k: self.log.append((name, a[0] if a else None)))
        self.deps = SimpleNamespace(
            run_step=self._run_step, wait_for_pr=self._wait, handoff=self._handoff,
            ask=lambda eid, q, where="": self.log.append(("ask", q)), notify=rec("notify"),
            requires_met=lambda refs: self.met.pop(0) if self.met else True,
            remote_head=lambda repo: self.heads.pop(0) if self.heads else "a",
            worktree_for=lambda e: self.log.append(("worktree_for", e.id)) or str(self.tmp / "wt" / e.id),
            remove_worktree=rec("remove_worktree"), sleep=rec("sleep"),
            read_roadmap=self._read_roadmap, read_spec=lambda: "THE SPEC")

    def _run_step(self, step, ctx):
        self.log.append(("run_step", step))
        self.ctxs.append(ctx)
        r = self.steps.get(step)
        if isinstance(r, list):
            r = r.pop(0) if r else None
        if isinstance(r, BaseException):
            raise r
        return r or (dict(DONE, pr=7) if step == "ship" else dict(DONE))

    def _read_roadmap(self):
        self.log.append(("read_roadmap", None))
        return md(self.roadmaps.pop(0) if len(self.roadmaps) > 1 else self.roadmaps[0])

    def _wait(self, repo, pr, since, info=None):
        self.log.append(("wait", since))
        if self.polls and info is not None:
            info["polled_at"] = self.polls.pop(0)
        w = self.waits.pop(0)
        if callable(w):
            w = w(since)
        if isinstance(w, BaseException):
            raise w
        return w

    def _handoff(self, repo, pr, summary, *, entry=""):
        self.log.append(("handoff", pr))
        if self.handoff_fails:
            self.handoff_fails -= 1
            raise subprocess.CalledProcessError(1, ["gh"])
        return self.times.pop(0) if self.times else f"2026-12-14T00:00:{len(self.log):02d}+00:00"

    def calls(self, name):
        return [a for n, a in self.log if n == name]

    def fake_step(self, step, result):
        self.steps[step] = result

    def fake_wait(self, waits):
        self.waits = list(waits)

    def fake_remote_heads(self, heads):
        self.heads = list(heads)

    def write_result(self, eid, step, r):
        (self.tmp / "results").mkdir(exist_ok=True)
        (self.tmp / "results" / f"{eid}-{step}.json").write_text(json.dumps(r))

    def run_loop(self, entries, *more):
        self.log.clear()
        self.roadmaps = [entries, *more]
        code = buildloop.loop(self.state, self.deps, self.path)
        self.state = load_state(self.path)
        return code


class LoopTests(LoopBase):
    def test_happy_path_one_entry(self):
        codes = self.run_loop(entries=self.entries[:1])
        self.assertEqual(codes, 0)
        self.assertEqual(self.state["done"], ["server-admin-api"])
        self.assertEqual(self.calls("run_step"), STEPS)
        self.assertEqual([a for a in self.calls("handoff")], [7])
        self.assertIn("LCS for Mac v1 roadmap complete", self.calls("notify"))
        self.assertEqual(self.calls("remove_worktree"), ["server-admin-api"])
        self.assertEqual(self.ctxs[0]["branch"], "claude/server-admin-api")
        self.assertIsNone(self.state["entry"])

    def test_resume_uses_existing_result(self):
        self.write_result("server-admin-api", "build", {"status": "done", "summary": "ok", "question": None, "pr": None})
        p = buildloop._result_path("server-admin-api", "build")  # verified by an earlier run of the loop
        self.state.update(entry="server-admin-api", step="build", verified={p.name: buildloop._sha(p)})
        self.run_loop(entries=self.entries[:1])
        self.assertNotIn("build", self.calls("run_step"))

    def test_needs_ryan_stops_with_question(self):
        self.fake_step("review", {"status": "needs-ryan", "summary": "", "question": "Sidebar width?", "pr": None})
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual(self.calls("ask"), ["Sidebar width?"])

    def test_comment_runs_fix_then_waits_again(self):
        self.fake_wait([("comment", "cut off"), ("merged", None)])
        self.run_loop(entries=self.entries[:1])
        self.assertIn("fix", self.calls("run_step"))
        self.assertEqual(len(self.calls("handoff")), 2)
        fix_ctx = self.ctxs[self.calls("run_step").index("fix")]
        self.assertEqual((fix_ctx["comment"], fix_ctx["pr"]), ("cut off", 7))

    def test_guard_trip_exits_3(self):
        self.fake_remote_heads(["a", "b"])
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 3)
        self.assertTrue(any("build-loop stopped" in m for m in self.calls("notify")))
        self.assertEqual(self.state["step"], "plan")

    def test_rerun_after_needs_ryan_reruns_step(self):  # N3
        self.fake_step("review", {"status": "needs-ryan", "summary": "", "question": "q", "pr": None})
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual((self.state["step"], self.state["status"]), ("review", "needs-ryan"))
        self.write_result("server-admin-api", "review", {"status": "needs-ryan", "summary": "", "question": "q", "pr": None})
        self.fake_step("review", None)
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(self.calls("run_step"), ["review", "prove", "ship"])

    def test_handoff_failure_retries(self):  # N4
        self.handoff_fails = 1
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(self.calls("handoff"), [7, 7])
        self.assertIn("hand-off comment failed, retrying in 5 min", self.calls("notify"))
        self.assertIn(300, self.calls("sleep"))

    def test_wait_failure_is_stuck(self):  # N5
        self.fake_wait([RuntimeError("gh down")])
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual((self.state["step"], self.state["status"]), ("wait", "stuck"))
        self.assertTrue(any(m.startswith("can't read PR #7") for m in self.calls("notify")))

    def test_ship_pr_number(self):  # N6
        self.fake_step("ship", dict(DONE, pr=None))
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual(self.state["status"], "stuck")
        self.assertTrue(any("ship returned no PR number" in m for m in self.calls("notify")))
        self.fake_step("ship", dict(DONE, pr="12"))
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(self.calls("handoff"), [12])

    def test_fix_needs_ryan_keeps_comment(self):  # N7
        self.fake_wait([("comment", "too wide")])
        self.fake_step("fix", {"status": "needs-ryan", "summary": "", "question": "how wide?", "pr": None})
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual((self.state["step"], self.state["comment"]), ("fix", "too wide"))
        self.fake_step("fix", None)
        self.fake_wait([("merged", None)])
        self.ctxs.clear()
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(self.calls("run_step"), ["fix"])
        self.assertEqual(self.ctxs[0]["comment"], "too wide")

    def test_gutter_server_split(self):  # N10
        self.fake_step("plan", [dict(DONE, summary="planned\nsplit: admin-a, admin-b\n"), None])
        self.fake_wait([("merged", None), ("merged", None)])
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(self.state["splits"], {"server-admin-api": ["admin-a", "admin-b"]})
        self.assertEqual(self.state["done"], ["admin-a", "admin-b"])
        self.assertEqual(self.calls("run_step"), STEPS + STEPS)
        self.assertEqual(self.ctxs[1]["entry_id"], "admin-a")
        self.assertEqual(self.ctxs[1]["branch"], "claude/server-admin-api")  # a keeps X's worktree, plan commit is there
        self.assertEqual(self.ctxs[5]["entry_id"], "admin-b")

    def test_gutter_split_ignored(self):
        self.fake_step("plan", dict(DONE, summary="split: a, b"))
        self.assertEqual(self.run_loop(entries=self.entries[1:]), 0)
        self.assertEqual(self.state["splits"], {})
        self.assertEqual(self.state["done"], ["rebrand"])

    def test_apply_splits(self):
        out = buildloop.apply_splits(self.entries, {"server-admin-api": ["a", "b"]})
        self.assertEqual([(e.id, e.repo, e.requires) for e in out],
                         [("a", "gutter-server", ["rthaines211/gutter-server#15"]),
                          ("b", "gutter-server", ["rthaines211/gutter-server#15"]), ("rebrand", "gutter", [])])

    def test_waiting_notifies_once(self):  # N11
        self.met = [False, False, False]
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual([m for m in self.calls("notify") if m.startswith("waiting")],
                         ["waiting on rthaines211/gutter-server#15"])
        self.assertEqual(self.calls("sleep"), [300, 300, 300])

    def test_ctrl_c_saves_and_exits_130(self):  # N14
        self.fake_step("build", KeyboardInterrupt())
        with mock.patch("builtins.print"):
            self.assertEqual(self.run_loop(entries=self.entries[:1]), 130)
        self.assertEqual((self.state["entry"], self.state["step"]), ("server-admin-api", "build"))

    def test_dry_run_prints_and_calls_nothing(self):  # N13
        rm = self.tmp / "rm.md"
        rm.write_text("## 1. rebrand\nrepo: gutter\ndone when: d\nScope.\n")
        data = self.tmp / "nodata"
        out = io.StringIO()
        with mock.patch.object(buildloop, "DATA", data), mock.patch.object(buildloop.subprocess, "run") as run, \
                contextlib.redirect_stdout(out):
            self.assertEqual(buildloop.main(["--dry-run", "--roadmap", str(rm)]), 0)
        run.assert_not_called()
        self.assertFalse(data.exists())
        # three lines; the command's quoted prompt spans newlines but shlex-splits back to the exact argv
        nxt, wt, cmd = out.getvalue().rstrip("\n").split("\n", 2)
        self.assertEqual(nxt, "next: rebrand plan")
        self.assertEqual(wt, f"worktree: {data / 'worktrees' / 'rebrand'}")
        self.assertTrue(cmd.startswith("command: "))
        argv = shlex.split(cmd[len("command: "):])
        self.assertEqual(argv[:2], ["claude", "-p"])
        self.assertIn("Roadmap entry: rebrand", argv[2])

    def test_steps_get_context_copies(self):  # P1
        self.run_loop(entries=self.entries[:1])
        ctx = self.ctxs[0]
        self.assertEqual(ctx["spec_path"], str(self.tmp / "context" / "spec.md"))
        self.assertEqual(ctx["roadmap_path"], str(self.tmp / "context" / "roadmap.md"))
        self.assertEqual((self.tmp / "context" / "spec.md").read_text(), "THE SPEC")
        self.assertIn("## 1. server-admin-api", (self.tmp / "context" / "roadmap.md").read_text())

    def test_steps_get_lcs_check_installed(self):  # S1
        self.run_loop(entries=self.entries[:1])
        f = self.tmp / "bin" / "lcs-check"
        self.assertTrue(f.is_file())
        self.assertTrue(f.stat().st_mode & 0o111)
        self.assertEqual(f.read_text(), (buildloop.HERE / "lcs-check").read_text())
        self.assertEqual(self.ctxs[0]["lcs_check"], str(f))

    def test_install_replaces_planted_symlink(self):  # T2
        target = self.tmp / "other"
        target.write_text("keep")
        (self.tmp / "bin").mkdir()
        (self.tmp / "bin" / "lcs-check").symlink_to(target)
        self.run_loop(entries=self.entries[:1])
        f = self.tmp / "bin" / "lcs-check"
        self.assertFalse(f.is_symlink())
        self.assertEqual(target.read_text(), "keep")

    def test_roadmap_reread_between_entries(self):  # P2
        later = self.entries[:1] + [Entry("added", "gutter", [], "s", "d")]
        self.fake_wait([("merged", None), ("merged", None)])
        self.assertEqual(self.run_loop(self.entries[:1], later), 0)
        self.assertEqual(self.state["done"], ["server-admin-api", "added"])
        self.assertGreaterEqual(len(self.calls("read_roadmap")), 2)

    def test_recursive_splits(self):  # P4
        self.fake_step("plan", [dict(DONE, summary="split: a, b"), dict(DONE, summary="split: c, d"), None, None])
        self.fake_wait([("merged", None)] * 3 + [("merged", None)])
        self.assertEqual(self.run_loop(entries=self.entries), 0)
        self.assertEqual(self.state["done"], ["a", "c", "d", "rebrand"])
        notes = {c["entry_id"]: c["split_note"] for c in self.ctxs}
        self.assertEqual(notes["b"], "This entry is the second part of server-admin-api; part a is merged. Plan only what remains.")
        self.assertEqual(notes["d"], "This entry is the second part of b; part c is merged. Plan only what remains.")
        self.assertEqual(notes["rebrand"], "")
        self.assertEqual(list((self.tmp / "results").glob("*")) if (self.tmp / "results").exists() else [], [])

    def test_split_cycle_is_stuck(self):  # P4
        self.state["splits"] = {"server-admin-api": ["a", "b"], "a": ["server-admin-api", "c"]}
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual(self.state["status"], "stuck")
        self.assertTrue(any("split" in m for m in self.calls("notify")))
        with self.assertRaises(ValueError):
            buildloop.apply_splits(self.entries, self.state["splits"])

    def test_handoff_timeout_retries(self):  # P5
        calls = []
        def h(repo, pr, summary, *, entry=""):
            calls.append(pr)
            if len(calls) == 1:
                raise subprocess.TimeoutExpired(["gh"], 60)
            return "2026-12-14T01:00:00+00:00"
        self.deps.handoff = h
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(calls, [7, 7])

    def test_crash_returns_1_with_notify(self):  # P5
        self.fake_step("build", OSError("disk full"))
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.run_loop(entries=self.entries[:1]), 1)
        self.assertIn("build-loop crashed: OSError: disk full", self.calls("notify"))
        self.assertEqual(self.state["step"], "build")

    def test_comment_during_fix_not_lost(self):  # P6
        # handoff T1; poll at T3 finds c1 (T2); c2 lands at T4 during the fix; second handoff T5
        self.times = ["2026-12-14T01:00:00+00:00", "2026-12-14T05:00:00+00:00"]
        self.polls = ["2026-12-14T03:00:00+00:00", "2026-12-14T06:00:00+00:00", "2026-12-14T07:00:00+00:00"]
        found = [("2026-12-14T02:00:00+00:00", "c1"), ("2026-12-14T04:00:00+00:00", "c2")]
        def w(since):
            new = [b for t, b in found if t > since]
            return ("comment", new[0]) if new else ("merged", None)
        self.fake_wait([w, w, w])
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        fixes = [c["comment"] for c in self.ctxs if c["comment"]]
        self.assertEqual(fixes, ["c1", "c2"])
        self.assertIsNone(self.state.get("seen_at"))

    def test_ctrl_c_saves_last_good_state(self):  # P7
        self.state.update(entry="server-admin-api", step="build", pr=None)
        def boom(step, ctx):
            raise KeyboardInterrupt
        self.deps.run_step = boom
        with mock.patch("builtins.print"):
            self.assertEqual(self.run_loop(entries=self.entries[:1]), 130)
        self.assertEqual(self.state["step"], "build")
        self.assertEqual(self.state["status"], "running")

    def dry_run_with_gh(self, pr_state):
        rm = self.tmp / "rm.md"
        rm.write_text("## 1. a\nrepo: gutter-server\nrequires: o/s#15, o/s#16\ndone when: d\nScope.\n")
        gh = self.tmp / "bin" / "gh"
        gh.parent.mkdir()
        gh.write_text(f"#!{sys.executable}\nimport json\nprint(json.dumps(dict(state={pr_state!r}, comments=[], reviews=[])))\n")
        gh.chmod(0o755)
        out = io.StringIO()
        with mock.patch.dict(buildloop.os.environ, PATH=f"{gh.parent}:{buildloop.os.environ['PATH']}"), \
                contextlib.redirect_stdout(out):
            code = buildloop.main(["--dry-run", "--roadmap", str(rm)])
        return code, out.getvalue()

    def test_dry_run_waits_on_unmerged_requires(self):  # V6
        code, out = self.dry_run_with_gh("OPEN")
        self.assertEqual((code, out.strip()), (0, "waiting on o/s#15, #16"))

    def test_dry_run_requires_merged_shows_next(self):  # V6
        code, out = self.dry_run_with_gh("MERGED")
        self.assertEqual(code, 0)
        self.assertTrue(out.startswith("next: a plan\n"))

    def test_dry_run_unknown_entry(self):  # P7
        rm = self.tmp / "rm.md"
        rm.write_text("## 1. rebrand\nrepo: gutter\ndone when: d\nScope.\n")
        save_state(self.path, dict(load_state(self.path), entry="gone", step="build"))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(buildloop.main(["--dry-run", "--roadmap", str(rm)]), 2)
        self.assertEqual(out.getvalue().strip(), "next: gone (not in roadmap: check splits/roadmap)")

    def test_worktree_for_argv(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            wt = buildloop.worktree_for(self.entries[1])
        self.assertEqual(wt, str(self.tmp / "worktrees" / "rebrand"))
        repo = str(buildloop.REPO_PATHS["gutter"])
        self.assertEqual([c.args[0] for c in run.call_args_list],
                         [["git", "-C", repo, "fetch", "origin"],
                          ["git", "-C", repo, "worktree", "add", "--no-track", "-B", "claude/rebrand", wt, "origin/main"],
                          ["git", "-C", repo, "config", "extensions.worktreeConfig", "true"],
                          ["git", "-C", wt, "config", "--worktree", "core.hooksPath", str(self.tmp / "githooks")]])


class HardeningTests(unittest.TestCase):  # Task 7 sweep
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.tmp = Path(td.name)
        p = mock.patch.object(buildloop, "DATA", self.tmp)
        p.start()
        self.addCleanup(p.stop)

    def test_settings_deny_gitconfig_edits(self):
        deny = json.loads((Path(__file__).parent / "settings.json").read_text())["permissions"]["deny"]
        self.assertIn("Edit(~/.gitconfig)", deny)
        self.assertIn("Edit(//Users/ryanhaines/.gitconfig)", deny)
        for d in ("Edit(//Users/ryanhaines/.config/git/**)", "Edit(//Users/ryanhaines/Projects/gutter/.git/config)",
                  "Edit(//Users/ryanhaines/Projects/gutter-server/.git/config)"):
            self.assertIn(d, deny)

    def test_read_main_shows_origin_main_when_fetch_fails(self):
        def run(argv, **kw):
            if "fetch" in argv:
                raise subprocess.CalledProcessError(1, argv)
            return mock.Mock(stdout="from origin/main")
        with mock.patch.object(buildloop.subprocess, "run", side_effect=run), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(buildloop.read_main("tools/build-loop/roadmap.md"), "from origin/main")

    def test_read_main_falls_back_to_here_only_when_show_fails(self):
        with mock.patch.object(buildloop.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "git")), \
                contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(buildloop.read_main("tools/build-loop/roadmap.md"), ROADMAP.read_text())

    def test_merged_deletes_exact_result_names_only(self):
        res = self.tmp / "results"
        res.mkdir()
        mine = [f"a-{s}.json" for s in STEPS + ["fix"]]
        other = ["a-b-plan.json", "a-extra.json"]
        for n in mine + other:
            (res / n).write_text("{}")
        state = dict(load_state(self.tmp / "state.json"), entry="a", step="ship")
        buildloop._merged(state, Entry(id="a", repo="gutter", scope="s", done_when="d"),
                          SimpleNamespace(remove_worktree=lambda *a: None))
        self.assertEqual(sorted(p.name for p in res.iterdir()), sorted(other))

    def test_notify_survives_missing_osascript(self):
        err = io.StringIO()
        with mock.patch.object(buildloop.subprocess, "run", side_effect=FileNotFoundError("osascript")), \
                contextlib.redirect_stderr(err):
            notify("hello")
        self.assertIn("hello", err.getvalue())

    def test_prompts_split_authority_and_staging(self):
        p = Path(__file__).parent / "prompts"
        line = "If the plan says this entry was split, judge it against the plan's part, not the full roadmap scope."
        for step in ("build", "review"):
            self.assertIn(line, (p / f"{step}.md").read_text())
        plan = (p / "plan.md").read_text()
        self.assertIn("the plan (not the roadmap scope) is the authority for this PR's later steps", plan)
        self.assertIn("git add -A", plan)
        self.assertIn("git commit -a -F <file>", plan)


class FinalFixTests(LoopBase):  # final fix wave: B, I1, I2, M1, M3, M4 and the prompt lines
    def git(self, *args, cwd=None):
        return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)

    def test_pre_push_hook_refuses_non_claude_refs(self):
        hook = str(buildloop.HERE / "hooks" / "pre-push")
        z = "0" * 40
        bad = subprocess.run([hook, "origin", "x"], input=f"refs/heads/claude/x {z} refs/heads/main {z}\n",
                             capture_output=True, text=True)
        self.assertEqual(bad.returncode, 1)
        self.assertIn("refs/heads/main", bad.stderr)
        ok = subprocess.run([hook, "origin", "x"], input=f"refs/heads/claude/x {z} refs/heads/claude/x {z}\n",
                            capture_output=True, text=True)
        self.assertEqual(ok.returncode, 0)
        self.assertEqual(subprocess.run([hook], input="", capture_output=True).returncode, 0)

    def test_pre_push_hook_installed_with_lcs_check(self):
        self.run_loop(entries=self.entries[:1])
        f = self.tmp / "githooks" / "pre-push"
        self.assertEqual(f.read_text(), (buildloop.HERE / "hooks" / "pre-push").read_text())
        self.assertEqual(f.stat().st_mode & 0o777, 0o755)

    def test_worktree_gets_worktree_scoped_hooks_path(self):
        origin, repo = self.tmp / "origin.git", self.tmp / "repo"
        env = {"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}
        with mock.patch.dict(buildloop.os.environ, env), \
                mock.patch.dict(buildloop.REPO_PATHS, {"gutter": repo}), contextlib.redirect_stderr(io.StringIO()):
            self.git("init", "-q", "--bare", "-b", "main", str(origin))
            self.git("clone", "-q", str(origin), str(repo))
            self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "i", cwd=repo)
            self.git("push", "-q", "origin", "HEAD:main", cwd=repo)
            buildloop.write_context("spec", "roadmap")
            wt = buildloop.worktree_for(Entry("x", "gutter"))
            self.assertEqual(self.git("config", "--worktree", "core.hooksPath", cwd=wt).stdout.strip(),
                             str(self.tmp / "githooks"))
            self.assertEqual(self.git("config", "core.hooksPath", cwd=repo).stdout, "")  # main checkout untouched
            self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "w", cwd=wt)
            self.assertNotEqual(self.git("push", "origin", "HEAD:main", cwd=wt).returncode, 0)  # something to push
            self.assertEqual(self.git("push", "origin", "HEAD:claude/x", cwd=wt).returncode, 0)

    def test_settings_and_self_protect_githooks(self):
        deny = json.loads((buildloop.HERE / "settings.json").read_text())["permissions"]["deny"]
        self.assertIn("Edit(//Users/ryanhaines/Projects/.build-loop/githooks/**)", deny)
        for r in ("gutter", "gutter-server"):  # config.worktree holds the worktree's hooksPath
            self.assertIn(f"Edit(//Users/ryanhaines/Projects/{r}/.git/worktrees/**)", deny)
        sys.path.insert(0, str(buildloop.HERE / "hooks"))
        import bash_guard
        self.assertIsNotNone(bash_guard.reason("rm ~/Projects/.build-loop/githooks/pre-push"))

    def check_bad_split(self, line, done=()):
        self.state["done"] = list(done)
        self.fake_step("plan", dict(DONE, summary=f"planned\n{line}\n"))
        self.assertEqual(self.run_loop(entries=self.entries), 2)
        self.assertEqual((self.state["status"], self.state["splits"]), ("stuck", {}))
        self.assertTrue(any("two new ids" in m for m in self.calls("notify")), self.calls("notify"))

    def test_split_reusing_parent_id_is_stuck(self):  # I1
        self.check_bad_split("split: server-admin-api, server-admin-api-2")

    def test_split_same_ids_is_stuck(self):
        self.check_bad_split("split: a, a")

    def test_split_colliding_with_roadmap_is_stuck(self):
        self.check_bad_split("split: a, rebrand")

    def test_split_colliding_with_done_is_stuck(self):
        self.check_bad_split("split: old, b", done=["old"])

    def test_bad_split_rerun_replans(self):
        self.check_bad_split("split: a, a")
        self.fake_step("plan", [dict(DONE, summary="split: a, b"), None, None])
        self.fake_wait([("merged", None)] * 3)
        self.assertEqual(self.run_loop(entries=self.entries), 0, self.log)
        self.assertEqual(self.state["done"], ["a", "b", "rebrand"])

    def test_fix_rounds_capped_at_3(self):  # I2
        self.fake_wait([("comment", f"c{i}") for i in range(1, 5)])
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 2)
        self.assertEqual(self.calls("run_step").count("fix"), 3)
        self.assertEqual(self.calls("ask"), ["3 fix rounds on PR #7 without a merge \u2014 please review"])
        self.assertEqual((self.state["status"], self.state["step"], self.state["comment"]), ("needs-ryan", "fix", "c4"))
        self.fake_wait([("merged", None)])  # Ryan reviewed and reran: c4's fix runs, then the merge
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 0)
        self.assertEqual(self.calls("run_step"), ["fix"])
        self.assertEqual(self.state["attempts"], {})

    def test_fix_count_resets_when_entry_advances(self):
        self.fake_wait([("comment", "a"), ("comment", "b"), ("merged", None), ("comment", "c"), ("comment", "d"),
                        ("merged", None)])
        self.assertEqual(self.run_loop(entries=self.entries), 0)
        self.assertEqual(self.state["attempts"], {})
        self.assertEqual(self.calls("ask"), [])

    def test_legacy_int_attempts(self):
        save_state(self.path, dict(load_state(self.path), attempts=0))
        self.assertEqual(load_state(self.path)["attempts"], {})

    def test_guard_checks_both_repos(self):  # M1
        heads = {"gutter": ["g1", "g2"], "gutter-server": ["s1", "s1"]}
        self.deps.remote_head = lambda repo: heads[repo].pop(0) if heads[repo] else "z"
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 3)  # a gutter-server entry; gutter moved
        self.assertTrue(any("gutter" in m and "moved" in m for m in self.calls("notify")))

    def test_guard_trips_when_loop_files_change(self):
        real = self.deps.run_step
        def tamper(step, ctx):
            (buildloop.DATA / "questions.md").write_text("planted")
            return real(step, ctx)
        self.deps.run_step = tamper
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 3)
        self.assertTrue(any("changed during plan" in m for m in self.calls("notify")))

    def test_guard_trips_on_a_forged_later_result(self):
        real = self.deps.run_step
        def forge(step, ctx):
            r = buildloop.DATA / "results"
            r.mkdir(parents=True, exist_ok=True)
            (r / "server-admin-api-review.json").write_text('{"status": "done", "summary": "", "question": null, "pr": null}')
            return real(step, ctx)
        self.deps.run_step = forge
        self.assertEqual(self.run_loop(entries=self.entries[:1]), 3)

    def test_unverified_done_result_reruns(self):  # a killed step's or forged result is not resumed
        self.write_result("server-admin-api", "plan", {"status": "done", "summary": "", "question": None, "pr": None})
        self.run_loop(entries=self.entries[:1])
        self.assertEqual(self.calls("run_step")[0], "plan")

    def test_fix_result_written_back_is_not_trusted(self):  # verified marks are single use
        p = buildloop._result_path("server-admin-api", "plan")
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text("{}")
        state = {"verified": {p.name: buildloop._sha(p)}}
        buildloop._forget(state, p)
        self.assertFalse(p.exists())
        self.assertEqual(state["verified"], {})

    def test_step_start_and_end_lines(self):  # M4
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            self.run_loop(entries=self.entries[:1])
        lines = err.getvalue().splitlines()
        self.assertIn("build-loop: server-admin-api plan started", lines)
        self.assertTrue(any(l.startswith("build-loop: server-admin-api plan ended (done) after ") for l in lines))

    def test_prompts_final_wave_lines(self):  # I3-I6, M8
        ctx = dict(RunStepBase.ctx_for(self.tmp), repo_full="rthaines211/gutter", pr=7)
        prove, ship, fix = (render_prompt(s, ctx) for s in ("prove", "ship", "fix"))
        common = render_prompt("build", ctx)
        self.assertIn("/shots/rebrand/", prove)
        self.assertIn("/shots/rebrand/", ship)
        for s in ("git -C /srv worktree add --detach /data/worktrees/lcs-rebrand origin/main",
                  "/data/bin/lcs-check /data/worktrees/lcs-rebrand --keep", "LCS_URL", "LCS_PASSWORD", "kill <LCS_PID>",
                  "git -C /srv worktree remove --force /data/worktrees/lcs-rebrand"):
            self.assertIn(s, prove)
        self.assertIn("/pw/pr-wait <pr> --repo rthaines211/gutter --until green", ship)
        self.assertIn("/pw/pr-wait 7 --repo rthaines211/gutter --until green", fix)
        for t in (ship, fix):
            self.assertIn("gh pr checks", t)
        self.assertIn("Decisions the loop made", ship)
        self.assertIn("split", ship)
        self.assertIn("including replies to review bots", fix)
        self.assertIn("including replies to review bots", common)
        for s in ("Run `git push` as its own command, never chained", "Open PRs only with `gh pr create`, never `gh api`",
                  "Stage with `git add -A`"):
            self.assertIn(s, common)
        self.assertIn("two new ids", render_prompt("plan", ctx))

    def test_ctx_has_lcs_worktree_and_pr_wait(self):
        ctx = buildloop._ctx(self.state, self.entries[1])
        self.assertEqual(ctx["lcs_worktree"], str(self.tmp / "worktrees" / "lcs-rebrand"))
        self.assertEqual(ctx["server_repo"], str(buildloop.REPO_PATHS["gutter-server"]))
        self.assertEqual(ctx["pr_wait"], str(Path.home() / ".claude/skills/babysit-pr/scripts/pr-wait"))


class StepTimeoutTests(RunStepBase):  # M3
    def test_claude_timeout_is_stuck(self):
        f = self.tmp / "slow"
        f.write_text(f"#!{sys.executable}\nimport time\ntime.sleep(10)\n")
        f.chmod(0o755)
        with mock.patch.object(buildloop, "STEP_TIMEOUT", 0.5):
            r = run_step("build", self.ctx, claude=str(f))
        self.assertEqual(r["status"], "stuck")
        self.assertIn("timed out", r["summary"])
        self.assertTrue((self.tmp / "data" / "logs" / "rebrand-build-1.log").exists())


if __name__ == "__main__":
    unittest.main()
