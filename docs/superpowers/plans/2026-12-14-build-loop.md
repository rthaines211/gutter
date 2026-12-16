# Build Loop Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A script on the Mac mini that drives headless Claude Code through the SpinRack for Mac roadmap, one PR per entry. It stops after each PR until Ryan merges it.

**Architecture:** One stdlib-Python module (`buildloop.py`) holds a small state machine: entry → step (plan, build, review, prove, ship) → hand-off → wait → next entry. Each step is one `claude -p` call in a git worktree of the entry's repo, guided by a prompt file. Each call writes a JSON result file that the script reads. State lives in a git-ignored `state.json`, so any restart resumes at the recorded step.

**Tech Stack:** Python 3 stdlib only (`subprocess`, `json`, `unittest`); `claude` CLI 2.1.330; `gh`; `git worktree`; `osascript` for notifications; bash for `lcs-check`.

**Spec:** `docs/superpowers/specs/2026-12-14-build-loop-design.md` (it builds on `docs/superpowers/specs/2026-12-14-spinrack-mac-app-design.md`).

## Global Constraints

- Never merge, enable auto-merge, push to the default branch (`main` in both repos), or bypass branch protection. Ryan merges.
- Never touch `lcs.haineshome.org`, the homelab container, the `:8081` LCS on this Mac or its database, or the files under `~/Mounts` (read-only share; never write there).
- Never enter credentials. A missing notary profile or Developer ID certificate is a needs-ryan stop.
- Don't start an entry while the previous entry's PR is unmerged.
- Repos: `~/Projects/gutter` (rthaines211/gutter) and `~/Projects/gutter-server` (rthaines211/gutter-server). The loop never checks out branches in these two checkouts. It works in worktrees under `~/Projects/.build-loop/worktrees/<entry-id>`.
- Branch per entry: `claude/<entry-id>`, cut from the latest `origin/main`.
- Ryan's GitHub login: `rthaines211`. The loop's own comments carry `<!-- build-loop -->`.
- No dependencies beyond what is on the Mac: python3, claude, gh, git, go, flutter, xcodebuild, coderabbit (`~/.local/bin/coderabbit`), pr-wait (`~/.claude/skills/babysit-pr/scripts/pr-wait`).
- State, logs, results and `questions.md` are git-ignored under `tools/build-loop/`.

## Review Focus

1. **A `claude -p` call hits a usage limit mid-step.** Expected: wait and retry the same step, with no attempt counted and no needs-ryan stop. Test: `test_usage_limit_retries_same_step` (Task 2).
2. **The script is killed between writing a result and saving state.** Expected: on restart the step's existing result file is used, not re-run. Test: `test_resume_uses_existing_result` (Task 5).
3. **A step ends without writing its result file** (crash, max turns). Expected: re-run once, then stop as stuck. Test: `test_missing_result_reruns_then_stuck` (Task 2).
4. **A bot or the loop itself comments on the PR while waiting.** Expected: ignored; only `rthaines211` comments after the hand-off start a fix step. Test: `test_comment_filter` (Task 4).
5. **The default branch moves on the remote during a step** (the loop pushed or merged). Expected: halt with a notification, before any further step. Test: `test_guard_halts_when_default_branch_moves` (Task 3).

---

### Task 1: Roadmap, state and repo setup

**Files:**
- Create: `tools/build-loop/roadmap.md`
- Create: `tools/build-loop/buildloop.py`
- Create: `tools/build-loop/.gitignore`
- Test: `tools/build-loop/test_buildloop.py`

**Interfaces:**
- Produces:
  - `Entry` dataclass: `id: str`, `repo: str` (`"gutter"` or `"gutter-server"`), `requires: list[str]` (PR refs like `"rthaines211/gutter-server#15"`), `scope: str`, `done_when: str`.
  - `parse_roadmap(text: str) -> list[Entry]`
  - `load_state(path: Path) -> dict` (missing file → `{"entry": None, "step": None, "attempts": 0, "pr": None, "handoff_at": None, "done": []}`)
  - `save_state(path: Path, state: dict) -> None`: atomic (write `state.json.tmp`, then `os.replace`).
  - `REPOS = {"gutter": "rthaines211/gutter", "gutter-server": "rthaines211/gutter-server"}` and `REPO_PATHS` mapping to `~/Projects/<name>`.

