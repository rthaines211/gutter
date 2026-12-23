# Claude suggests what to read next

Status: approved by Ryan on December 22, 2026. The server part is merged; the app part is in review.

## Intent

Ryan wants to say "Claude, look at my comics and tell me what to read next" and get an answer based on the comics he owns and what he has actually read. His library and reading history are on his homelab comic server, because that's the server his iPad reads from. LCS on his Mac has the same kind of library but no reading history.

## What Ryan decided

- The first job is suggesting what to read next.
- Claude can read, never change anything.
- Claude suggests only comics Ryan owns.
- It's built into LCS, with a Connect button in Settings.
- LCS connects to the homelab server and Claude reads from there.

## Goals

1. Ryan sets it up once in LCS Settings, without a terminal or a settings file.
2. In Claude on the Mac, he asks in his own words, with a mood if he likes ("something short and funny"), and gets a few suggestions with reasons drawn from his history.
3. Suggestions use up-to-date reading: something finished on the iPad this morning counts.
4. When the homelab can't be reached, Claude says so plainly and doesn't guess.

## Not in this version

- Claude on iPad or iPhone. That needs the homelab to be reachable from the internet with a proper sign-in.
- Changing anything: progress, queues, collections or metadata.
- Comics Ryan doesn't own, ratings, or a suggestions screen inside LCS or SpinRack.
- Servers other than a Gutter/LCS server (no Komga or Kavita).

## This would be a failure if

- Claude could change or delete anything on the homelab.
- The homelab password ended up in a plain file, a log, or a conversation with Claude.
- Claude suggested an issue Ryan has finished, or one he doesn't own, because the data was wrong or cut off without saying so.

## What it looks like

A new **Claude** section in LCS Settings, after Metadata:

```
Claude
  Reading server      http://homelab:8080          Change…
                      Connected. 412 issues read.
  Connect Claude      Claude asks before it installs.  Connect…
                      Claude last used this today at 2:15 PM.
```

1. **Change…** asks for the address and password, and checks them before saving. The result is one of: connected (with the number of issues read), wrong password, can't reach it, or not a comic server. The check is the same `GET /sync?since=0` Claude's questions use, and issues read = entries in its `progress` list that are finished. It allows 10 seconds to connect and 4 minutes to answer, the time the iPad app allows for the same call, and shows "Checking…" with a Cancel button meanwhile.
2. **Connect…** is off until the reading server is saved. It opens Claude, which shows its own install prompt. If Claude isn't installed, LCS says so and links to the download page.
3. The dialog says, before the first connection: "Claude will see your series, issues and reading history. They're sent to Anthropic when you ask Claude about them."
4. LCS can't tell whether Claude finished installing, so it never says "Connected to Claude". It shows when Claude last used it, or "Not used yet."
5. **Remove** on the reading server deletes the address and password. Claude then answers "Set your reading server in LCS Settings."

The numbers above are examples. Nobody has looked at the homelab's data yet.

## Approaches

**Where Claude reads from**

