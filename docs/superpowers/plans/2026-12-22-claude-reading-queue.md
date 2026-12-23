# Claude Reading Queue Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Claude can list Ryan's queues and, after his yes and with a switch on, add one series at a time to one of them.

**Architecture:** Two tools join the three in `gutter-server -mcp`. The write is one `PUT /queues/{id}` that sends back the whole queue plus one series. LCS keeps the switch as a file that the helper checks on every call.

**Tech Stack:** Go with `modelcontextprotocol/go-sdk` v1.8.0; Swift runner; Flutter.

**Spec:** `docs/superpowers/specs/2026-12-22-claude-reading-queue-design.md`

## Global Constraints

- The helper sends only `GET /sync`, `GET /stats/history`, `GET /queues` and `PUT /queues/{id}`. Redirects are refused.
- The switch is the file `allow-queues` in `LCS_CLAUDE_DIR`: there = on. No folder = off. Off by default.
- The password is never in a log, tool answer, error or file.
- App changes are Mac only.
- Tests never touch the real LCS on 8081, the real keychain items or the homelab.
- No attribution lines in commits or PRs.

**Messages, word for word**

| Constant | Text |
|---|---|
| `msgQueuesOff` | Turn on "Let Claude add to your queues" in LCS Settings, under Claude. Nothing was added. |
| `msgNoQueues` | This server is too old for queues. Nothing was added. |
| `msgRefused` | The server didn't accept the change. Nothing was added. |
| `msgUnsure` | Couldn't confirm it was added. Check your queues before trying again. |

## Review Focus

1. Claude calls the tool twice at once: both series end up in the queue. (Task 2)
2. Two series share a name, such as Batman (1940) and Batman (2016): the Allow prompt must show which one. (Task 2)
3. Ryan renamed "From Claude" in the app: the renamed queue is left alone and a new "From Claude" is made. (Task 2)
4. The switch is turned off while a slow sync holds a call up: nothing is written. (Task 2)
5. The address changes to another server while the switch is on: it goes off. (Task 3)

---

## PR 1: `local-comic-server`

Work in a new worktree of `~/Projects/gutter-server` from `origin/main`, branch `claude/reading-queue`.

### Task 1: Read and write queues

**Files:** Modify `mcpserver/client.go`, `mcpserver/library_test.go` (the fake). Test `mcpserver/client_test.go`.

**Interfaces, produced:**
- `func (c *Client) Queues(ctx context.Context) ([]server.QueueResponse, error)`
- `func (c *Client) PutQueue(ctx context.Context, q server.QueueResponse) error`
- `fake.queues []server.QueueResponse`, guarded by `fake.mu`. The fake answers `GET /queues` with them and stores what `PUT /queues/{id}` sends. `fake.onPut http.HandlerFunc`, when set, answers the PUT instead.

- [ ] **Step 1: Tests**
  - `TestQueues`: the list comes back in order. A 404 gives `msgNoQueues`. HTML gives `msgNotComics`.
  - `TestPutQueue`: method `PUT`, path `/queues/q%2F1` for id `q/1`, the login and device headers, `Content-Type: application/json`, and a body holding `name`, `icon`, `color`, `position` and `series_ids` unchanged.
  - `TestPutQueueFailures`: 401 → `msgPassword`; 400 and a 302 → `msgRefused`; 502 and a connection closed without an answer → `msgUnsure`. After the 302 the other server got no request.
- [ ] **Step 2:** `go test ./mcpserver` fails to build: `Queues` is undefined.
- [ ] **Step 3: Implement.** Share the request setup (login, device headers) between `get` and `PutQueue`. `PutQueue` is the only code with a write method. Update the `Client` comment, which says it only sends GET.
- [ ] **Step 4:** `go test ./mcpserver` passes.
- [ ] **Step 5:** Commit `feat(mcp): read and write queues`.

### Task 2: The two tools

**Files:** Create `mcpserver/queues.go`, `mcpserver/queues_test.go`. Modify `mcpserver/tools.go` (registration), `mcpserver/tools_test.go`.

**Interfaces, consumed:** Task 1's two methods; `tools.snapshot`, `describe`, `UserError`.