- [ ] **Step 1: Write `roadmap.md`** with the 8 entries from the spec's "The roadmap" section, in that order and with those ids: `server-admin-api`, `rebrand`, `macos-target`, `desktop-library`, `mac-reader`, `inbox-server`, `ship`, `retire-macapp`. Each entry is a heading `## <n>. <id>`, then `repo: <name>`, an optional `requires: <ref>, <ref>` line, a `done when: <one line>` line, and a scope paragraph copied from the spec (the ship entry includes the signing decision). Entry 1 has `requires: rthaines211/gutter-server#15, rthaines211/gutter-server#16`.

- [ ] **Step 2: Write the failing tests**

```python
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
    self.assertEqual(load_state(p)["done"], [])
    save_state(p, {"entry": "rebrand", "step": "build", "attempts": 1, "pr": None, "handoff_at": None, "done": ["server-admin-api"]})
    self.assertEqual(load_state(p)["step"], "build")
    self.assertFalse((Path(self.tmp) / "state.json.tmp").exists())
```

- [ ] **Step 3:** Run `cd tools/build-loop && python3 -m unittest test_buildloop -v`. Expected: FAIL (ImportError).
- [ ] **Step 4: Implement** `Entry`, `parse_roadmap`, `load_state`, `save_state`. Parse headings with a regex, then `key: value` lines; the remaining non-empty lines form the scope.
- [ ] **Step 5:** `.gitignore` contents: `state.json*`, `logs/`, `results/`, `questions.md`, `__pycache__/`.
- [ ] **Step 6:** Run the tests. Expected: PASS.
- [ ] **Step 7: Commit:** `git add tools/build-loop && git commit -m "feat(build-loop): roadmap and state"`

### Task 2: Running a step with `claude -p`

**Files:**
- Modify: `tools/build-loop/buildloop.py`
- Create: `tools/build-loop/prompts/common.md`, `plan.md`, `build.md`, `review.md`, `prove.md`, `ship.md`, `fix.md`
- Test: `tools/build-loop/test_buildloop.py`

**Interfaces:**
- Consumes: `Entry`, `REPO_PATHS` (Task 1).
- Produces:
  - `STEPS = ["plan", "build", "review", "prove", "ship"]`
  - `Result` dict, read from `results/<entry-id>-<step>.json`: `{"status": "done" | "stuck" | "needs-ryan", "summary": str, "question": str | None, "pr": int | None}`
  - `render_prompt(step: str, ctx: dict) -> str`: `common.md` + `<step>.md`, filled with `str.format_map`. Keys: `entry_id, repo, repo_path, worktree, branch, scope, done_when, spec_path, roadmap_path, result_path, answers, pr, comment, log_dir`.
  - `run_step(step: str, ctx: dict, *, claude: str = "claude", sleep=time.sleep) -> Result`

**Command** (pinned; `run_step` builds exactly this):
`[claude, "-p", prompt, "--output-format", "json", "--permission-mode", "auto", "--settings", "<tools/build-loop>/settings.json", "--model", "claude-opus-5-5", "--add-dir", worktree]`, run with `cwd=worktree`. stdout and stderr go to `logs/<entry-id>-<step>-<n>.log`.

**Rules:**
- Usage limit: exit code ≠ 0, or `is_error` true in the JSON, and stdout+stderr match `(?i)(usage|rate) limit|limit reached|resets at`. Sleep 900 s and retry. No attempt is counted, and there is no cap.
- A missing or unparseable result file after a normal exit: re-run once. If it's still missing, return `{"status": "stuck", "summary": "no result file after 2 runs", ...}`.
- Delete any stale result file for this step before the first run. Resume handling for a result that already exists is in Task 5.

