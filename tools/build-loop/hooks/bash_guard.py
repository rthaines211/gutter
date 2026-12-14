#!/usr/bin/env python3
"""PreToolUse hook for Bash: deny pushes to anything but claude/* on origin, merges, LCS, and Mounts writes."""
import json
import re
import shlex
import sys

PUSH_OK = re.compile(r"^(HEAD:)?(refs/heads/)?claude/[A-Za-z0-9._/-]+$")
MOUNT_WRITE = ("rm ", "mv ", "cp ", "tee", ">", "touch", "mkdir", "rsync", "ditto", "sed -i")
SPLIT = re.compile(r"&&|\|\||;|\||\n")


def push_ok(tokens):
    i = tokens.index("push")
    args = tokens[i + 1:]
    flags = [a for a in args if a.startswith("-")]
    rest = [a for a in args if not a.startswith("-")]
    if any(not (f in ("-u", "--set-upstream") or f.startswith("--force-with-lease")) for f in flags):
        return False
    if len(rest) != 2 or rest[0] != "origin":
        return False
    ref = rest[1]
    if ":" in ref and not ref.startswith("HEAD:") and not ref.startswith("refs/"):
        src, dst = ref.split(":", 1)
        return src == dst and bool(PUSH_OK.match(src)) and src.startswith("claude/")
    return bool(PUSH_OK.match(ref))


def segment_reason(seg, whole=False):
    low = seg.lower()
    try:
        tokens = shlex.split(seg)
    except ValueError:
        tokens = seg.split()
    if not whole and "git" in tokens and "push" in tokens[tokens.index("git"):] and not push_ok(tokens[tokens.index("git"):]):
        return "git push is only allowed as: git push origin claude/<branch>"
    if re.search(r"\bgh\s+pr\s+merge\b", low):
        return "merging is not allowed"
    if re.search(r"\bgh\s+pr\s+edit\b", low) and "--auto" in low:
        return "auto-merge is not allowed"
    if re.search(r"\bgh\s+api\b", low) and "merge" in low:
        return "merge through the API is not allowed"
    if "lcs.haineshome.org" in low or ":8081" in low:
        return "the live LCS is off limits"
    if "mounts/" in low and any(w in low for w in MOUNT_WRITE):
        return "Mounts is read-only"
    return None


def main():
    cmd = json.load(sys.stdin).get("tool_input", {}).get("command", "")
    segs = [(s, False) for s in SPLIT.split(cmd)] + [(cmd, True)]  # whole command too, so a ; in quotes cannot hide a merge
    for seg, whole in segs:
        why = segment_reason(seg, whole)
        if why:
            print(f"bash_guard: {why}: {seg.strip()}", file=sys.stderr)
            sys.exit(2)


if __name__ == "__main__":
    main()
