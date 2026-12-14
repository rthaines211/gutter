import json
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path

import buildloop
from buildloop import GuardTripped, guard, remote_head, notify, parse_roadmap, load_state, save_state, run_step, render_prompt, STEPS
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


class RunStepTests(unittest.TestCase):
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
                    comment=None, log_dir="")

    def fake(self, mode):
        f = self.tmp / "claude"
        f.write_text(FAKE.format(py=sys.executable, mode=mode, counter=str(self.counter)))
        f.chmod(0o755)
        return str(f)

    def fake_calls(self):
        return len(self.counter.read_text()) if self.counter.exists() else 0

    def test_run_step_reads_result(self):
        r = run_step("build", self.ctx, claude=self.fake("done"))
        self.assertEqual(r["status"], "done")
        self.assertTrue((self.tmp / "data" / "logs" / "rebrand-build-1.log").exists())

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
                         [str(self.tmp / "wt"), str(self.tmp / "data" / "results"), str(self.tmp / "data" / "logs")])
        self.assertIn("bash_guard.py", run.call_args_list[0].kwargs["env"]["BUILDLOOP_HOOK"])

    def test_remote_head_reads_sha_via_gh(self):
        with mock.patch.object(buildloop.subprocess, "run") as run:
            run.return_value = mock.Mock(returncode=0, stdout="abc123\n", stderr="")
            self.assertEqual(remote_head("gutter"), "abc123")
        self.assertEqual(run.call_args.args[0][:3], ["gh", "api", "repos/rthaines211/gutter/git/ref/heads/main"])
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


if __name__ == "__main__":
    unittest.main()
