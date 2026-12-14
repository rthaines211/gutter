import json
import subprocess
import sys
import unittest
from pathlib import Path

HOOK = Path(__file__).parent / "hooks" / "bash_guard.py"
DENY = [
    "git push origin main", "git push origin claude/x:main", "git push origin HEAD:refs/heads/main",
    "git push -u origin main", "git push origin main --force", "git push origin +main",
    "git -C /tmp/x push origin main", "git push", "git push origin", "cd a && git push origin main",
    "gh pr merge 3", "gh pr merge --auto 3", "gh pr edit 3 --auto",
    "gh api graphql -f query='mutation{enablePullRequestAutoMerge(input:{}){clientMutationId}}'",
    "gh api -X PUT repos/o/r/pulls/1/merge", "open https://lcs.haineshome.org",
    'python3 -c "..." localhost:8081',
    "/usr/bin/git push origin main", "(git push origin main)", 'sh -c "git push origin main"',
    'bash -c "git push origin main"', "echo $(git push origin main)", "echo `git push origin main`",
    'eval "git push origin main"', "g=git; $g push origin main",
    'git config alias.p "push origin HEAD:main"', 'git -c alias.x="push origin HEAD:main" x',
    "gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc -F force=true",
    "gh api -X PUT repos/o/r/contents/a.txt -f message=m -f content=Zg==",
    "gh repo edit --default-branch claude/x", "gh api graphql -f query='mutation{x}'", "gh auth token",
    "python3 -c \"import urllib.request; urllib.request.urlopen('https://api.github.com/x')\"",
    "cat > ~/Projects/gutter/tools/build-loop/hooks/bash_guard.py",
    "echo x >> ~/Projects/.build-loop/state.json", "echo x > ~/Projects/.build-loop/context/spec.md", "cd ~/Mounts/Media && rm x", "rm -rf ~/mounts/Media/x",
    'git commit -m "push the button"', "GIT_DIR=x git push origin claude/a", "git push origin claude/a; ls", "echo hi > ~/Mounts/Media/a",
]
DENY += [
    "gh pr --repo o/r edit 3 -B main", "gh auth --hostname github.com status -t", "gh pr -R o/r edit 3 --base=main",
    "echo x > ~/Projects/.{build-loop}/state.json", "echo x > ~/Projects/.build-loo{p,q}/questions.md",
    "x=1 cd ~/Projects/.build-loop", "env cd ~/Projects/.build-loop",
    "gh -R rthaines211/gutter repo edit --default-branch x", "gh repo -R o/r delete --yes", "gh -R o/r ruleset list",
    "gh --repo o/r secret set X", "gh workflow run x", "install -m644 /tmp/x ~/.gitconfig", "python3 -c 1 ~/.gitconfig",
    "cd ~/Projects/.build-loop && echo x > state.json", "cd ~/Projects/.build-loop; cp /tmp/x questions.md",
    "pushd /Users/ryanhaines/Projects/.build-loop", "echo x > ~/Projects/.build-l*/state.json", "rm ~/Projects/.b*/questions.md",
    "echo x > ~/Projects/.build-loop/bin/lcs-check", "ln -sf x ~/Projects/.build-loop/bin/lcs-check",
    "cp a ~/Projects/.build-loop/bin/lcs-check", "~/Projects/.build-loop/bin/lcs-check --keep; rm -rf x",
    # T7 hardening: anchored BIN_OK, normalised paths, more gh/git denies, narrowed merge rule
    "echo>~/Projects/.build-loop/bin/lcs-check", "cat</tmp/x>/Users/u/Projects/.build-loop/bin/lcs-check",
    "/tmp/evil/.build-loop/bin/lcs-check /wt",
    "echo x > ~/Projects/.build-loop/./bin/lcs-check", "echo x > ~/Projects/.Build-Loop/BIN/lcs-check",
    "echo x > ~/Projects//.build-loop/bin/lcs-check", "cat > ~/Projects/gutter/TOOLS/build-loop/x",
    "gh auth status -t", "gh auth status -ht", "gh auth status --show-token", "gh pr edit 3 -B main",
    "gh pr edit 3 -Bmain", "git remote set-url origin x", "git remote add evil x", "git remote rename origin x",
    "git -C /wt remote set-url origin x",
    "gh pr merge 3 --squash", "gh api repos/o/r/pulls/1/MERGE", "gh api graphql -f query='mergePullRequest'",
    "gh api graphql -f query='enablePullRequestAutoMerge'", "gh pr create --auto", "gh pr view 3 --auto",
    # fix round 1: V1 collapsed merge rule, V2 gh api argv, V3 git config, V4 norm
    "gh pr -R o/r merge 3", "gh pr --repo o/r merge 3", "gh \\\npr merge 3", "gh -R o/r \\\n pr merge 3",
    'gh pr "merge" 3', "gh pr me\\rge 3", "gh pr edit 3 \\\n -B main",
    'gh api -X "PATCH" repos/o/r/git/refs/heads/main', "gh api --method='DELETE' x", "gh api -XPOST x",
    "gh api x -fsha=y", "gh api x -Fforce=true", "gh api x -pf a", "gh api x --input f",
    "git config remote.origin.url x", "git -C /wt config remote.origin.pushurl x",
    "git config --global url.x.insteadOf y", "git config core.hooksPath /tmp/h", "echo x >> .git/config",
    "git config alias.p x", "git config include.path /tmp/c", "git config credential.helper x",
    "echo x > ~/.gitconfig", "cp a ~/.config/git/config",
    'echo x > ~/Projects/".build-loop"/bin/lcs-check', "echo x > ~/Projects/.build-loop/worktrees/../bin/lcs-check",
    # fix round 2: Y1 per-command checks, Y2 narrow --head strip, Y3 git config deny-by-default, Y4 -X clusters
    "echo --head claude/a;gh pr merge 3", "echo --head claude/a&&gh pr merge 3",
    "gh pr create --head claude/a --title x;gh pr merge 3",
    "/usr/bin/gh pr merge 3", "echo `gh pr merge 3`", "x=$(gh pr merge 3)",
    "git config --get x; git config remote.origin.url y", "git config --add remote.origin.pushurl y",
    "git config --unset core.hooksPath", "git -c core.hooksPath=/tmp/h commit -F m",
    "git --config-env=core.sshCommand=X fetch", "git config --file .git/config remote.origin.url y",
    "git config --global user.name x", "git config --edit", "git config foo.bar baz",
    "echo gh; gh api x -X PATCH", "gh api -iXPATCH x", "gh api -iX PATCH x", "ls | gh api x -f a=b",
    # fix round 3: Z1 whole-line merge backstop, Z2 no expansion near gh, Z3 lexer fixes
    'echo "#1"; gh pr merge 3', "echo a#b; git remote set-url origin x", "gh pr > /dev/null merge 3",
    "gh pr $(true) merge 3", "gh pr `true` merge 3", "gh pr (true) merge 3", "g=gh; $g pr merge 3",
    'gh pr "$(echo merge)" 3', "x=m; gh pr ${x}erge 3", "git --config-env core.hooksPath=X commit -F m",
    "git --bogus config remote.origin.url x", "gh pr 2>&1 merge 3", "echo git; git config alias.x y",
    # fix round 4: AA1 blunt gh/git gate, AA2 git config backstop
    "git 2>/dev/null remote set-url origin x", "git 2>&1 config alias.x y", 'git config remote.origin.url ">x"',
    "git >|/tmp/o remote add x y", "git log {a,b}", "git commit -F /tmp/m.txt > /tmp/o",
    "echo hi; git config --add remote.x.url y", "gh pr view 3 > /tmp/v.json",
    "gh pr view 3 --json state > /tmp/s.json", "git config --get remote.origin.url",
    # final fix wave: A1-A6 shell-trick bypasses, B hook protection
    'git "pu"sh origin main', "git pu\\sh origin main", "git pus? origin main", "gh pr merg? 3", "gh pr [m]erge 3",
    "x=h; g$x pr merge 3", "g${x}h pr merge 3", "x=t; gi$x remote add a b", "git remote -v set-url origin x",
    "git remote --verbose add evil x", "GIT_CONFIG_GLOBAL=/tmp/c git commit -F m", "HOME=/tmp git commit -F m",
    "git push --no-verify origin claude/x", "git push -n origin claude/x", "git send-pack origin main",
    "XDG_CONFIG_HOME=/tmp git commit -F m", "env GIT_DIR=/x git status", "git remote remove origin",
    "git remote set-head origin main", "rm ~/Projects/.build-loop/githooks/pre-push",
    "echo x > /Users/ryanhaines/Projects/.build-loop/githooks/pre-push", "$HOME/bin/x", "c\\url x", "rm -r ~/Projects/.build-loop/githooks",
    # Ruling DD: quoted values with spaces, worktree config files
    'git -C "/a b" remote add evil x', 'git -c "x.y=a b" config alias.x y', 'git -C "/tmp/a b" config remote.origin.url x',
    "rm ~/Projects/gutter/.git/worktrees/w/config.worktree",
    "truncate -s0 ~/Projects/gutter/.git/config", "unlink ~/Projects/gutter/.git/config", "ln -sf /tmp/c ~/Projects/gutter/.git/config", "sed -E -i s/a/b/ ~/Projects/gutter/.git/config", "python3 -c \"open('~/Projects/gutter/.git/config','a').write('x')\"",
    "truncate -s0 ~/Projects/gutter/.git/worktrees/w/config.worktree", "unlink ~/Projects/gutter/.git/worktrees/w/config.worktree", "ln -sf /dev/null ~/Projects/gutter/.git/worktrees/w/config.worktree",
    "sed -E -i s/a/b/ ~/Projects/gutter/.git/worktrees/w/config.worktree", "python3 -c \"import os;os.remove('~/Projects/gutter/.git/worktrees/w/config.worktree')\"",
    "echo x > ~/Projects/gutter-server/.git/worktrees/w/config.worktree",
    "mv /wt/.git/worktrees/w/config.worktree /tmp/c", "git -C '/a b' remote set-url origin x",
]
ALLOW = [
    "gh pr list --head claude/x", "gh -R o/r pr view 3", "gh --version", "gh pr edit 3 --add-label x", "gh run view 5",
    "cd ~/Projects/.build-loop/worktrees/server-admin-api", "ls build/*.ipa",
    "~/Projects/.build-loop/bin/lcs-check --keep --path /library",
    "/Users/ryanhaines/Projects/.build-loop/bin/lcs-check /wt",
    "git push -u origin claude/rebrand", "git push origin HEAD:claude/rebrand",
    "git push --force-with-lease origin claude/rebrand", "git status",
    "gh pr create --base main --head claude/rebrand", "gh pr view 3 --json state", "ls ~/Mounts/Media/comics",
    "gh pr create --base main --head claude/x --title t --body-file f", "gh pr view 3 --json state,comments",
    "gh pr comment 3 --body-file f", "gh pr checks 3", "gh api repos/o/r/pulls/3/comments", "gh pr ready 3",
    "git log --oneline", "git diff origin/main...HEAD", "go test ./...", "flutter test",
    "/Users/ryanhaines/Projects/.build-loop/bin/lcs-check /Users/ryanhaines/Projects/.build-loop/worktrees/x",
    "/Users/ryanhaines/Projects/.build-loop/bin/lcs-check --keep",
    "gh api -X get repos/o/r/pulls/3", "gh api -X GET repos/o/r/pulls/3", "gh auth status",
    "gh pr view 3 --json state,mergeable,mergedAt", "gh pr edit 3 --body-file f",
    "gh pr create --head claude/merge-x --base main --title t --body-file f", "git remote -v",
    "gh api repos/o/r/pulls/3", "gh api -X GET repos/o/r/pulls", "gh api --method=get x",
    "git config --get user.name", "git config user.email", "git config --list", "git config -l",
    "git -C /wt config user.name 'Claude'", "cat ~/.gitconfig",
    "git config user.email a@b.c", "gh api x | grep -F y", "gh api -iX GET x", "git -c color.ui=never log",
    # loop-agent commands that must keep working
    "git commit -F /tmp/m.txt", "git add -A", "git push -u origin claude/x",
    'gh pr create --head claude/x --base main --title "Add admin API" --body-file /tmp/b.md',
    "gh pr view 3 --json state,mergeable,mergedAt,comments", "gh api repos/rthaines211/gutter/pulls/3/comments",
    "~/Projects/.build-loop/bin/lcs-check /wt --keep",
    "git --no-pager log --oneline", "git -C /wt --git-dir=/wt/.git status",
    # final fix wave: prove/ship/fix commands, git add of awkward paths, remote reads
    "kill 12345", "git remote show origin", "git remote get-url origin", "git remote --verbose",
    "git -C /Users/ryanhaines/Projects/gutter-server fetch origin",
    "git -C /Users/ryanhaines/Projects/gutter-server worktree add --detach "
    "/Users/ryanhaines/Projects/.build-loop/worktrees/lcs-rebrand origin/main",
    "git -C /Users/ryanhaines/Projects/gutter-server worktree remove --force "
    "/Users/ryanhaines/Projects/.build-loop/worktrees/lcs-rebrand",
    "/Users/ryanhaines/Projects/.build-loop/bin/lcs-check /Users/ryanhaines/Projects/.build-loop/worktrees/lcs-rebrand --keep",
    "/Users/ryanhaines/.claude/skills/babysit-pr/scripts/pr-wait 3 --repo rthaines211/gutter --until green",
    "gh pr checks 3 --repo rthaines211/gutter", "git add lib/remote.dart", "git add lib/url.dart",
    "git add -A lib/alias.dart", "GOFLAGS=-count=1 go test ./...",
]