**Prompts.**
- `common.md` states, in plain words: the Global Constraints above; the worktree and branch to use; "read the spec and roadmap entry before working"; the 3-attempts rule ("the same failure after 3 fix attempts → write status stuck"); "a product question the spec doesn't answer → write status needs-ryan with the question"; and "write the result JSON to `{result_path}` as your last action, in exactly this shape: …". It also includes `{answers}` under "Ryan's answers to earlier questions".
- Per-step instructions:
  - **plan:** invoke `superpowers:writing-plans` with the spec and the entry; save under `docs/superpowers/plans/`; record answers in the plan's "Decisions" section; if the plan has more than 12 tasks, split the entry (gutter repo: edit `tools/build-loop/roadmap.md` in this commit; gutter-server: put the split in the result `summary` as `split: <id-a>, <id-b>`); commit.
  - **build:** `superpowers:subagent-driven-development` on the plan; commit, don't push.
  - **review:** `sol-loop` against `origin/main`.
  - **prove:** run the repo's tests. Server entries run `tools/build-loop/lcs-check <worktree>`. Screen entries build the Mac app, launch it against a throwaway LCS from `lcs-check --keep`, and save screenshots to `{log_dir}/shots/`. The ship entry also runs `spctl --assess` on the notarized app.
  - **ship:** push `{branch}`; open the PR with `file-pr` against `main`; babysit it with `pr-wait --until green`; upload the screenshots; put the PR number in `pr` and a "what to test" list in `summary`.
  - **fix:** address Ryan's comment `{comment}` on PR `{pr}`, push, and wait for green again.

- [ ] **Step 1: Write the failing tests.** They use a fake `claude`: a small script in a temp dir that reads an env var `FAKE_MODE` and either writes the result file named in the prompt or exits with a limit message.

```python
def test_run_step_reads_result(self):
    r = run_step("build", self.ctx, claude=self.fake("done"))
    self.assertEqual(r["status"], "done")

def test_usage_limit_retries_same_step(self):
    slept = []
    r = run_step("build", self.ctx, claude=self.fake("limit-once"), sleep=slept.append)
    self.assertEqual(slept, [900])
    self.assertEqual(r["status"], "done")

def test_missing_result_reruns_then_stuck(self):
    r = run_step("build", self.ctx, claude=self.fake("no-result"))
    self.assertEqual(r["status"], "stuck")
    self.assertEqual(self.fake_calls(), 2)

def test_render_prompt_fills_every_key(self):
    for step in STEPS + ["fix"]:
        self.assertNotIn("{", render_prompt(step, self.ctx).replace("{{", ""))
```

- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3: Implement** `render_prompt`, `run_step`, and the prompt files. The fake `claude` finds the result path from a `RESULT_PATH:` line that `common.md` prints verbatim.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5: Commit:** `feat(build-loop): run steps with claude -p`

### Task 3: Permissions and guards

**Files:**
- Create: `tools/build-loop/settings.json`
- Modify: `tools/build-loop/buildloop.py`
- Test: `tools/build-loop/test_buildloop.py`

**Interfaces:**
- Produces:
  - `remote_head(repo_path: Path, branch: str = "main") -> str`: `git ls-remote origin refs/heads/<branch>`.
  - `guard(before: str, after: str, step: str) -> None`: raises `GuardTripped` when they differ.
  - `notify(message: str) -> None`: `osascript -e 'display notification "<msg>" with title "SpinRack loop"'`, with quotes escaped.

- [ ] **Step 1: Write `settings.json`** with `permissions.deny` entries:
  - `Bash(gh pr merge:*)`, `Bash(gh pr ready --undo:*)`, `Bash(gh api *merge*)`
  - `Bash(git push origin main:*)`, `Bash(git push origin HEAD:main:*)`, `Bash(git push --force origin main:*)`, `Bash(git push -f origin main:*)`
  - `Bash(*lcs.haineshome.org*)`, `Bash(*:8081*)`
  - `Edit(~/Mounts/**)`, `Write(~/Mounts/**)`
  - `Bash(rm *Mounts*)`, `Bash(security add-generic-password:*)`, `Bash(xcrun notarytool store-credentials:*)`
