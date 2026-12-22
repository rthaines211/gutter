# Build loop: a script that takes SpinRack for Mac to v1

## Intent

Ryan wants SpinRack for Mac built end to end (`2026-12-14-spinrack-mac-app-design.md`) without driving each plan by hand. A script on the Mac mini runs Claude Code headless, one plan at a time, and stops after each plan so he can test and merge it. It repeats the process that produced gutter-server PR #16: write the plan, build it with subagents, review it, open a PR, get CI green.

## Goals

- Reach the Mac spec's v1, phases 0 to 3: a notarized Developer ID download of SpinRack for Mac with the LCS server built in.
- Ryan's only job is to test and merge each PR, and answer the questions the loop can't settle.
- Survive stops, crashes and usage-limit pauses: restart the script and it picks up at the same step.

## Non-goals

- v1.x and v2 from the Mac spec (Mac App Store build, organize and writeback flows, remote servers).
- Running anywhere but this Mac mini. Running unattended for days without Ryan.
- A UI for the loop. Terminal output, the PR and a Mac notification are enough.

## Anti-goals

- **Never merge**, enable auto-merge, push to `main`, or bypass branch protection. Ryan merges.
- **Never touch the homelab:** `lcs.haineshome.org`, the homelab container, the `:8081` LCS on this Mac, or the Media share's files (the share is mounted read-only; keep it that way).
- Never enter credentials: Apple ID, notarization passwords, signing secrets. Those are stop points.
- Don't start the next plan on top of an unmerged one.

## Approaches

| Approach | Trade-off | Outcome |
|---|---|---|
| **A. Script driving headless Claude Code (`claude -p`)** | Uses Ryan's existing login and his CLAUDE.md, skills, hooks and permissions. Subject to subscription usage limits. | **Picked by Ryan** |
| B. Claude Agent SDK script | Typed results, per-run cost, hooks in code. Needs Console credentials (none on this Mac) and is billed per token on top of the subscription. | Not picked |
| C. Raw Messages API loop | Would rebuild file editing, shell, git and tests. | Ruled out |
| D. Anthropic-hosted agents | Cloud sandbox: no Xcode, signing or SMB share. | Ruled out |

Ryan's other decision: **the loop stops at the end of every plan**. It opens a PR and waits for him to merge before starting the next plan.

## The roadmap

`tools/build-loop/roadmap.md` lists the plans in order. Each entry has an id, the repo, a one-paragraph scope taken from the Mac spec, and a done condition. The loop writes the detailed plan for an entry only after the previous entry's PR has merged, so it plans against the real code.

