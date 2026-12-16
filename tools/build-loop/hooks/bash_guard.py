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
import os
import re
import shlex
import sys

REFSPEC = re.compile(r"^((?i:HEAD):)?(refs/heads/)?claude/[A-Za-z0-9._/-]+$")
CHAIN = re.compile(r"[;&|\n`(){}]|\$\(")
WRITE_WORDS = re.compile(r"\b(rm|mv|cp|tee|touch|mkdir|rsync|ditto|cd)\b|>|sed -i", re.I)
SELF = ("tools/build-loop", ".build-loop/state.json", ".build-loop/questions.md", ".build-loop/context",
        ".build-loop/githooks", "config.worktree", ".git/worktrees", ".git/config", ".git/hooks", "bash_guard",
        "buildloop_hook", ".claude/settings")  # lowercase: matched against norm()
GH_DENY = re.compile(r"\bgh\s+(repo\s+(edit|delete|rename)|ruleset|release|secret|auth\s+token)\b"
                     r"|\bgh\s+auth\s+status\b.*(--show-token|\s-[a-z]*t)"
                     r"|\bgh\s+pr\s+edit\b.*(--auto|--base|\s(?-i:-B))", re.I)
GIT_CONFIG_KEY = re.compile(r"^(remote|url|alias|include|includeif|credential)\.|pushurl|insteadof"
                            r"|^core\.(hookspath|sshcommand|fsmonitor|pager)$|^tar\.")
GIT_CONFIG_READ = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--list", "-l", "--show-origin"}
GIT_GLOBAL_WITH_VALUE = {"-C", "-c", "--config-env", "--attr-source", "--namespace", "--git-dir", "--work-tree",
                         "--exec-path", "--super-prefix"}
GIT_GLOBAL_FLAGS = {"-p", "--paginate", "-P", "--no-pager", "--bare", "--no-replace-objects", "--literal-pathspecs",
                    "--glob-pathspecs", "--noglob-pathspecs", "--icase-pathspecs", "--no-optional-locks", "--no-advice",
                    "--version", "--help", "-h", "--html-path", "--man-path", "--info-path"}
GIT_LINE_DENY = re.compile(r"\bremote\s+(set-url|add|rename)\b|\bremote\.|\burl\.|pushurl|insteadof|\balias\."
                           r"|\binclude(if)?\.|core\.(hookspath|sshcommand|fsmonitor|pager)|\bcredential\.")
GIT_ENV = re.compile(r"(?:^|[\s;&|()])(?:GIT_[A-Za-z0-9_]*|HOME|XDG_CONFIG_HOME)=")
# a simple command's first word after NAME=value pairs; quotes kept, so a quoted value can hold spaces
CMD_WORD = re.compile(r"^\s*(?:[A-Za-z_][A-Za-z0-9_]*=(?:\"[^\"]*\"|'[^']*'|\S)*\s+)*(\S*)")
GH_OK = {("pr", w) for w in ("create", "view", "checks", "comment", "list", "diff", "ready", "edit", "status")} | {
    ("auth", "status"), ("run", "view"), ("run", "list"), ("issue", "view"), ("issue", "list"), ("repo", "view")}
READ_CMDS = {"cat", "head", "tail", "less", "grep", "wc", "ls", "file", "stat", "diff"}
GIT_FILES = re.compile(r"\.gitconfig|\.config/git|\.git/config|\.git/worktrees/|\.git/hooks|config\.worktree")  # DD: hooksPath lives there


def push_allowed(cmd):
    if CHAIN.search(cmd):
        return False
    try:
        t = shlex.split(cmd)
    except ValueError:
        return False
    if t[:2] != ["git", "push"]:
        return False
    flags = [a for a in t[2:] if a.startswith("-")]  # A6: an allowlist, so --no-verify and -n are refused
    rest = [a for a in t[2:] if not a.startswith("-")]
    if any(not (f in ("-u", "--set-upstream") or f.startswith("--force-with-lease")) for f in flags):
        return False
    if len(rest) != 2 or rest[0] != "origin":
        return False
    src, _, dst = rest[1].partition(":")
    if dst and not rest[1].upper().startswith("HEAD:"):  # A1 checks a lowercased line too  # claude/x:claude/x, same name on both sides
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