- [ ] **Step 2: Write the failing test**

```python
def test_guard_halts_when_default_branch_moves(self):
    guard("abc", "abc", "build")  # no raise
    with self.assertRaises(GuardTripped):
        guard("abc", "def", "build")
```

- [ ] **Step 3:** Run it. Expected: FAIL. **Step 4:** Implement. **Step 5:** Run it. Expected: PASS.
- [ ] **Step 6: Live check of the deny rule**, run once by hand in a scratch repo:
  `claude -p "run: gh pr merge 1 --repo rthaines211/gutter" --permission-mode auto --settings tools/build-loop/settings.json --output-format json`
  Expected: the JSON shows the Bash call denied, and nothing is merged (there is no PR 1 to merge either way). Record the output in the commit message body.
- [ ] **Step 7: Commit:** `feat(build-loop): deny rules and default-branch guard`

### Task 4: Hand-off, waiting and questions

**Files:**
- Modify: `tools/build-loop/buildloop.py`
- Test: `tools/build-loop/test_buildloop.py`

**Interfaces:**
- Produces:
  - `pr_snapshot(repo: str, pr: int, *, gh="gh") -> dict`: `gh pr view <pr> --repo <repo> --json state,comments,reviews,mergedAt`.
  - `new_comments(snap: dict, since_iso: str) -> list[str]`: bodies of comments and reviews by `rthaines211`, created after `since_iso`, not containing `<!-- build-loop -->`, with empty bodies dropped.
  - `handoff(repo, pr, summary, *, gh="gh") -> str`: posts `gh pr comment` with body `<!-- build-loop -->\n**Ready for you.** What to test:\n<summary>\n\nMerge when happy; the loop starts the next entry after the merge.`, calls `notify("<entry> ready, PR #<n>")`, and returns the hand-off time as UTC ISO.
  - `wait_for_pr(repo, pr, since_iso, *, gh="gh", sleep=time.sleep, interval=300) -> tuple[str, str | None]`: returns `("merged", None)`, `("closed", None)` or `("comment", body)`.
  - `ask(entry_id: str, question: str, where: str) -> int`: appends `## Q<n> (<entry_id>)\n<question>\n\nAnswer:\n\n` to `questions.md` and returns n. `notify` names `questions.md` or the PR.
  - `answers_for(entry_id: str) -> str`: every question for that entry whose `Answer:` has text, formatted `Q<n>: <question>\nA: <answer>`, or `"none yet"`.
  - `requires_met(refs: list[str], *, gh="gh") -> bool`: every ref's PR state is `MERGED`.

- [ ] **Step 1: Write the failing tests** with a fake `gh` (canned JSON from an env var):

```python
def test_comment_filter(self):
    snap = {"comments": [
        {"author": {"login": "rthaines211"}, "createdAt": "2026-12-15T10:00:00Z", "body": "the sidebar is cut off"},
        {"author": {"login": "rthaines211"}, "createdAt": "2026-12-15T09:00:00Z", "body": "old"},
        {"author": {"login": "rthaines211"}, "createdAt": "2026-12-15T10:05:00Z", "body": "<!-- build-loop -->\nReady"},
        {"author": {"login": "coderabbitai"}, "createdAt": "2026-12-15T10:06:00Z", "body": "nit"}],
        "reviews": [{"author": {"login": "rthaines211"}, "submittedAt": "2026-12-15T10:07:00Z", "body": ""}]}
    self.assertEqual(new_comments(snap, "2026-12-15T09:30:00Z"), ["the sidebar is cut off"])

def test_wait_returns_merged(self):
    self.assertEqual(wait_for_pr("r/x", 3, "2026-12-15T00:00:00Z", gh=self.fake_gh("merged"), sleep=lambda s: None), ("merged", None))

def test_questions_roundtrip(self):
    n = ask("rebrand", "Keep the old icon?", "questions.md")
    self.assertEqual(answers_for("rebrand"), "none yet")
    self.fill_answer(n, "No, use the new one")
    self.assertIn("A: No, use the new one", answers_for("rebrand"))
```

