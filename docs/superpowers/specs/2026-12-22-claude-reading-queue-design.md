# Claude adds series to your queue

Status: approved by Ryan on 2026-12-22. Builds on [Claude suggests what to read next](2026-12-22-claude-reading-suggestions-design.md).

## Intent

After Claude suggests something to read, Ryan can say "line those up" and find them in the app. This is the first Claude function that changes anything, so it also sets the pattern the later ones follow.

## What Ryan decided

- Looking is free. Every change asks first and names the series.
- One series at a time. No confirm-all.
- Tools that change things have their own switch, off by default.
- No deleting, renaming, moving files or server settings.
- Only comics he owns.
- He says yes in the Claude app's own Allow prompt. "Always allow" there skips later prompts, and that's his choice to make.

## What it looks like

A new row in LCS Settings, under Connect Claude:

```
Let Claude add to your queues                           [off]
Claude asks you first, one series at a time.
```

In a Claude chat:

1. Ryan: "Line up the first two."
2. Claude says which series and which queue, then calls the tool for the first one.
3. The Claude app shows its Allow prompt with the series and queue name.
4. After Allow, Claude says it was added, then asks for the next one.

On the iPad they appear under More → Queues after the next sync. Queues hold whole series, not issues. "Up next" on the Read tab is a different list and doesn't change.

## Approaches

| Approach | Trade-off |
|---|---|
| **Claude's own Allow prompt (Ryan's pick)** | Least to build. "Always allow" skips it |
| An LCS window on the Mac | Can't be skipped, but he must be at the Mac |
| A question sent through Claude (MCP elicitation) | Not confirmed to work in an ordinary Claude Desktop chat |

## How it works

Two new tools in `gutter-server -mcp`:

| Tool | What it does |
|---|---|
| `reading_queues` | Lists the queues and the series in each, in order. Read-only |
| `add_to_queue` | Adds one series to the end of one queue. Not marked read-only, so Claude asks |

`add_to_queue` takes the series id, the series name with its year, and a queue name. All are required, so the Allow prompt shows them. In order, it:

1. Checks the switch.
2. Checks that the library has that id **and** that the name matches it. Otherwise the prompt could show one series and add another.
3. Gets the queues fresh from the server. If the series is already in that queue, it says so and stops.
4. Finds the queue by name, ignoring case. If "From Claude" doesn't exist, it creates it, last in the list. Any other unknown name is refused with the names that exist. So are two queues with the same name.
5. Sends the whole queue back with the series added. Everything else in it stays as it was.
6. Gets the queues again and says "added" only if the series is there.

**The switch** is a file, `allow-queues`, next to `reading-server.stamp`. The helper checks it on every call, so turning it off works at once, without restarting Claude. Removing the reading server or changing its address turns it off. Each later function that changes things gets its own switch and file, so turning on queues never turns on, say, matching.

**Requests.** The helper could send only two GETs. It gains `GET /queues` and one write, `PUT /queues/{id}`. There is no general "send anything" function. Redirects are still refused.

## When something is wrong

| Situation | What Claude is told |
|---|---|
| The switch is off | Turn on "Let Claude add to your queues" in LCS Settings, under Claude |
| The id and name don't match | That id is a different series. Nothing was added |
| No queue with that name | The names that exist. Nothing was added |
| The server has no queues | This server is too old for queues. Nothing was added |
| The connection drops during the change | Couldn't confirm it was added. Check your queues before trying again |

The first version's messages (no server, wrong password, can't reach it) stay the same.

## Known limits

- The server replaces a whole queue at a time. If the iPad edits the same queue before it has synced Claude's add, offline or just not refreshed yet, the edit overwrites the add. A separate "From Claude" queue makes this unlikely. A real fix needs a new server route and a homelab update.
- Another program running as the same user could turn on the switch. It could already read the login, which was accepted in the first version.
- Two series with the same name and year look alike in the prompt; only their ids differ.
- Claude can't take a series out of a queue. Ryan does that in the app.
- The installed extension's description still says "Read-only" until Connect… is pressed again. The tools work without that.

## How we'll know it works

1. Helper tests against a fake server: every row above, the switch turned off mid-session, a full queue kept intact and in order, and proof that `PUT /queues/{id}` is the only write.
2. App tests for the switch: off at first, saved, and off again after Remove or a new address.
3. A real run with a throwaway library and server: the Allow prompt shows the series name, Deny changes nothing, and the three first tools still work.
4. Then, with Ryan's yes, install LCS. Ryan adds one series on the homelab and sees it on the iPad. The homelab's version contains the queue routes, but no real request has been tried.

## Two PRs

The helper (`local-comic-server`) first, then the app (`spinrack`), which also updates the glossary, ADR 0001, `CLAUDE.md` and the extension's description.

## Claude's calls, not Ryan's

The queue name "From Claude", adding only at the end, one switch per function, the name check, and turning the switch off when the server changes.

<!-- flow-decisions:start -->
## Decisions

| Who | Stage | Decision | Why | Confirmed |
|---|---|---|---|---|
| You | Brainstorm | Changes are approved in the Claude app's own Allow prompt, not in an LCS window | Least to build; Ryan picked A knowing "Always allow" skips it | ✓ |
| You | Spec | The reading queue design is approved as written, with its own switch per function and a "From Claude" queue | Ryan answered Y to the design | ✓ |
<!-- flow-decisions:end -->