SEPS = "();<>|&`"
HEAD_OK = re.compile(r"claude/[A-Za-z0-9._/-]+")


def simple_commands(cmd, raw=False):
    """Split a line into simple commands (argv lists) at ; && || | & ( ) ` redirects and newlines.
    raw=True lexes the line as written, so a quoted value with a space stays one token (Ruling DD).
    Raises ValueError if it can't be parsed."""
    out = []
    for line in cmd.replace("\\\n", "").split("\n"):
        lex = shlex.shlex(line if raw else collapse(line), posix=True, punctuation_chars=SEPS)
        lex.whitespace_split = True
        lex.commenters = ""  # a # is just a character; the shell rarely treats it as a comment mid-word
        cur, redirect = [], False
        for tok in lex:
            if redirect:  # the redirect's target: drop it, the command goes on
                redirect = False
            elif tok and all(c in SEPS for c in tok):
                if re.fullmatch(r"&?[<>]+&?", tok):  # < > >> >& &> << <<< and 2> (the 2 stays, harmless)
                    redirect = True
                else:
                    out.append(cur)
                    cur = []
            else:
                cur.append(tok)
        out.append(cur)
    return [c for c in out if c]


def _subs(argv, name):
    """argv from every entry whose basename is name (so /usr/bin/gh, `env X=1 gh` and `echo git; git` all count)."""
    return [argv[i:] for i, t in enumerate(argv) if t.rsplit("/", 1)[-1] == name]


def gh_api_writes(rest):
    """True if the args after `gh … api` carry a non-GET method or any field/input flag."""
    for i, t in enumerate(rest):
        nxt = rest[i + 1] if i + 1 < len(rest) else ""
        if t == "--method":
            val = nxt
        elif t.startswith("--method="):
            val = t[len("--method="):]
        elif t.startswith(("--field", "--raw-field", "--input")):
            return True
        elif re.match(r"^-[A-Za-z]", t):  # a short-flag cluster: -f/-F anywhere before X, X takes the rest as its value
            flags, x, val = t[1:].partition("X")
            if "f" in flags.lower():
                return True
            if not x:
                continue
            val = val.lstrip("=") or nxt
        else:
            continue
        if val.lower() != "get":
            return True
    return False


def gh_reason(sub):
    sub = ["gh"] + sub[1:]
    kept, skip = [], False
    for i, t in enumerate(sub):  # --head claude/merge-x is a branch name, not a merge
        if skip:
            skip = False
            continue
        if t in ("--head", "-H") and i + 1 < len(sub) and HEAD_OK.fullmatch(sub[i + 1]):
            skip = True
        elif not (t.startswith("--head=") and HEAD_OK.fullmatch(t[len("--head="):])):
            kept.append(t)
    view = " ".join(kept).lower()
    if re.search(r"\bmerge\b|mergepullrequest|enablepullrequestautomerge|--auto", view):
        return "merging is not allowed"
    if "api" in sub:
        rest = sub[sub.index("api") + 1:]
        if gh_api_writes(rest) or ("graphql" in view and "mutation" in view):
            return "gh api is read-only"
    if GH_DENY.search(" ".join(sub)):
        return "that gh command is not allowed"
    # allowlist the subcommand words wherever global flags sit (gh -R o/r repo delete)
    words, flags, skip = [], [], False
    for t in sub[1:]:
        if skip:
            skip = False
        elif t in ("-R", "--repo", "--hostname"):
            skip = True
        elif t.startswith(("--repo=", "--hostname=")):
            continue
        elif t.startswith("-"):
            flags.append(t)
        else:
            words.append(t.lower())
    if GH_DENY.search(" ".join(["gh"] + words + flags)):  # same deny with the global flags moved out of the way
        return "that gh command is not allowed"
    if words and words[0] != "api" and tuple(words[:2]) not in GH_OK and words[:1] != ["--version"]:
        return "that gh command is not allowed"
    return None