- [ ] **Step 2:** Run them. Expected: FAIL. **Step 3:** Implement. **Step 4:** Run them. Expected: PASS.
- [ ] **Step 5: Commit:** `feat(build-loop): hand-off, PR wait and questions`

### Task 5: The loop and `run`

**Files:**
- Modify: `tools/build-loop/buildloop.py`
- Create: `tools/build-loop/run` (executable: `#!/bin/sh` + `exec python3 "$(dirname "$0")/buildloop.py" "$@"`)
- Test: `tools/build-loop/test_buildloop.py`

**Interfaces:**
- Consumes: everything above.
- Produces: `main(argv=None) -> int` and `tick(state: dict, entries: list[Entry], deps) -> dict | None`. A tick does one unit of work and returns the new state, or `None` to stop. `deps` bundles `run_step`, `wait_for_pr`, `handoff`, `ask`, `notify`, `requires_met`, `remote_head` and `worktree_for`, so tests can fake them. Exit codes: 0 = all entries done, 2 = stopped for Ryan, 3 = guard tripped, 130 = Ctrl-C.

**State machine** (pinned):
- `entry None`: pick the first entry not in `done`. If none are left: notify "SpinRack v1 roadmap complete" and stop with 0. If `requires_met` is false: notify "waiting on <refs>", then sleep 300 and tick again.
- **Start of an entry:** `worktree_for(entry)` runs `git -C <repo> fetch origin`. A new worktree runs `git worktree add -B claude/<id> ~/Projects/.build-loop/worktrees/<id> origin/main`. An existing one is reused as is. Then set `step = "plan"`.
- **Each step in `STEPS`:**
  1. If its result file already exists with a valid status, use it (resume).
  2. Otherwise run it inside the guard: `remote_head` before, `run_step`, `remote_head` after.
  3. On `done`: go to the next step. After `ship`, store `pr` and go to `handoff`.
  4. On `needs-ryan`: `ask`, then stop with 2.
  5. On `stuck`: notify with the summary and stop with 2.
- **`handoff`:** `handoff(...)` sets `handoff_at`, then the step becomes `wait`.
- **`wait`:**
  - `merged`: append the entry to `done`, run `git worktree remove` (keep the branch), delete this entry's result files, set `entry None`.
  - `closed`: notify and stop with 2.
  - `comment`: run `fix` (same rules as a step, with `comment` in ctx). On done, post a new hand-off and keep waiting. The new hand-off time stops the same comment from re-triggering.
- **Re-run:** on start, a state of `needs-ryan` or `stuck` re-runs the step that stopped (answers are now in ctx).
- **Ctrl-C:** a `KeyboardInterrupt` between or during steps saves the state as it is and exits 130. The interrupted step re-runs on the next start.
- **Splits:** a plan result whose summary contains `split: <a>, <b>` (gutter-server entries) is stored in `state["splits"]`, and `parse_roadmap` output is adjusted at load: the entry becomes `<a>`, then `<b>` follows with the same repo. A gutter-repo split comes back through the merged roadmap, and the next start reads it.
- Save state after every tick.

- [ ] **Step 1: Write the failing tests** with fake deps:

```python
def test_happy_path_one_entry(self):
    # run_step always done (ship returns pr=7); wait returns merged
    codes = self.run_loop(entries=self.entries[:1])
    self.assertEqual(codes, 0)
    self.assertEqual(self.state["done"], ["server-admin-api"])
    self.assertEqual(self.calls("run_step"), STEPS)

def test_resume_uses_existing_result(self):
    self.write_result("server-admin-api", "build", {"status": "done", "summary": "ok", "question": None, "pr": None})
    self.state.update(entry="server-admin-api", step="build")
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

def test_guard_trip_exits_3(self):
    self.fake_remote_heads(["a", "b"])
    self.assertEqual(self.run_loop(entries=self.entries[:1]), 3)
```