**Produced, tool `reading_queues`** (read-only, no input):
```go
type queueSeries struct{ ID, Name, State string } // json: id, name (seriesLabel), state
type queueInfo struct {
	Name   string        // json: name
	Series []queueSeries // json: series, in order; ids the library doesn't have are skipped
}
type queuesOut struct{ Queues []queueInfo } // json: queues
```

**Produced, tool `add_to_queue`** (`ReadOnlyHint` false, `DestructiveHint` false, `OpenWorldHint` false):
```go
type addIn struct {
	SeriesID   string // json: series_id
	SeriesName string // json: series_name; exactly as seriesLabel gives it
	Queue      string // json: queue,omitempty; default "From Claude"
}
type addOut struct {
	Series       string // json: series
	Queue        string // json: queue
	AlreadyThere bool   // json: already_there,omitempty
	Position     int    // json: position; counted from 1
}
```

`seriesLabel(s) string` is `Name (Year)`, or just the name when there's no year or the name already holds it.

**Order inside `add_to_queue`:**
1. `t.mayAddToQueue()`: `cfg.check()`, then the switch file, else `msgQueuesOff`.
2. `t.snapshot(ctx)`. An unknown id gives the message `series_details` gives. A `SeriesName` that differs from the label, ignoring case and outer spaces, gives `That id is <label>. Nothing was added.`
3. Take `tools.queueMu` until the end: the server replaces whole queues, so two adds at once would lose one.
4. `Queues`. Match the name ignoring case and outer spaces. Two matches: `You have more than one queue named "<name>". Rename one in the app first. Nothing was added.` No match and not "From Claude": `No queue named "<name>". Your queues: <names>. Nothing was added.` (`You have no queues.` when there are none.)
5. A new "From Claude" gets the id `q_claude_` + `crypto/rand.Text()` and the highest position + 1 (0 when first). The server fills in icon and color.
6. Already in the queue: answer `already_there`, with no write.
7. `t.mayAddToQueue()` again, then `PutQueue`, then `Queues`. If the series isn't in that queue id now, or the read fails: `msgUnsure`.

**Description of `add_to_queue`:** "Adds one series the person owns to the end of one of their queues. It changes their library, so first say which series and which queue, and call it only when they asked for it. One series per call. Give series_name exactly as reading_queues or the other tools show it, with the year in brackets when there is one: Batman (2016). Queues hold whole series, not issues. Without a queue name it uses \"From Claude\"."

**Description of `reading_queues`:** "The person's queues in the app: series they plan to read, in order. Look here before adding to a queue."

- [ ] **Step 1: Tests in `queues_test.go`**
  - `TestReadingQueues`: order kept, an unknown id skipped, works with the switch off.
  - `TestAddNeedsTheSwitch`: no folder, and a folder without the file: `msgQueuesOff` and no `PUT`. With the file: added. File removed: `msgQueuesOff` again on the same session.
  - `TestAddKeepsTheQueue`: a queue with an icon, color, position 3 and series `[b, gone, a]` gets `c`. The stored queue is the same with `[b, gone, a, c]`, `position` in the answer is 4.
  - `TestAddMakesFromClaude`: other queues at positions 0 and 5: the new one is at 6. A second series joins the same queue.
  - `TestAddAfterRename`: a queue made by the tool and renamed "Weekend" is unchanged, and a new "From Claude" appears.
  - `TestAddChecksTheName`: id of Batman (2016) with `Batman`, `Batman (1940)` and `Saga`: each says `That id is Batman (2016). Nothing was added.` `batman (2016) ` works. A series with year 0 uses the plain name.
  - `TestAddRefusals`: unknown id, unknown queue, no queues, two queues with the same name; exact messages, no `PUT`.
  - `TestAddTwice`: `already_there`, one `PUT` in all.
  - `TestAddAtOnce`: 5 series in 5 goroutines: all 5 are in the queue.
  - `TestSwitchOffDuringSync`: the sync waits; the file is removed; the sync ends: `msgQueuesOff`, no `PUT`.
  - `TestAddUnsure`: a `PUT` that answers 200 and stores nothing: `msgUnsure`.
- [ ] **Step 2: Change in `tools_test.go`**
  - `TestListsThreeReadOnlyTools` becomes `TestListsTools`: five tools, all read-only except `add_to_queue`.
  - `TestMessages` runs the two new tools too.
  - `TestOnlyTwoRequests` becomes `TestOnlyKnownRequests`: all five tools give exactly the four requests in Global Constraints.
