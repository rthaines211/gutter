import json
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path

import buildloop
from buildloop import GuardTripped, guard, remote_head, notify, parse_roadmap, load_state, save_state, run_step, render_prompt, STEPS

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
        self.ctx = dict(entry_id="rebrand", repo="gutter", repo_path="/r", worktree=str(self.tmp / "wt"), repo_full="rthaines211/gutter",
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


if __name__ == "__main__":
    unittest.main()