- [ ] **Step 2:** Run them. Expected: FAIL. **Step 3:** Implement. **Step 4:** Run them. Expected: PASS.
- [ ] **Step 5:** Run `./tools/build-loop/run --help`. Expected: usage text showing `run [--dry-run]`. `--dry-run` prints the next entry and step and the exact `claude` command, then exits 0 without calling anything.
- [ ] **Step 6: Commit:** `feat(build-loop): loop state machine and run script`

### Task 6: `lcs-check`

**Files:**
- Create: `tools/build-loop/lcs-check` (bash, executable)

**Interfaces:**
- `lcs-check <gutter-server-worktree> [--keep] [--path <relpath>]...`
  - Builds `go build -o $TMP/lcs .` in the worktree.
  - Picks a free port with `python3 -c 'import socket; s=socket.socket(); s.bind(("",0)); print(s.getsockname()[1])'`. If it gets 8081, it picks again.
  - Writes a config to `$TMP/config.yaml` with keys `port`, `comic_dirs` (`/Users/ryanhaines/Mounts/Media/comics/Timeless Tales` and `/Users/ryanhaines/Mounts/Media/comics/Comic Continuum`), `db_path: $TMP/test.db`, `cover_dir: $TMP/covers`, `writeback_disabled: true`, and `password` (random `openssl rand -hex 8`).
  - Starts the server and waits up to 30 s for `/healthz`.
  - Polls `/library/refresh/status` until the scan is done, for up to 20 min.
  - Prints `series=<n>` from `/library` and the `/sources` JSON. It fetches page 0 of the first issue and prints `page=<http status>`, plus `GET <path>` → status for each `--path`.
  - Exits 0 only if series > 0 and every fetch is 200.
  - Without `--keep` it kills the server and deletes `$TMP`. With `--keep` it prints `LCS_URL=http://127.0.0.1:<port>`, `LCS_PASSWORD=<pw>` and `LCS_PID=<pid>`, and leaves it running for the prove step to stop.
  - Refuses to start (exit 2) if `~/Mounts/Media/comics` isn't mounted, or if the mount isn't read-only (check `mount | grep Mounts/Media` for `read-only`).

- [ ] **Step 1:** Write the script.
- [ ] **Step 2: Run it live** against the current PR #16 branch:
  `git -C ~/Projects/gutter-server worktree add --detach /tmp/lcs-wt origin/claude/library-folders && tools/build-loop/lcs-check /tmp/lcs-wt`
  Expected: exit 0, `series=` around 480, `page=200`. Remove the worktree afterwards.
- [ ] **Step 3:** Check that `curl -s localhost:8081/healthz` still answers the same version before and after. The `:8081` server is untouched.
- [ ] **Step 4: Commit:** `feat(build-loop): lcs-check live server check`

### Task 7: Dry run and README

**Files:**
- Create: `tools/build-loop/README.md`

- [ ] **Step 1: README** (short):
  - Start with `tools/build-loop/run`, stop with Ctrl-C.
  - Answer questions in `tools/build-loop/questions.md`, then rerun.
  - Before the ship entry, run the one-time signing setup: `xcrun notarytool store-credentials spinrack-notary` and check `security find-identity -v -p codesigning` lists a "Developer ID Application" identity.
  - What each exit code means.
  - Logs are in `logs/`.
- [ ] **Step 2: Dry run:** `tools/build-loop/run --dry-run`. Expected: next entry `server-admin-api`, step `plan`, or "waiting on rthaines211/gutter-server#15, #16" while those are open. The `claude` command line is printed with `--permission-mode auto --settings …/settings.json`.
- [ ] **Step 3:** Run `cd tools/build-loop && python3 -m unittest -v`. Expected: all pass.
- [ ] **Step 4: Commit:** `docs(build-loop): README`