GIT_READ = {"status", "log", "diff", "show", "rev-parse", "ls-files", "cat-file"}
# allowlist: what the steps and their review skills use. Everything else (checkout-index, init, clone, archive,
# bundle, format-patch, submodule, filter-branch, ...) is refused.
GIT_ALLOWED = GIT_READ | {"merge-base", "check-ignore", "blame", "grep", "rev-list", "ls-tree", "describe", "shortlog",
                          "branch", "switch", "checkout", "restore", "reset", "add", "rm", "mv", "commit", "fetch",
                          "push", "pull", "merge", "rebase", "cherry-pick", "revert", "stash", "worktree", "config",
                          "remote", "clean", "version", "help"}  # no apply: a patch can target any path
GIT_C_OK = re.compile(r"^(color\.|advice\.)|^(user\.name|user\.email|core\.quotepath)$")  # -c keys: deny by default


def _bad_dest(val):
    """A path a writing git command must not touch: a .git folder, or the loop's data outside its work dirs."""
    p = norm(val)
    return bool(re.search(r"(^|/)\.git(/|$)", p) or ".build-loop" in p and not re.search(
        r"\.build-loop/(worktrees|results|logs)(/|$)", p))
OUTPUT_OPT = re.compile(r"^--o(u(t(p(u(t[\w-]*)?)?)?)?)?(=|$)")  # git takes --outp=x as --output=x


def git_reason(sub):
    j, into_git = 1, False
    while j < len(sub) and sub[j].startswith("-"):
        t, nxt = sub[j], sub[j + 1] if j + 1 < len(sub) else ""
        if t.split("=", 1)[0] == "--work-tree":
            return "git --work-tree is not allowed"
        val = nxt if t in ("-C", "--git-dir") else t.split("=", 1)[1] if t.startswith("--git-dir=") else ""
        if re.search(r"(^|/)\.git(/|$)", norm(val)):
            into_git = True
        elif _bad_dest(val):
            return "git -C/--git-dir may not point into the loop's data"
        key = nxt if t in ("-c", "--config-env") else t[len("--config-env="):] if t.startswith("--config-env=") else None
        if key is not None and not GIT_C_OK.search(key.split("=", 1)[0].lower()):
            return "git -c only takes color/advice/user.name/user.email/core.quotepath"
        if t in GIT_GLOBAL_WITH_VALUE:
            j += 2
        elif t in GIT_GLOBAL_FLAGS or t.split("=", 1)[0] in GIT_GLOBAL_WITH_VALUE and "=" in t:
            j += 1
        else:
            return f"unknown git option {t}"
    cmd = sub[j:]
    if into_git and cmd[:1] and cmd[0] not in GIT_READ:
        return "git pointed at a .git folder may only read"
    if cmd[:1] and cmd[0] not in GIT_ALLOWED:
        return f"git {cmd[0]} is not allowed"
    if cmd[:1] and cmd[0] not in GIT_READ and any(_bad_dest(a.split("=", 1)[-1]) for a in cmd[1:]):
        return "a writing git command may not name a .git folder or the loop's data"
    if any(OUTPUT_OPT.match(a) for a in cmd):
        return "git may not write files with --output"
    # M8: only config/remote commands (and -c values above) get this, so `git add lib/remote.dart` works
    if cmd[:1] in (["config"], ["remote"]) and GIT_LINE_DENY.search(" ".join(cmd).lower()):
        return "git remotes/urls/aliases/includes/hooks/credentials are off limits"
    if cmd[:1] == ["config"]:  # deny by default: reads, and setting user.name/user.email, only
        args = cmd[1:]
        p = next((k for k, a in enumerate(args) if not a.startswith("-")), len(args))
        if GIT_CONFIG_READ & set(args[:p]):
            return None
        if any(a.startswith("-") for a in args) or not (
                len(args) == 1 or (len(args) == 2 and args[0].lower() in ("user.name", "user.email"))):
            return "git config may only read, or set user.name/user.email"
    if cmd[:1] == ["remote"]:  # reads only: bare, -v/--verbose, show, get-url
        sub = next((a for a in cmd[1:] if not a.startswith("-")), None)
        if sub not in (None, "show", "get-url"):
            return "changing git remotes is not allowed"
    return None


