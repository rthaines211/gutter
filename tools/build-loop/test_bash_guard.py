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
    'python3 -c "..." localhost:8081', "rm -rf ~/Mounts/Media/x", "echo hi > ~/Mounts/Media/a",
]
ALLOW = [
    "git push -u origin claude/rebrand", "git push origin HEAD:claude/rebrand",
    "git push --force-with-lease origin claude/rebrand", "git status",
    "gh pr create --base main --head claude/rebrand", "gh pr view 3 --json state", "ls ~/Mounts/Media/comics",
]


def run(cmd):
    return subprocess.run([sys.executable, str(HOOK)], input=json.dumps({"tool_input": {"command": cmd}}),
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


if __name__ == "__main__":
    unittest.main()