1. **server-admin-api** (gutter-server): JSON endpoints for the admin actions, keeping the mutual-exclusion guards; an SSE event stream for scan, match, organize and writeback; logs and activity as JSON. Also the spec's remaining server rows, each where it fits best: page manifest, thumbnails, device registry, issue search.
2. **rebrand** (gutter): spec phase 0.
3. **macos-target** (gutter, with gutter-server's helper build): spec phase 2. A `macos/` Flutter target; the Swift runner hosts the server supervisor, folder bookmarks and the menu bar item; the Go helper is bundled. This replaces `gutter-server/macapp`.
4. **desktop-library** (gutter): desktop breakpoint and sidebar, Mac menus and shortcuts, first run, Home, Series, Series detail.
5. **mac-reader** (gutter): reader on the Mac, with spreads, RTL, scrubber and guided view.
6. **inbox-server** (gutter): Inbox for matching, Server area, ⌘K.
7. **ship** (gutter): Developer ID signing, notarization, and Sparkle updates with a signed appcast built by Woodpecker (the Mac spec's decision). Ryan's decision: before this entry starts, he saves a notary profile in the keychain once (`xcrun notarytool store-credentials`) and confirms the Developer ID certificate is installed. The loop then signs, notarizes and staples the build itself, and proves it with `spctl --assess` and a launch on this Mac. The entry is done when the PR holds the release scripts, the Sparkle setup and a notarized build that passes those checks. If the profile or certificate is missing, that's a needs-ryan stop.
8. **retire-macapp** (gutter-server): remove `macapp/` once SpinRack for Mac replaces it, with the README and docs pointing to SpinRack. *Claude's call:* retire it rather than keep a server-only app, because the spec has SpinRack's menu bar item and supervisor take over its whole job. Its own entry, so each entry stays one PR in one repo.

Already done, in gutter-server PR #16 (library folders): multiple roots, folder recursion, per-source online and writable flags (`GET /sources`), and the `/healthz` version and capabilities lines. Entry 1 owes the rest of the spec's server table. The loop treats #15 and #16 as having to merge before entry 1 starts.

If, while writing an entry's plan, the loop finds that the entry is too big for one PR (say, more than about 12 tasks), it splits it in two in the roadmap and says so in the PR.

## One step of the loop

For the current roadmap entry, the script runs these as separate `claude -p` calls, each in its own fresh context, in the repo the entry names:

1. **Plan:** `superpowers:writing-plans` with the Mac spec and the roadmap entry. Save the plan under `docs/superpowers/plans/` and commit it on branch `claude/<entry-id>`, cut from the latest default branch.
2. **Build:** `superpowers:subagent-driven-development` on that plan. It commits on the branch and doesn't push.
3. **Review:** the `sol-loop` skill (CodeRabbit CLI plus a fresh Claude reviewer, up to 3 rounds).
4. **Prove:**
   - Run the repo's tests.
   - For screen entries, build the Mac app, launch it against a throwaway LCS (its own port, a temp database, the share read-only, writeback off) and take screenshots of the screens the plan touched.
   - For server entries, run the throwaway-LCS live check.
   - *Claude's call:* the live check is a committed script, `tools/build-loop/lcs-check`, that the first loop plan writes. It builds the current gutter-server branch and scans the read-only Media share (`~/Mounts/Media/comics`) into a temp database on a spare port, with writeback off. Then it runs the requests the plan names (series count, `/sources`, a page fetch) and shuts down. It never uses a copy of the homelab database: the share is the real library, read-only.
5. **Ship:** push, open the PR with `file-pr`, and babysit CI until it's green (`babysit-pr`). Upload the screenshots to the PR.
6. **Hand off:** post a short PR comment covering what to test and anything the loop decided on its own. Send a Mac notification ("SpinRack loop: <entry> ready, PR #N"). Then wait.
7. **Wait:** check the PR with `gh` every few minutes.
   - **Merged:** mark the entry done and go to the next one.
   - **Closed without merging:** stop and notify Ryan.
   - **New comment from Ryan:** run a `claude -p` fix step on the comment, push, and go back to waiting.

Each call gets a short prompt naming the step, the entry, the paths, and the stop rules below. It writes a result file (`status: done | stuck | needs-ryan`, plus a summary) that the script reads to decide what to do next. The script never parses free text.

## Stop points (needs-ryan)

The loop notifies Ryan and waits, without guessing, when:

- A step needs credentials or an Apple account action that isn't already set up on this Mac: notarization, signing settings, App Store Connect.
- The same failure happens after 3 fix attempts in a step.
- The spec doesn't answer a product question and the answer would change what gets built. The question goes in the PR (or a notification before a PR exists).
- A PR is closed without merging, or the base branch has changed under it in a way a rebase can't fix.

The script resumes when Ryan runs it again, or, for a PR, when he replies on it.

*Claude's call, how answers get back:* every question goes in `tools/build-loop/questions.md` (git-ignored) as a numbered entry, and the notification points at it, or at the PR when there is one. Ryan writes his answer under the question and runs the loop again. Before each step the script passes every answered question for the current entry into the step prompt. When an answer settles a product question, the next plan step records it in that plan's "Decisions" section, so later steps see it in the repo.

*Claude's call, whose comments count:* comments and reviews by `rthaines211` posted after the hand-off comment. The loop's own comments carry a `<!-- build-loop -->` marker and are skipped. So are bot comments (CodeRabbit, CI).

## State and running

- *Claude's call:* the roadmap's tracked copy changes only in gutter-repo plan commits, as part of that entry's PR. Done marks and splits for gutter-server entries go in `state.json`, which the script reads alongside the roadmap.
- `tools/build-loop/state.json` records the current entry, step, branch, PR number, attempt count and the last result. The script writes it after every step. Restarting resumes at the recorded step. A step interrupted halfway is re-run; steps must be safe to re-run (commits are on the branch; a re-run continues from the branch and the plan's ledger).
- A usage-limit error from `claude -p` is not a failure: wait until the limit resets, then retry the same step.
- Logs: one log file per step under `tools/build-loop/logs/`. State and logs are git-ignored.
- Ryan starts it from a Terminal tab with `tools/build-loop/run`. Ctrl-C stops it cleanly between steps.
- Permissions: the headless calls run in a mode that doesn't stop to ask about edits and commands in these two repos, with deny rules for the anti-goals (`gh pr merge`, pushes to `main`, writes under `~/Mounts`, anything touching `lcs.haineshome.org`). The script checks the anti-goals itself after each step too: no merge, no push to the default branch.

## Constraints

- It runs on this Mac mini: macOS, Xcode, the signing team, the `claude` CLI (2.1.330), `gh`, `coderabbit` at `~/.local/bin/coderabbit`, Go, Flutter.
- Two repos: `~/Projects/gutter` (Flutter app, where the loop lives) and `~/Projects/gutter-server` (Go server). One entry works in one repo, except macos-target, which also builds the helper from gutter-server.
- The `:8081` LCS and its database stay untouched. Throwaway servers use other ports and temp databases.

## Left to the builder

- The script language: whatever is simplest to keep reliable (a shell or Python script is fine). There are no extra dependencies beyond what's on the Mac.
- The exact `claude -p` flags and how each step's result file is written.
- The wait interval and the notification command.
- How screenshots are taken and uploaded to a PR.
- Wording of the step prompts, within the rules above.

<!-- flow-decisions:start -->
## Decisions

| Who | Stage | Decision | Why | Confirmed |
|---|---|---|---|---|
| You | Brainstorm | The build loop stops at the end of each plan: opens a PR, Ryan tests and merges, then it starts the next plan | Ryan wants to test and merge each plan himself before the next one builds on it | ✓ |
| You | Brainstorm | The build loop is a local script driving headless Claude Code (`claude -p`) on this Mac, not the Agent SDK or the raw API | Uses the existing Claude login with no extra billing, and reuses the same skills and process that produced PR #16 | ✓ |
| Claude | Brainstorm | Retire gutter-server/macapp as its own final roadmap entry; Sparkle and appcast go in a separate ship entry | SpinRack's supervisor and menu bar item replace macapp's whole job, and separate entries keep one PR in one repo per entry | pending |
| You | Brainstorm | The loop signs, notarizes and staples the v1 build itself, using a notary profile and Developer ID certificate Ryan sets up once in the keychain | Ryan wants a notarized, installable download from the loop, not just a script he runs | ✓ |
| You | Plan | Execute the build-loop plan subagent-driven | Ryan picked it; per-task review covers the merge-refusal and resume logic | ✓ |
| Claude | Build · Task 5 | After a gutter-server split, entry a keeps X's worktree and branch claude/X (stored in state); b gets a fresh claude/b | The plan commit lives on claude/X; a fresh claude/a from origin/main would lose it | pending |
| Claude | Build · Task 5 | A guard trip deletes that step's result file, so the step re-runs on the next start instead of resuming | A step that ran while main moved must not be trusted on resume | pending |
| Claude | Build · Task 7 | Item 6: no exact duplicate existed; dropped the near-duplicate 'rm -rf ~/Mounts/Media/x' (same path as the kept ~/mounts case test) and added an exact-duplicate guard test | The Mounts rule lowercases, so both cases exercised the same branch | pending |
| Claude | Review · Final fix wave | Fix-round cap: on the 4th comment after 3 fixes, stop needs-ryan with the comment kept; a rerun resets the count and fixes that comment | A rerun means Ryan reviewed; losing the pending comment or halting forever would both be wrong | pending |
| Claude | Review · Final fix wave | Bad gutter-server split ids halt as stuck (notification text is the question); a rerun re-runs plan | Nothing is saved, so the existing stuck-rerun path already recovers without hand-editing state.json | pending |
<!-- flow-decisions:end -->