WT = re.compile(r"^(.*/\.build-loop/worktrees/[^/]+)")
DATA_RE = re.compile(r"^(.*/\.build-loop)(/|$)")


def escapes(cmd, cwd):
    """With the step's cwd anywhere in the loop's data: True if a `..` path leaves the cwd's worktree
    (results/ and logs/ are fine), if a path is built by expansion, or if a cd on the line moves the base.
    ponytail: blunt (Ruling AA); `cd .. && ...` and `$X/a.txt` are refused there, rewrite them."""
    m = DATA_RE.match(cwd or "")
    if not m:
        return False
    w = WT.match(cwd)
    root = w.group(1) if w else None
    ok = re.compile(re.escape(m.group(1)) + r"/(results|logs)(/|$)")
    flat = collapse(cmd)  # quotes and backslashes gone: .\./ reads as ../
    toks = re.findall(r"[^\s<>|;&()]+", flat)
    if any(re.search(r"[$`{]", t) and re.search(r"[./]", t) for t in toks):
        return True
    if re.search(r"(^|[\s/=,:<>|;&()])\.[^/\s]*[?*\[]", flat, re.M) or re.search(r"[^\s/=]\.\.(/|\s|$)", flat, re.M):
        return True
    # fragments split on = , : [ ] so --output=../x and a=../x are judged as the path they are
    dots = [f for f in re.findall(r"[^\s<>|;&()=,:\[\]]+", flat) if re.search(r"(^|/)\.\.(/|$)", f)]
    if dots and any(t in ("cd", "pushd", "popd", "chdir") or re.match(r"^-[A-Za-z]*C|^--(chdir|directory)", t) for t in toks):
        return True
    for t in dots:
        q = os.path.normpath(os.path.join(cwd, os.path.expanduser(t)))
        if not (root and (q == root or q.startswith(root + "/")) or ok.match(q)):
            return True
    return False