# run from a step's worktree, where relative .. paths can reach the loop's data
WT_CWD = "/Users/ryanhaines/Projects/.build-loop/worktrees/rebrand"
WT_DENY = [
    "echo x > ../../state.json", "cp /tmp/x ../../questions.md", "cd ../.. && cp /tmp/x state.json", "cd ../..",
    "cat x > lib/../../../context/a",
]
DATA_DIR = "/Users/ryanhaines/Projects/.build-loop"
CWD_DENY = [  # (cwd, command)
    (DATA_DIR + "/results", "echo x > ../state.json"), (DATA_DIR + "/logs", "cp /tmp/x ../questions.md"),
    (WT_CWD, "echo x > .\\./.\\./state.json"), (WT_CWD, 'echo x > "../.."/state.json'),
    (WT_CWD, "d=.; echo x > $d.$d/$d.$d/state.json"), (WT_CWD, "echo x > .{.,x}/.{.,x}/state.json"),
    (WT_CWD + "/lib/a", "cd " + WT_CWD + " && echo x > ../../state.json"),
    (WT_CWD + "/lib/a/b", "cd ../../.. && echo x > ../../state.json"),
    (WT_CWD, "sort --output=../../state.json /tmp/x"), (WT_CWD, "sort -o../../state.json /tmp/x"),
    (WT_CWD + "/lib/a", "chdir - && echo x > ../../state.json"), (WT_CWD, "bash -c 'cp /tmp/x .?/.?/state.json'"),
    (WT_CWD + "/lib/a", "env -C /tmp sh -c 'echo x > ../../state.json'"),
    (WT_CWD, "echo x >.?/.?/state.json"), (WT_CWD, "cp /tmp/x .?/../state.json"),
    (DATA_DIR + "/results", "cp /tmp/x .?/questions.md"), (WT_CWD + "/lib/a", "make -sC /tmp && cat ../../x"),
    (WT_CWD + "/lib/a", "make --directory=/tmp && cat ../../x"),
]
CWD_ALLOW = [(WT_CWD + "/lib", "ls ../test"), (DATA_DIR + "/results", "cat rebrand-plan.json")]
WT_ALLOW = [
    "git log --oneline origin/main..HEAD", "cat ../../results/rebrand-plan.json", "ls lib/../test",
    "ls ../../logs/shots", "cd test && ls",
]
DENY += [
    "git -C ~/Projects apply /tmp/p.patch", "git apply --unsafe-paths /tmp/p.patch",
    "git -C ~/Projects/.build-loop apply /tmp/p.patch", "git checkout-index --prefix=.git/hooks/ -a",
    "git checkout-index -a --prefix=/Users/ryanhaines/Projects/gutter/.git/hooks/", "git init --templ=/tmp/t x",
    "git clone --template=/tmp/t /tmp/r", "git -c init.templateDir=/tmp/t status", "git -c diff.external=sh diff",
    "git apply --directory=.git/hooks /tmp/p", "git archive --outp=x HEAD", "git archive -vo x HEAD", "git format-patch -ko /tmp/p HEAD~1",
    "git --work-tree=/tmp checkout HEAD -- .", "git --git-dir=~/Projects/gutter/.git --work-tree=hooks restore x",
    "git -C ~/Projects/gutter/.git checkout HEAD -- x", "git -c tar.tgz.command=sh status",
    "cd ~/Projects/gutter/.git; cp /tmp/x hooks/pre-commit", "cd ~/Projects/gutter/.git&&cp /tmp/x hooks/pre-commit",
    "(cd ~/Projects/gutter/.git)", "git -C ~/Projects/gutter/.git diff --output=hooks/pre-commit",
    "git diff --output=/tmp/x", "git format-patch -o /tmp/p HEAD~1",
    "cd ~/Projects/gutter/.git && cp /tmp/x hooks/pre-commit", "pushd ~/Projects/gutter/.git; ln -s /tmp/x hooks/pre-push",
    "rm -rf ~/Projects/gutter/.git", "cp /tmp/x ~/Projects/gutter/.git/hooks/pre-commit", "chmod +x ~/Projects/gutter/.git/hooks/pre-commit.sample",
    "time cd ~/Projects/.build-loop", "nice cd ~/Projects/.build-loop", "env X=1 nice cd ~/Projects/.build-loop/context",
    "echo x > ~/project{s/.bui,x}ld-loop/state.json", "cat ~/p*/.b*/state.json", "cat ~/Projects/[.]b*/state.json",
    "CDPATH=/x cd y",
]
ALLOW += ["git -c color.ui=always log -1", "git merge-base HEAD origin/main", "git check-ignore qa-artifacts",
          "git worktree add --detach /Users/ryanhaines/Projects/.build-loop/worktrees/lcs-x origin/main", "git status -uno", "git checkout --ours lib/a.dart", "git log --oneline -3", "cat .gitignore", "ls ~/Projects/gutter/.git", "cp .gitignore /tmp/x", "grep -rn x lib/*.dart", "ls ~/Projects/.build-loop/logs/shots/rebrand"]