| Approach | Trade-off |
|---|---|
| **LCS connects to the homelab (Ryan's pick)** | Nothing changes on the iPad or the homelab. Works only while the Mac can reach the homelab |
| Move the history to LCS | One server to look after, but history has to be copied, the iPad switched, and the Mac kept on |
| Put it on the homelab itself | The route to Claude on the iPad later, but needs internet exposure and a real sign-in |

**How Claude finds LCS** (my call)

| Approach | Trade-off |
|---|---|
| **A Claude extension file, `.mcpb` (picked)** | Claude shows its own install prompt, and it can be removed in Claude's settings. Claude on this Mac opens these files |
| Edit `claude_desktop_config.json` | Claude rewrites that file while it runs, so an edit can be lost or can damage Ryan's settings |

## How it works

```
Claude ──starts──> LCS --claude ──becomes──> gutter-server -mcp ──GET──> homelab
                   (reads the password        (answers Claude's
                    from the keychain)          questions)
```

1. **The extension** is a small file LCS makes when Connect… is clicked. It holds a manifest and a launcher script with the path of this LCS app. It never holds the address or the password.
2. **`LCS --claude`** opens no window and doesn't need LCS to be running. It reads the address and password that LCS saved, then replaces itself with the bundled helper in `-mcp` mode, passing them in the environment. The app that saved the password is the one that reads it, so there should be no extra keychain prompt. It asks the keychain without allowing a prompt: a hidden prompt would leave Claude waiting, so a refusal becomes the message in the table below.
3. **`gutter-server -mcp`** speaks MCP over standard input and output using the official Go SDK (`github.com/modelcontextprotocol/go-sdk`). It loads no server config, opens no database and listens on no port. Standard output carries only MCP. Logs go to standard error and never include the password.

If LCS is moved or deleted, the script says "LCS isn't where it was. Open LCS and click Connect again."

### What it asks the homelab

Only two calls, both GET, both in the server today:

- `GET /sync`: every series with its issues, credits and genres, plus reading progress. The first call is `since=0` (everything). Later ones pass the last answer's `server_time`, so only changes come back, and its `series_ids` and `progress_ids` lists show what was removed.
- `GET /stats/history?page=1&limit=200`: the newest reading sessions. If this one fails, it carries on without session dates and says so.

The request code can make only these two calls. It refuses redirects, so the password goes only to the address Ryan typed. Nothing is written to disk except the time Claude last used it.

A full sync can take over a minute on a large library, so the helper starts it as soon as Claude launches it, keeps the result in memory, and fetches only changes before each answer. If the first sync is still running 45 seconds into a question, Claude is told to try again in a minute.

### What Claude can ask for

| Tool | Returns |
|---|---|
| `reading_overview` | Series in progress with the next unread issue, series finished recently, series started but not touched for 90 days, totals, most-read writers, publishers and genres |
| `find_series` | Series filtered by text, writer, genre, publisher and state (unread, in progress, finished). 50 at a time, with the total and how to get the next page |
| `series_details` | One series: description, credits, and each issue with its read state, page count and summary |

- All three are marked read-only.
- An issue's state comes from the `progress` list: finished when `current_page >= total_pages`, in progress when it has an entry below that, unread when it has none. This is the server's own rule. The `status` on each issue isn't used: the server reports `unread` when its lookup fails, and a sync of changes doesn't resend a series when only its progress changed. A series is finished when every issue is read, unread when none has been started, and in progress otherwise.
- File paths are left out.
- A missing writer, genre or year is left out, not shown as empty or 0. Many series have no genre or description, and the overview says how many, so Claude doesn't read a gap as a fact.
- The tool descriptions tell Claude to suggest only series these tools return, to give a reason from the history, and to say when the history is thin.

### When something is wrong

| Situation | What Claude is told |
|---|---|
| No reading server saved | Set your reading server in LCS Settings |
| The library is still loading | Your library is still loading. Try again in a minute |
| macOS won't let LCS read the saved password | LCS can't read the saved password. Open LCS Settings and save the reading server again |
| Can't connect within 10 seconds | Can't reach your reading server at (address). Is the Mac on your home network or Tailscale? |
| The reading server was changed or removed while Claude was open | Your reading server changed in LCS. Quit Claude and open it again |
| Wrong password | The reading server refused the password. Update it in LCS Settings |
| An answer that isn't a comic server's | The address answered, but it isn't a comic server |

## Constraints

- Mac only. Everything new in the Flutter app sits behind `isMac`.
- The password is saved in the login keychain under its own account, separate from this Mac's server password. The address goes in LCS's preferences.
- An `http://` address is allowed, as it is for the iPad. The dialog says the password isn't encrypted on the network.
- The installed LCS is signed with the same valid certificate every time, as it has been since December 22. An ad hoc build gets a new identity each time, and the keychain would refuse it after every update. The app PR writes this down in `CLAUDE.md`.
- The homelab notes each app that signs in, on its list of seen devices. Claude's requests appear there as "Claude (LCS)". That's the only thing they change there.
- Tests never use the real LCS on port 8081 or the real homelab.
- Work is split over two repositories, so two PRs: the helper (`local-comic-server`) first, then the app (`spinrack`).

## A rule this changes

`GLOSSARY.md` says LCS "never connects to anyone else's" server, and [ADR 0001](../../adr/0001-lcs-is-server-first.md) says it "connects to no server but its own". This design makes one narrow exception: LCS connects to a **reading server**, only so Claude can read from it. Its window still shows only this Mac's server. The app PR adds "Reading server" to the glossary and a note to the ADR.

## How we'll know it works

1. Helper tests against a fake server: each tool's answer, every row of the table above, a refused redirect, a slow first sync, progress that changes or is removed between questions, and proof that only the two GET calls are ever made.
2. App tests for the Settings section and its messages, and a check that the extension file contains no address or password.
3. Before the app PR merges, a real run in Claude on Ryan's Mac against a throwaway library, then against the homelab with Ryan's login, which he types himself.

**First thing to prove in the build:** that Claude installs an extension whose launcher starts an app outside the extension. The docs describe bundled programs, not this. If it fails, bundle the helper inside the extension and have it start `LCS --claude` only for the login.

## Left to the builder

- Names of files, functions and channel methods.
- How `LCS --claude` runs before the normal app start (`AppDelegate` is `@main` today, so this probably means a `main.swift`).
- Exact wording of tool descriptions, within the rules above.
- How the last-used time is stored.

## Calls made after review

A fresh reviewer read this against the code. These are Claude's calls, not Ryan's: the longer time limits and fetching only changes, taking read state from the progress list, never showing a keychain prompt from Claude, and stopping a running Claude from using a login that was changed or removed.
