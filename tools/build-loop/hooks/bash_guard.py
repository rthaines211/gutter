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
GIT_CONFIG_KEY = re.compile(r"^(remote|url|alias|include|includeif|credential)\.|pushurl|insteadof"
                            r"|^core\.(hookspath|sshcommand|fsmonitor|pager)$")
GIT_CONFIG_READ = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--list", "-l"}
GIT_GLOBAL_WITH_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}
GIT_FILES = re.compile(r"\.gitconfig|\.config/git|\.git/config")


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


def collapse(cmd):
    """One whitespace-collapsed string with quotes and backslashes gone, so `gh \\<nl>pr me\\rge` reads as written.
    Case is kept; callers lowercase where they need to."""
    s = re.sub(r"\s+", " ", cmd.replace("\\\n", ""))
    return re.sub(r"['\"\\]", "", s)


def norm(cmd):
    """Lowercase, drop quotes/backslashes, collapse // and /./ so path tricks can't dodge the substring checks."""
    s = re.sub(r"['\"\\]", "", cmd.lower())
    while "//" in s or "/./" in s:
        s = s.replace("//", "/").replace("/./", "/")
    return s


def gh_api_writes(tokens):
    """True if a `gh api` argv carries a non-GET method or any field/input flag."""
    rest = tokens[next((i for i in range(len(tokens) - 1) if tokens[i:i + 2] == ["gh", "api"]), -2) + 2:]
    for i, t in enumerate(rest):
        if t in ("-X", "--method"):
            val = rest[i + 1] if i + 1 < len(rest) else ""
        elif t.startswith("--method="):
            val = t[len("--method="):]
        elif t.startswith("-X"):
            val = t[2:].lstrip("=")
        elif t.startswith(("-f", "-F", "--field", "--raw-field", "--input")) or re.match(r"^-[A-Za-z]*[fF]", t):
            return True
        else:
            continue
        if val.lower() != "get":
            return True
    return False


def git_config_writes(tokens):
    """True if `git [global opts] config ...` sets a key that could redirect a push or run code."""
    for i, t in enumerate(tokens):
        if not (t == "git" or t.endswith("/git")):
            continue
        j = i + 1
        while j < len(tokens) and tokens[j].startswith("-"):
            j += 2 if tokens[j] in GIT_GLOBAL_WITH_VALUE else 1
        if j >= len(tokens) or tokens[j] != "config":
            continue
        args = tokens[j + 1:]
        if GIT_CONFIG_READ & set(args):
            continue
        pos = [a for a in args if not a.startswith("-")]
        if len(pos) >= 2 and GIT_CONFIG_KEY.search(pos[0].lower()):
            return True
    return False


def reason(cmd):
    low, path, flat = cmd.lower(), norm(cmd), collapse(cmd)
    # --head claude/merge-x is a branch name, not a merge; anything else saying merge next to gh is refused
    merge_view = re.sub(r"(?<!\S)(--head[= ]|-h )claude/\S*", r"\1", flat.lower())
    try:
        tokens = shlex.split(flat)
    except ValueError:
        return "could not parse the command"
    if ".build-loop/bin" in path and not BIN_OK.match(cmd.strip()):
        return "only running DATA/bin/lcs-check is allowed there"
    if "build-loop" in path and re.search(r"(^|[/\s])\.\.(/|\s|$)", path):
        return "no .. paths near the loop's files"
    if re.search(r"\bpush\b", cmd, re.I) and not push_allowed(cmd.strip()):
        return "only `git push origin claude/<branch>` may mention push"
    if git_config_writes(tokens):
        return "git config of remotes/urls/aliases/includes/hooks/credentials is not allowed"
    if GIT_FILES.search(path) and WRITE_WORDS.search(cmd):
        return "git config files are read-only"
    if re.search(r"\bgit\b.*\bremote\s+(set-url|add|rename)\b", low):
        return "changing git remotes is not allowed"
    if re.search(r"\bgh\b", merge_view) and re.search(
            r"\bmerge\b|mergepullrequest|enablepullrequestautomerge|--auto", merge_view):
        return "merging is not allowed"
    if re.search(r"gh_token|github_token|api\.github\.com", low):
        return "no direct GitHub API access"
    if re.search(r"\bgh api\b", flat.lower()) and (gh_api_writes(tokens) or ("graphql" in low and "mutation" in low)):
        return "gh api is read-only"
    if GH_DENY.search(flat):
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