def reason(cmd, cwd=None):
    low, path = cmd.lower(), norm(cmd)
    try:
        cmds = simple_commands(cmd)
        raw_cmds = simple_commands(cmd, raw=True)
    except ValueError:
        return "could not parse the command"
    if ".build-loop/bin" in path and not BIN_OK.match(cmd.strip()):
        return "only running DATA/bin/lcs-check is allowed there"
    if "build-loop" in path and re.search(r"(^|[/\s])\.\.(/|\s|$)", path):
        return "no .. paths near the loop's files"
    if escapes(cmd, cwd):
        return "no .. paths out of the worktree"
    if re.search(r"\bCDPATH\s*=", cmd):
        return "no CDPATH"
    flat = collapse(cmd)
    flow = flat.lower()
    for line in (cmd, flow):  # raw, then with quotes/backslashes gone (A1): git "pu"sh, git pu\sh
        if re.search(r"\bpush\b|send-pack", line, re.I) and not push_allowed(line.strip()):
            return "only `git push origin claude/<branch>` may mention push"
    # A3: the command word itself may not be built by expansion, globbing or escapes
    for seg in re.split(r"[;&|()\n]+", cmd):
        if re.search(r"[$`{}*?\[\]\\]", CMD_WORD.match(seg).group(1)):
            return "a command name may not contain $, `, {}, *, ?, [], or \\"
    words0 = {a[0].rsplit("/", 1)[-1] for a in cmds + raw_cmds if a}
    if GIT_FILES.search(path) and (WRITE_WORDS.search(cmd) or words0 - READ_CMDS):
        return "git config files are read-only"
    if re.search(r"(^|[\s/=;&|()<>`:,])\.git(?=[/\s;&|()<>`:,]|$)", path) and words0 - READ_CMDS - {"git"}:
        return "only reads and git may name a .git folder"  # cd .git;cp x hooks/y, git -C .git diff --output=hooks/y
    if re.search(r"\bgit\b", flow) and re.search(r"--output|(^|\s)-o(\s|\S)", flow):
        return "git may not write files with --output or -o"
    for a in cmds + raw_cmds:  # no cd/pushd into the loop's data, except the step's own work dirs
        # cd anywhere in the command, not just first: time cd, nice cd, env X=1 cd
        if any(t in ("cd", "pushd") and any(".build-loop" in norm(u) and not re.search(
                r"\.build-loop/(worktrees|results|logs)(/|$)", norm(u)) for u in a[i + 1:]) for i, t in enumerate(a)):
            return "no cd into the loop's data"
    # globs/braces near the loop's files, or in a path component right under home or Projects
    # (~/p*/.b*, ~/project{s/.bui,x}ld-loop: braces can span a slash)
    if re.search(r"[*?\[{]", cmd) and re.search(
            r"\.build|build-?l|-loop|\.bui|(projects|~|/users/[^/\s]+)/[^/\s]*[*?\[{]", path):
        return "no globs near the loop's files"
    if re.search(r"gh_token|github_token|api\.github\.com", low):
        return "no direct GitHub API access"
    # ponytail: blunt whole-line rules (Ruling AA), no parsing; per-command checks below still run
    if re.search(r"\b(gh|git)\b", flow) and re.search(r"[$`{}<>*?\[\]]", flow):
        return "no expansion, globbing or redirection on a line that runs gh or git"
    if re.search(r"\bgit\b", flow) and GIT_ENV.search(flat):  # A4: no swapped config/home under git
        return "no GIT_*, HOME or XDG_CONFIG_HOME assignments on a line that runs git"
    # DD backstop: a git line with config or remote as any token gets the line deny, however it tokenises
    if re.search(r"\bgit\b", flow) and GIT_LINE_DENY.search(flow) and any(
            t in ("config", "remote") for argv in cmds + raw_cmds for t in argv):
        return "git remotes/urls/aliases/includes/hooks/credentials are off limits"
    if re.search(r"\bgh\b", flow):
        # whole-line backstop: separators, substitutions and redirects can't hide a merge
        line = re.sub(r"(?<!\S)(--head|-H)[ =]claude/[A-Za-z0-9._/-]+(?=\s|$)", "", flat).lower()
        if re.search(r"\bmerge\b|mergepullrequest|enablepullrequestautomerge|--auto", line):
            return "merging is not allowed"
    for argv in cmds + raw_cmds:  # gh and git rules run on each simple command on its own, both tokenisations
        for name, check in (("gh", gh_reason), ("git", git_reason)):
            for sub in _subs(argv, name):
                why = check(sub)
                if why:
                    return why
    if any(s in path for s in SELF):
        return "the loop's own files are off limits"
    if "lcs.haineshome.org" in low or ":8081" in low:
        return "the live LCS is off limits"
    if re.search(r"\bmounts\b", low) and WRITE_WORDS.search(cmd):
        return "Mounts is read-only"
    return None


def main():
    json_in = json.load(sys.stdin)
    cmd = json_in["tool_input"]["command"]
    if not isinstance(cmd, str):
        raise TypeError("command is not a string")
    why = reason(cmd, json_in.get("cwd") or os.getcwd())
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
