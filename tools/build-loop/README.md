# build-loop

Drives headless `claude -p` through `roadmap.md`, one entry and one step at a time
(plan, build, review, prove, ship), and opens one PR per entry for you to merge.

## Start and stop

From `~/Projects/gutter` on main, after this branch merges. Keep `~/Projects/gutter` on an up-to-date main;
the loop reads prompts and the hook from there.

```sh
tools/build-loop/run            # run until done or until it needs you
tools/build-loop/run --dry-run  # show the next entry, step and the exact claude command; changes nothing
```

Ctrl-C stops it and saves the state. Run it again to resume.

## Where its files are

Everything the loop writes at runtime lives in `~/Projects/.build-loop/`, not in `tools/build-loop/`:

- `state.json`: current entry, step, PR, and the `done` list
- `questions.md`: questions waiting for you
- `results/`: each step's result file
- `logs/`: step logs and screenshots
- `worktrees/`: one worktree per entry, on branch `claude/<entry-id>`
- `context/`: the spec and roadmap copies the agent reads
- `bin/`: the installed `lcs-check`
- `githooks/`: the installed `pre-push` hook

## When it stops for you

Open `~/Projects/.build-loop/questions.md`, write your answer under the question's `Answer:` line, and rerun.

## Feedback on a PR

Leave it as a PR comment or a review summary. Inline-only review comments don't wake the loop.
Merging the PR moves the loop on to the next entry. Closing the PR stops it, and the entry stays stuck:
rerunning halts again until you skip it (see Abandoning).

## Abandoning or skipping an entry

Stop the loop, then either:

- delete the entry from `roadmap.md` on main, or
- add its id to `done` in `state.json` and set `entry` and `step` to `null`.

## Exit codes

| Code | Meaning |
|------|---------|
| 0    | roadmap done |
| 1    | crashed (the state is saved) |
| 2    | stopped for you (a question, a stuck step, a closed PR) |
| 3    | the guard tripped: main moved in either repo during a step, or GitHub was unreadable. If you merged something yourself during a step, just rerun |
| 130  | Ctrl-C |

## One-time signing setup

Before the ship entry, run:

```sh
xcrun notarytool store-credentials spinrack-notary
security find-identity -v -p codesigning   # must list a "Developer ID Application" identity
```

The loop never enters credentials. If either is missing, the ship entry stops for you.

## Safety

The bash hook (`hooks/bash_guard.py`) and the deny list in `settings.json` stop an agent's mistakes and
injected instructions. They are not a sandbox. The real backstops are:

- the after-step guard: if main moved during a step, the loop stops with exit 3;
- a `pre-push` hook in `~/Projects/.build-loop/githooks/`, set as `core.hooksPath` for loop worktrees only,
  that refuses any push to a ref outside `refs/heads/claude/`;
- branch protection on `main` in rthaines211/gutter and rthaines211/gutter-server. This is recommended;
  turn it on yourself in GitHub settings.

Commit messages are written with `git commit -F file`, and commands avoid the word "push", because the hook
refuses any other command that mentions it.

## lcs-check

`lcs-check` runs a throwaway server on a random port, never :8081, against the read-only share. The share
must be mounted read-only at `~/Mounts/Media`. Mount it on the Mac mini (it asks for the SMB password):

```sh
mount_smbfs -o rdonly //ryanhaines@homelab.local/Media ~/Mounts/Media
```

It refuses to start otherwise. The throwaway server listens on all interfaces, behind a random password.
