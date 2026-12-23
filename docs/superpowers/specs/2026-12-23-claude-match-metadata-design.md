# Claude helps match metadata

Status: approved by Ryan on 2026-12-23. Follows the pattern of [Claude adds series to your queue](2026-12-22-claude-reading-queue-design.md).

## Intent

Some series have no comic details because the server isn't sure, or doesn't know, which comic they are. Claude can look at them, search under other names, and explain its pick. Ryan says yes or no.

On 2026-12-23, 21 of the homelab's 439 series were waiting: 12 with a confident guess, 1 with a doubtful guess, 8 with none.

## What Ryan decided

- Claude suggests a match and saves it after Ryan allows it.
- Looking is free. Every change asks first and names the series.
- One series at a time. No confirm-all.
- Its own switch, off by default.
- Claude says that comic files will change before Ryan confirms.
- The first version doesn't replace a wrong guess and doesn't undo.

## What it looks like

A new row in LCS Settings, under "Let Claude add to your queues":

```
Let Claude save matches                                 [off]
Claude asks you first. Saving can also change your comic files.
```

In a Claude chat:

1. Ryan: "Which comics still need a match?"
2. Claude lists them and takes one: "The Nice House by the Sea (2026) looks like this DC series from 2024, because the name and publisher fit. Saving may rewrite 2 comic files. Save it?" (The match details here are made up.)
3. The Claude app shows its Allow prompt with the series, the match and the file warning.
4. After Allow, Claude says it was saved and offers the next one.

## What a save does

1. The app shows the new title, credits, dates and summary.
2. The server puts the same details inside each comic file in that series, when file writing is on. It is on at the homelab. Pages are copied unchanged, and details the match doesn't cover are kept. A CBR file becomes a CBZ.
3. Undo, on the server's admin page, clears the details from the app. It doesn't restore the files.

## Approaches

| Approach | Trade-off |
|---|---|
| **Suggest and save (Ryan's pick)** | Fewest steps. A wrong yes changes comic files |
| Only suggest | Safer and smaller, but Ryan saves each one on the iPad's Review page |

## How it works

Three new tools in `gutter-server -mcp`. The server itself doesn't change, so **the homelab needs no update**.

| Tool | What it does | Server request |
|---|---|---|
| `series_to_match` | Lists waiting series with the server's guess, if any. Read-only | `GET /review` |
| `search_matches` | Searches comic series by name. Gives name, year, publisher, issue count and source. Read-only | `GET /review/search` |
| `save_match` | Saves one match for one series. Not marked read-only, so Claude asks | `POST /review/{id}/volume` |

`save_match` requires these, so the Allow prompt shows them:

- the series id, and its name with the year
- the match id (source and number), and its name, year, publisher and issue count
- the search words that found it, or "server's guess"
- the file warning, word for word: "May rewrite 2 comic files. Undo won't restore them."

In order, it:

1. Checks the switch.
2. Checks that the library has that id, that the name fits it, and that the warning has the right file count.
3. Gets the waiting list fresh. If the series isn't on it, it stops.
4. Checks the match. With a guess, the match must be that guess. Without one, it repeats the search, and the match must be there with the same details.
5. Checks the switch again, then sends the match with its exact source and number. It never sends a plain "confirm", because the guess could have changed since Ryan saw it.
6. Gets the waiting list and the library again, and says "saved" only if the series is gone from the list and now has details with the match's year.

**The switch** is a file, `allow-matches`, beside `allow-queues`. It works the same way: checked on every call, off again after Remove or a new address.

**Requests.** The helper gains two GETs and one write. `confirm`, `dont-match` and `confirm-all` are not in it.

## When something is wrong

| Situation | What Claude is told |
|---|---|
| The switch is off | Turn on "Let Claude save matches" in LCS Settings, under Claude |
| A name, match or file count doesn't fit | What it really is. Nothing was saved |
| The series has a different guess | Changing a guess isn't possible here yet. Use Review in the app |
| It isn't waiting for a match | It's already matched or set aside. Nothing was saved |
| The server can't fit the series' issues to that match | It wasn't confirmed. Check Review in the app |
| An older server saved a match with no details, or another match | The details don't fit the one you allowed. Check the series in the app |
| Matching is off, or the server is too old | This server can't match comics. Nothing was saved |
| The connection drops during the save | Couldn't confirm it was saved. Check Review before trying again |

## Known limits

- **A wrong guess stays.** From the code, picking another match can keep the old one's issue details. This is untested. It needs a server fix and a homelab update first.
- **Servers from before this change can save something else than was picked.** They confirm a Grand Comics Database (GCD) match that has none of the issues, let the files' own hashes outvote a pick, and with a Metron login can answer a pick with another series. The review found this on Dec 23, 2026; the homelab has no Metron login. The server part of this change fixes all three. Until the homelab has it, Claude can only say so afterwards.
- **Very new issues can fail.** An issue found only through live ComicVine doesn't count towards a pick, so the server refuses it, and the series then has to be matched in Review.
- **Claude can't tell if file writing is on.** The homelab's version doesn't say, so the warning is "may rewrite".
- **"Saved" means the match, not the files.** Files are written afterwards in the background.
- A folder of separate books (a "collection") is listed, but can't be saved here.
- Search shows the newest 25 per source, so a common name needs more words.
- Claude judges by names, dates and issue counts. It doesn't compare covers.
- "Always allow" skips the prompt. For this tool Ryan should use Allow each time.

## How we'll know it works

1. Helper tests against a fake server: every row above, the switch turned off mid-session, and proof that the two writes are `PUT /queues/{id}` and `POST /review/{id}/volume`.
2. App tests for the switch, as for queues.
3. A real run with a throwaway library, server and matching data, with file writing on: one save with a guess, one from a search. The file gets the details and its pages stay identical. Turning the switch off refuses a save.
4. Then, with Ryan's yes, install LCS. The first real save is a one-issue series that Ryan picks.

## Two PRs

The helper (`local-comic-server`) first, then the app (`spinrack`) with the switch and docs.

## Claude's calls, not Ryan's

The switch's wording, the required file warning, sending the exact match and never "confirm", listing but not saving collections, and leaving out "don't match this series".
