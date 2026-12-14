#!/usr/bin/env python3
"""PreToolUse hook for Bash. Fails closed: a command that mentions push or merge is denied
unless it is exactly one allowed `git push`.

Threat model: this guards an honest agent against mistakes and against instructions injected from
repo or web content. It is not a sandbox against a determined adversary running as the same user.
The real backstops are the loop's after-step guard() (main moved -> stop) and GitHub branch
protection on main.

Consequence of failing closed: any command containing the word "push" outside the allowed shape is
denied, so commit messages must avoid the word (or use `git commit -F file`).
"""
import json
import re
import shlex
import sys

REFSPEC = re.compile(r"^(HEAD:)?(refs/heads/)?claude/[A-Za-z0-9._/-]+$")
CHAIN = re.compile(r"[;&|\n`(){}]|\$\(")
WRITE_WORDS = re.compile(r"\b(rm|mv|cp|tee|touch|mkdir|rsync|ditto|cd)\b|>|sed -i", re.I)
SELF = ("tools/build-loop", ".build-loop/state.json", ".build-loop/questions.md", ".build-loop/context", "bash_guard",
        "buildloop_hook", ".claude/settings")  # lowercase: matched against norm()
GH_DENY = re.compile(r"\bgh\s+(repo\s+(edit|delete|rename)|ruleset|release|secret|auth\s+token)\b"
                     r"|\bgh\s+auth\s+status\b.*(--show-token|\s-[a-z]*t)"
                     r"|\bgh\s+pr\s+edit\b.*(--auto|--base|\s(?-i:-B))", re.I)
GH_API_WRITE = re.compile(r"(-X|--method)[ =]*(?!GET\b)\w+|(^|\s)(-f|--field|--raw-field|--input)\b", re.I)
GH_MERGE = re.compile(r"\bgh\b.*\bpr\s+merge\b|\bgh\s+api\b.*merge|mergepullrequest|enablepullrequestautomerge"
                      r"|\bgh\b.*--auto\b", re.I)


def push_allowed(cmd):
    if CHAIN.search(cmd):
        return False
    try:
        t = shlex.split(cmd)
    except ValueError:
        return False
    if t[:2] != ["git", "push"]:
        return False
    flags = [a for a in t[2:] if a.startswith("-")]
    rest = [a for a in t[2:] if not a.startswith("-")]
    if any(not (f in ("-u", "--set-upstream") or f.startswith("--force-with-lease")) for f in flags):
        return False
    if len(rest) != 2 or rest[0] != "origin":
        return False
    src, _, dst = rest[1].partition(":")
    if dst and not rest[1].startswith("HEAD:"):  # claude/x:claude/x, same name on both sides
        return src == dst and bool(REFSPEC.match(src)) and src.startswith("claude/")
    return bool(REFSPEC.match(rest[1]))


BIN_OK = re.compile(r"^(~|/Users/[A-Za-z0-9._-]+)/Projects/\.build-loop/bin/lcs-check( [^;&|<>`$\n]*)?$")


def norm(cmd):
    """Lowercase and collapse // and /./ so path tricks can't dodge the substring checks."""
    s = cmd.lower()
    while "//" in s or "/./" in s:
        s = s.replace("//", "/").replace("/./", "/")
    return s


def reason(cmd):
    low, path = cmd.lower(), norm(cmd)
    if ".build-loop/bin" in path and not BIN_OK.match(cmd.strip()):
        return "only running DATA/bin/lcs-check is allowed there"
    if re.search(r"\bpush\b", cmd, re.I) and not push_allowed(cmd.strip()):
        return "only `git push origin claude/<branch>` may mention push"
    if re.search(r"\bgit\s+config\b", low) and re.search(r"alias|pushurl|url\.|insteadof", low):
        return "git config of alias/url is not allowed"
    if re.search(r"\bgit\b.*\bremote\s+(set-url|add|rename)\b", low):
        return "changing git remotes is not allowed"
    if GH_MERGE.search(cmd):
        return "merging is not allowed"
    if re.search(r"gh_token|github_token|api\.github\.com", low):
        return "no direct GitHub API access"
    if re.search(r"\bgh\s+api\b", low) and (GH_API_WRITE.search(cmd) or ("graphql" in low and "mutation" in low)):
        return "gh api is read-only"
    if GH_DENY.search(cmd):
        return "that gh command is not allowed"
    if any(s in path for s in SELF):
        return "the loop's own files are off limits"
    if "lcs.haineshome.org" in low or ":8081" in low:
        return "the live LCS is off limits"
    if re.search(r"\bmounts\b", low) and WRITE_WORDS.search(cmd):
        return "Mounts is read-only"
    return None


def main():
    cmd = json.load(sys.stdin)["tool_input"]["command"]
    if not isinstance(cmd, str):
        raise TypeError("command is not a string")
    why = reason(cmd)
    if why:
        print(f"bash_guard: {why}: {cmd.strip()}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as e:  # fail closed
        print(f"bash_guard: failing closed: {e!r}", file=sys.stderr)
        sys.exit(2)