- [ ] **Step 3:** `go test ./mcpserver` fails: the tools don't exist.
- [ ] **Step 4:** Implement.
- [ ] **Step 5:** `go test -race ./mcpserver`, `go vet ./...` and `go test ./...` pass (`TestOPDSErrorsAndAuth` is known to fail at random).
- [ ] **Step 6:** Commit `feat(mcp): Claude can add a series to a queue`. Push and open PR 1.

---

## PR 2: `spinrack`

On this branch. The design and this plan go in it.

### Task 3: The switch

**Files:** Modify `macos/Runner/ReadingServer.swift`, `macos/Runner/ServerChannel.swift`, `macos/Runner/ClaudeExtension.swift`, `lib/services/mac_server.dart`, `lib/screens/mac_settings_screen.dart`. Tests: `macos/RunnerTests/ReadingServerTests.swift`, `macos/RunnerTests/ClaudeExtensionTests.swift`, `test/screens/mac_settings_screen_test.dart`.

**Interfaces, produced:**
- Swift `func setQueuesAllowed(_ on: Bool) -> Bool` on `ReadingServer`: makes or removes `dir/allow-queues`. False if that failed, or when turning on with no server saved.
- `status()` has `"queuesAllowed": true` only while the file is there.
- Channel `setQueuesAllowed {on}`; a failure is a `FlutterError` with code `switch`.
- Dart `MacReadingServer.queuesAllowed` (default false), `MacServer.setQueuesAllowed(bool on)`.

- [ ] **Step 1: Swift tests**
  - `testQueuesSwitch`: off after a save; on; off; turning off twice is fine; can't be turned on with no server.
  - `testQueuesSwitchGoesOffWithTheServer`: on, then a save with the same address keeps it; a new address turns it off; on again, then `remove()` turns it off.
  - The manifest's description is `Suggests what to read next from your own comics. Can add series to your queues if you allow it in LCS.`
- [ ] **Step 2: Flutter tests**, in the Claude group
  - No server saved: the switch is off and can't be pressed.
  - Saved: a press calls `queues true` and it shows on; another calls `queues false`.
  - A failure shows `Couldn't change that. Try again.` and the switch stays as it was.
  - After Remove it's off.
- [ ] **Step 3:** Both suites fail.
- [ ] **Step 4: Implement.** In `save`, turn the switch off before the new address is stored; in `remove`, first. If it can't be turned off, the save or removal fails. The row comes after Connect Claude: label `Let Claude add to your queues`, sub `Claude asks you first, one series at a time.` Use the row that "Start LCS when I log in" uses.
- [ ] **Step 5:** `flutter analyze`, `flutter test` and the Swift tests pass.
- [ ] **Step 6:** Commit `feat(mac): a switch for Claude adding to queues`.

### Task 4: Docs and the real run

- [ ] **Step 1:** Update the Claude bullet in `CLAUDE.md`, the "Reading server" entry in `GLOSSARY.md`, the note in ADR 0001 (Claude can now add to queues there) and `docs/issues.md`. Commit.
- [ ] **Step 2:** With the helper built from PR 1's branch (`GUTTER_SERVER_REF`), run the test copy from `CLAUDE.md` against a throwaway library on another port. Through `LCS --claude`: the three first tools answer; `add_to_queue` is refused with the switch off, adds with it on, and is refused again once off.
- [ ] **Step 3:** Open PR 2. It says PR 1 merges first.
- [ ] **Step 4 (Ryan):** With both merged and his yes, install LCS signed with his certificate. He turns on the switch, asks Claude to line up one series, sees its name in the Allow prompt, tries Deny once, and finds the series on the iPad.

The Allow prompt itself is checked only in Step 4: the test extension has the real one's name and would replace it in Claude.

## Decided while planning

Claude's calls, not Ryan's.

1. The prompt shows the year with the name, so two series with one name can be told apart.
2. The switch is checked again just before the write.
3. A server error during the write counts as "couldn't confirm", not "nothing was added".
4. The queue name is required, not defaulted, so the Allow prompt always shows it (from the final review).
5. The lock is on the switch's file, not in memory, because Claude runs two copies of the helper (from the final review).
6. `add_to_queue` leaves `DestructiveHint` at its default, true: an app may ask less for tools that call themselves harmless.