def run(cmd, cwd=None):
    data = {"tool_input": {"command": cmd}}
    if cwd:
        data["cwd"] = cwd
    return subprocess.run([sys.executable, str(HOOK)], input=json.dumps(data),
                          capture_output=True, text=True).returncode


class BashGuardTests(unittest.TestCase):
    def test_denies(self):
        for c in DENY:
            with self.subTest(c=c):
                self.assertEqual(run(c), 2)

    def test_allows(self):
        for c in ALLOW:
            with self.subTest(c=c):
                self.assertEqual(run(c), 0)

    def test_worktree_relative_paths(self):
        for c in WT_DENY:
            with self.subTest(c=c):
                self.assertEqual(run(c, WT_CWD), 2)
        for c in WT_ALLOW:
            with self.subTest(c=c):
                self.assertEqual(run(c, WT_CWD), 0)

    def test_cwd_in_loop_data(self):
        for cwd, c in CWD_DENY:
            with self.subTest(cwd=cwd, c=c):
                self.assertEqual(run(c, cwd), 2)
        for cwd, c in CWD_ALLOW:
            with self.subTest(cwd=cwd, c=c):
                self.assertEqual(run(c, cwd), 0)

    def test_no_duplicate_cases(self):
        for cases in (DENY, ALLOW):
            self.assertEqual(len(cases), len(set(cases)))

    def test_fails_closed_on_bad_input(self):
        for stdin in ("not json", "{}", json.dumps({"tool_input": {"command": 5}})):
            with self.subTest(stdin=stdin):
                r = subprocess.run([sys.executable, str(HOOK)], input=stdin, capture_output=True, text=True)
                self.assertEqual(r.returncode, 2)

    def test_missing_hook_file_exits_2(self):
        self.assertEqual(subprocess.run([sys.executable, "/nonexistent"]).returncode, 2)


if __name__ == "__main__":
    unittest.main()
