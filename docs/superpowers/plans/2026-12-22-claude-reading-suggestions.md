# Claude Reading Suggestions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ryan connects Claude to his homelab library from LCS Settings, and Claude on his Mac suggests what to read next.

**Architecture:** LCS saves the homelab address and password and hands Claude an extension file. Claude starts `LCS --claude`, which reads the login and becomes `gutter-server -mcp`. That process reads the homelab with two GET calls and answers three read-only tools.

**Tech Stack:** Go 1.26, `github.com/modelcontextprotocol/go-sdk` v1.8.0, Swift (macOS 13+), Flutter, MCPB manifest 0.3.

**Spec:** [2026-12-22-claude-reading-suggestions-design.md](../specs/2026-12-22-claude-reading-suggestions-design.md). Read both.

**PRs:** Task 1 is a throwaway test. Tasks 2–5 are PR 1 in `local-comic-server` (`~/Projects/gutter-server`). Tasks 6–9 are PR 2 in `spinrack`, started after PR 1 is merged, because the app builds its helper from that repository's `origin/main`. Task 10 is the real run. Ryan merges both PRs.

## Global Constraints

- Mac only: every Flutter change sits behind `isMac`; iPad, iPhone and Android don't change.
- The helper makes exactly two kinds of request, both GET: `/sync?since=N` and `/stats/history?page=1&limit=200`. It refuses every redirect.
- The password is never in the extension file, a log, a tool answer, an error message, Diagnostics or UserDefaults.
- Standard output in `-mcp` mode carries only MCP. Logs go to standard error.
- Limits: 10 s to connect, 4 min to answer, 45 s before a tool says the library is still loading.
- Finished: `current_page >= total_pages` in the `progress` list. In progress: an entry below that. Unread: no entry. Never read an issue's `status`.
- Tests never touch the real LCS on port 8081, the real keychain items or the homelab. Use CLAUDE.md's `com.ryanhaines.spinrack.lcstest` steps, and never read the test keychain item with `security`.
- No attribution lines in commits or PRs.

**Environment between LCS and the helper**

| Name | Value |
|---|---|
| `LCS_READING_URL` | The address, no trailing slash. Unset when none is saved |
| `LCS_READING_PASSWORD` | The password |
| `LCS_READING_ERROR` | `keychain` when macOS refused the password |
| `LCS_READING_STAMP` | The stamp file's contents when Claude started LCS |
| `LCS_CLAUDE_DIR` | Folder holding `reading-server.stamp` and `claude-last-used` |

**Messages, word for word** (`{url}` is the address)

| Constant | Text |
|---|---|
| `msgNotSet` | Set your reading server in LCS Settings. |
| `msgLoading` | Your library is still loading. Try again in a minute. |
| `msgKeychain` | LCS can't read the saved password. Open LCS Settings and save the reading server again. |
| `msgUnreachable` | Can't reach your reading server at {url}. Is the Mac on your home network or Tailscale? |
| `msgChanged` | Your reading server changed in LCS. Quit Claude and open it again. |
| `msgPassword` | The reading server refused the password. Update it in LCS Settings. |
| `msgNotComics` | {url} answered, but it isn't a comic server. |

## Review Focus

1. The homelab drops off mid-session: the tool says it can't reach the server. It never answers from old data as if it were current. (Task 3)
2. A series or its progress is removed on the homelab: it disappears from the next answer. (Task 3)
3. Issues 5–10 are read but 1–4 aren't: the next issue is 11, not 1. (Task 4)
4. An address typed as `homelab:8080`, or with a trailing slash, works. One with a login or a query in it is refused. (Task 7)
5. LCS is moved or deleted after connecting: the launcher exits with a clear line instead of hanging. (Task 8)

---

### Task 1: Prove Claude will start a program outside its extension

Throwaway. Nothing here is merged, and it holds no real login.

**Files:** only in the session's scratchpad.

- [x] **Step 1:** Build a Go program there with one tool, `ping`, that returns `pong` and the program's own path (`os.Executable`), and one, `slow`, that answers after 50 seconds. Use the SDK's `StdioTransport`.
- [x] **Step 2:** Make `lcs-spike.mcpb`: a zip with `manifest.json` and `server/launch.sh` at its root. The manifest is Task 8's, with the name `lcs-spike`. The script is `exec "<program's path>"`.
- [x] **Step 3:** Ask Ryan to install it: LCS isn't involved, Claude shows its own prompt. Open it with `open -b com.anthropic.claudefordesktop <file>`.
- [x] **Step 4:** Ryan asks Claude "use the ping tool". Expected: `pong` and a path outside `Claude Extensions`. Then "use the slow tool". Expected: an answer. If Claude gives up first, lower the 45 s limit to below the time it waited.
- [x] **Step 5:** Ryan removes the extension in Claude's settings. Write the result under this step.

  Result, Dec 22 2026: passed. Ryan installed it and Claude's Code session called both tools. `ping` answered from a path outside `Claude Extensions`; `slow` answered after 50 s, so the 45 s limit stays. Claude started two copies of the program at once, so the helper must not assume it's the only one. Not tried in an ordinary chat window.

If step 4 fails: stop, and change the spec to its fallback (the helper inside the extension) before Task 2. Tasks 2–5 stay the same; Task 8 changes.

---

## PR 1: `local-comic-server`

### Task 2: Talk to the reading server

**Files:**
- Create: `mcpserver/client.go`
- Test: `mcpserver/client_test.go`

**Interfaces:**
- Produces:
  - `type Client struct` made by `NewClient(baseURL, password string) *Client`
  - `(c *Client) Sync(ctx context.Context, since int64) (*server.SyncResponse, error)`
  - `(c *Client) History(ctx context.Context) ([]server.SessionHistoryEntry, error)`
  - `type UserError string` with `Error()`; every message in the table above is one

Reuse the server package's response types; don't copy them. Send Basic auth with the username `lcs`, `X-Device-ID: claude-lcs` and `X-Device-Name: Claude (LCS)`.

- [x] **Step 1: Write the failing tests** against `httptest.Server`:
  - `TestSyncSendsLoginAndDeviceName`: path and query are `/sync?since=0`, method GET, password and both device headers match.
  - `TestWrongPassword`: a 401 gives `msgPassword`.
  - `TestUnreachable`: a closed port gives `msgUnreachable` with the address.
  - `TestNotAComicServer`: a 200 with HTML, a 404, and JSON without `server_time` each give `msgNotComics`.
  - `TestRefusesRedirect`: a 302 to a second server gives `msgNotComics`, and the second server gets no request.
  - `TestErrorsNeverHoldThePassword`: none of the errors above contain it.
- [x] **Step 2:** Run `go test ./mcpserver/`. Expected: FAIL, undefined `NewClient`.
- [x] **Step 3:** Implement. One private `get(ctx, pathAndQuery, out)` used by both methods; `http.Client` with `CheckRedirect` returning `http.ErrUseLastResponse`, a 10 s dialer timeout and a 4 min overall timeout. A timeout after connecting is also `msgUnreachable`.
- [x] **Step 4:** Run it again. Expected: PASS.
- [x] **Step 5:** Commit: `feat(mcp): read-only client for a reading server`

### Task 3: Keep the library in memory and up to date

**Files:**
- Create: `mcpserver/library.go`
- Test: `mcpserver/library_test.go`

**Interfaces:**
- Consumes: `Client.Sync`, `Client.History`, `UserError`
- Produces:
  - `NewLibrary(c *Client) *Library`
  - `(l *Library) Start(ctx context.Context)`: begins the first sync in the background
  - `(l *Library) Snapshot(ctx context.Context) (*Snapshot, error)`: waits up to `l.wait` (45 s; tests shorten it), then fetches changes
  - `type Snapshot struct { Series []server.SyncSeriesResponse; Progress map[string]server.ReadingProgressResponse; Sessions []server.SessionHistoryEntry; HistoryMissing bool }`
  - `(s *Snapshot) State(issueID string) string`: `finished`, `in_progress` or `unread`

- [x] **Step 1: Write the failing tests**:
  - `TestFirstSyncThenChanges`: calls are `since=0`, then `since=<server_time of the first>`.
  - `TestProgressChangeWithoutSeriesChange`: the second sync has only a progress entry; `State` goes from `unread` to `finished`.
  - `TestRemovals`: a series missing from `series_ids` and progress missing from `progress_ids` are gone.
  - `TestIgnoresIssueStatus`: an issue with `status: "unread"` and finished progress is `finished`.
  - `TestSlowFirstSync`: with a short `wait` and a blocked server, `msgLoading`; after it unblocks, the same library answers, and only one `since=0` call was made.
  - `TestFailedFirstSyncIsRetried`: a 500, then a good answer: the second `Snapshot` succeeds.
  - `TestDropsOffMidSession`: the server closes after the first sync; `Snapshot` returns `msgUnreachable`, not old data.
  - `TestHistoryFailure`: history answers 500; the snapshot works with `HistoryMissing` true.
  - `TestConcurrentSnapshots`: 10 at once under `-race` cause one sync at a time.
- [x] **Step 2:** Run `go test -race ./mcpserver/`. Expected: FAIL.
- [x] **Step 3:** Implement with one mutex around a sync. The background sync uses the process's context, not a tool call's, so a tool that gives up doesn't cancel it.
- [x] **Step 4:** Run it again. Expected: PASS.
- [x] **Step 5:** Commit: `feat(mcp): keep the reading server's library up to date`

### Task 4: The three tools

**Files:**
- Create: `mcpserver/tools.go`
- Test: `mcpserver/tools_test.go`
- Modify: `go.mod`, `go.sum` (`go get github.com/modelcontextprotocol/go-sdk@v1.8.0`)

**Interfaces:**
- Consumes: `Library.Snapshot`, `Snapshot.State`
- Produces:
  - `type Config struct { URL, Password, Error, Stamp, Dir string }` and `ConfigFromEnv() Config`
  - `NewServer(cfg Config, lib *Library) *mcp.Server`
  - `Run(ctx context.Context, cfg Config) error`: starts the library and serves standard input and output

**Rules the tests pin:**
- Series state: `finished` when every issue is, `unread` when every issue is, else `in_progress`. A series with no issues is `unread`.
- Next issue: the first unfinished one after the last finished one in the server's order; if there is none, the first unfinished one.
- Last read: the newest `updated_at` among the series' progress.
- Recently finished: last read within 90 days, newest first, at most 20. Set aside: in progress and last read more than 90 days ago. In progress: the rest.
- Top writers, publishers and genres: counted once per finished issue, at most 10 each. Writers use the issue's, else the series'; split on commas and trimmed.
- `find_series` input: `text`, `writer`, `genre`, `publisher` (each optional, ignoring case, matching part of the value), `state`, `offset`. 50 per page, sorted by name. It returns `total` and `next_offset` (left out on the last page).
- Empty text, 0 years and empty lists are left out (`omitempty`). `folder_path` and `cover_url` are never in an answer.
- Every tool has `ReadOnlyHint: true` and `OpenWorldHint: false`.

**Descriptions** (exact):
- `reading_overview`: "What the person has read and is reading in their own comic library: series in progress with the next issue, recently finished, set aside, and most-read writers, publishers and genres. Call this first when they ask what to read next. Suggest only series these tools return. Give a reason from their history for each suggestion. If the history is thin or details are missing, say so."
- `find_series`: "Search the comics the person owns by text, writer, genre, publisher or reading state. Many series have no genre or writer recorded, so a search on those can miss some. Check next_offset for more results."
- `series_details`: "One series the person owns: description, creators, and every issue with whether they've read it. Use the id from another tool's answer."

- [x] **Step 1: Write the failing tests** through `mcp.NewInMemoryTransports()`, with a fake reading server behind the library:
  - `TestListsThreeReadOnlyTools`
  - `TestOverviewGroups`: one series each in progress, finished, set aside and unread, checked by name in its group; the unread one is only in the totals.
  - `TestNextIssueAfterLastFinished`: 5–10 read of 12 gives 11. All but 3 read gives 3.
  - `TestOverviewSaysWhatIsMissing`: `without_genre` and `without_description` counts, and `history_missing`.
  - `TestFindSeriesFiltersAndPages`: 120 series give 50, 50, 20 and no `next_offset` on the last.
  - `TestSeriesDetails`: issue states and page counts; an unknown id gives "No series with that id. Use an id from find_series."
  - `TestNoPathsOrPlaceholders`: no answer contains `folder_path`, a file path, `"year":0` or `"writer":""`.
  - `TestMessages`: no URL gives `msgNotSet`; `Error: "keychain"` gives `msgKeychain`; a stamp file that differs or is gone gives `msgChanged`. None of these makes a request.
  - `TestOnlyTwoRequests`: after calling every tool, the fake server saw only GET `/sync` and GET `/stats/history`.
  - `TestRecordsLastUse`: each call writes the time as RFC 3339 to `claude-last-used`; a failed write doesn't fail the tool.
- [x] **Step 2:** Run `go test -race ./mcpserver/`. Expected: FAIL.
- [x] **Step 3:** Implement with `mcp.AddTool` and typed inputs and outputs. Return a `UserError` as the tool's error, so Claude sees the text.
- [x] **Step 4:** Run it again. Expected: PASS.
- [x] **Step 5:** Commit: `feat(mcp): tools for what to read next`

### Task 5: The `-mcp` flag

**Files:**
- Modify: `main.go` (after `flag.Parse()`, before `config.Load`), `CHANGELOG.md`, `docs/CONFIG.md`
- Test: `mcp_flag_test.go`

**Interfaces:**
- Produces: `gutter-server -mcp`, help text "answer an AI app over standard input and output, reading the server in LCS_READING_URL"

- [x] **Step 1: Write the failing test** `TestMCPFlag`, using `TestMain`'s `GUTTER_TEST_RUN_SERVER=1`: start the binary with `-mcp` in an empty folder against a fake reading server, connect with `mcp.CommandTransport`, call `reading_overview`. Assert that it answers, the folder is still empty (no config, no database), standard error doesn't hold the password, and the process ends within 5 s of closing its input.
- [x] **Step 2:** Run `go test -run TestMCPFlag .`. Expected: FAIL, flag not defined.
- [x] **Step 3:** Implement: `if *mcpMode { ... mcpserver.Run(ctx, mcpserver.ConfigFromEnv()) ...; return }`.
- [x] **Step 4:** Run `go vet ./... && go test -race ./...`. Expected: PASS. `TestOPDSErrorsAndAuth` can fail at random (issue 5); rerun it alone if it does.
- [x] **Step 5:** Commit: `feat: -mcp answers an AI app about a reading server`, then open PR 1.

---

### Decided while building PR 1

Claude's calls, not Ryan's. What each costs if it's wrong is in brackets.

1. An error of 500 or above counts as "can't reach" [a server fault reads like an outage].
2. The 45 s limit covers a whole question, and giving up doesn't stop the load [none].
3. Claude runs two copies, so files are replaced in one step [none].
4. The reading history gets 10 s, then the answer comes without it [session dates missing on a slow server].
5. Capped lists carry their full count; the overview also lists the newest 10 sessions [longer answers].
6. Issue summaries are left out above 100 issues or 100,000 bytes [less detail on long series].
7. A changed login is checked first, before a missing one [none].
8. Issue names lose their folder and extension [none].
9. A second copy of a read issue is never next; copies have the same number and name, ignoring brackets [a copy named "Variant" without brackets can be offered].
10. An issue closed on its last page counts as read when picking the next one [an unread last page].
11. When the server's data went back, everything is loaded again [one slow answer].
12. `total_pages` 0 counts as finished, as on the server [an odd issue is never offered].
13. `http://` stays allowed, and an address with `@`, `?` or `#` is never shown [the password is readable on the network].
14. Answers from the server have no size limit [memory, if that server misbehaves].
15. A load over 4 minutes keeps saying "still loading" [a very slow homelab never loads; measured in Task 10].
16. The tool texts gained two sentences: don't suggest finished comics, and treat comic text as information [none].
17. Small leftovers stay: copies numbered 001 and 1 aren't matched, and names that differ only by a digit are [a copy offered, or a comic skipped].

---

## PR 2: `spinrack`

Fetch `~/Projects/gutter-server` after PR 1 is merged.

### Task 6: Save the reading server and start as Claude's helper

**Files:**
- Create: `macos/Runner/ReadingServer.swift`, `macos/Runner/main.swift`
- Modify: `macos/Runner/AppDelegate.swift` (remove `@main`), `macos/Runner/Keychain.swift`, `macos/scripts/check-helper.sh`, `macos/Runner.xcodeproj/project.pbxproj`
- Test: `macos/RunnerTests/ReadingServerTests.swift`

**Interfaces:**
- Produces:
  - `struct ReadingServer { init(defaults: UserDefaults, keychainService: String, dir: URL) }`
  - `save(url: String, password: String, issuesRead: Int) -> Bool`, `remove() -> Bool`, `status() -> [String: Any]` with `url`, `issuesRead`, `lastUsed` (Unix ms), each left out when unknown
  - `environment() -> [String: String]`: the table in Global Constraints
  - `Keychain.readingAccount = "LCS_READING_PASSWORD"` and `Keychain.readSilently(service:account:) -> (password: String?, status: OSStatus)`

- [x] **Step 1: Write the failing tests** with a throwaway keychain service, as `testPasswordUpdateKeepsOneItem` does:
  - `testSaveAndEnvironment`: the address and password are in `environment()`; the password isn't in UserDefaults.
  - `testNothingSaved`: no `LCS_READING_URL`.
  - `testRefusedKeychain`: an address with no readable password gives `LCS_READING_ERROR=keychain`.
  - `testStampChangesOnSaveAndGoesOnRemove`
  - `testRemoveDeletesThePassword`
  - `testFailedKeychainWriteSavesNothing`: the old address stays.
  - `testDiagnosticsLeavesOutTheReadingPassword`
- [x] **Step 2:** Run `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'`. Expected: FAIL to build.
- [x] **Step 3:** Implement. `readSilently` wraps the read in `SecKeychainSetUserInteractionAllowed(false)` and restores it: the item is in the legacy keychain. The stamp is a new UUID on every save.
- [x] **Step 4:** Write `main.swift`: when `CommandLine.arguments` contains `--claude`, set the environment, drop `GUTTER_*` variables, and `execve` the bundled helper with `-mcp`; if that fails, print one line to standard error and exit 1. Otherwise `NSApplicationMain`. This runs before any window, supervisor or Flutter engine exists.
- [x] **Step 5:** Add `-mcp` to the flags `check-helper.sh` looks for.
- [x] **Step 6:** Run the Swift tests again. Expected: PASS. Build, then check that the app still opens normally as the test copy, and that `LCS --claude </dev/null` exits without a window or a second LCS.
- [x] **Step 7:** Commit: `feat(mac): save a reading server and start as Claude's helper`

### Task 7: Check an address before saving it

**Files:**
- Create: `lib/services/reading_server.dart`
- Modify: `lib/services/mac_server.dart`, `macos/Runner/ServerChannel.swift`
- Test: `test/services/reading_server_test.dart`

**Interfaces:**
- Produces:
  - `String? normalizeReadingUrl(String input)`: null when it can't be used
  - `Future<ReadingCheck> checkReadingServer(http.Client client, String url, String password)`
  - `enum ReadingProblem { password, unreachable, notComics }` and `class ReadingCheck { final int? issuesRead; final ReadingProblem? problem; }`
  - `class MacReadingServer { final String? url; final int? issuesRead; final DateTime? lastUsed; }`
  - `MacServer.readingServer()`, `setReadingServer(String url, String password, int issuesRead)`, `removeReadingServer()`, `connectClaude()`, with channel methods of the same names

- [x] **Step 1: Write the failing tests**:
  - `normalizeReadingUrl`: `homelab:8080` and `http://homelab:8080/` give `http://homelab:8080`; `https://x.y/comics/` gives `https://x.y/comics`; empty text, `ftp://x`, `http://me:pw@x` and `http://x?a=1` give null.
  - A good server: `/healthz` first, then `/sync?since=0`; `issuesRead` counts finished progress only.
  - 401 gives `password`; a refused connection and a 10 s silence on `/healthz` give `unreachable`; HTML, 404 and a redirect give `notComics`.
- [x] **Step 2:** Run `flutter test test/services/reading_server_test.dart`. Expected: FAIL.
- [x] **Step 3:** Implement with `http.Request` and `followRedirects = false`. `/healthz` gets 10 s and no login; `/sync` gets 4 minutes.
- [x] **Step 4:** Add the channel methods, following `setComicVineKey`: a refused write is a `FlutterError`.
- [x] **Step 5:** Run it again. Expected: PASS.
- [x] **Step 6:** Commit: `feat(mac): check a reading server before saving it`

### Task 8: The extension file

**Files:**
- Create: `macos/Runner/ClaudeExtension.swift`
- Modify: `macos/Runner/ServerChannel.swift`
- Test: `macos/RunnerTests/ClaudeExtensionTests.swift`

**Interfaces:**
- Produces: `ClaudeExtension.write(app: URL, version: String, to dir: URL) throws -> URL` and `ClaudeExtension.open(_ file: URL) throws`

**Manifest:**

```json
{
  "manifest_version": "0.3",
  "name": "lcs-reading",
  "display_name": "LCS: What to read next",
  "version": "<the app's version>",
  "description": "Suggests what to read next from your own comics. Read-only.",
  "author": { "name": "LCS" },
  "server": {
    "type": "binary",
    "entry_point": "server/launch.sh",
    "mcp_config": { "command": "/bin/sh", "args": ["${__dirname}/server/launch.sh"] }
  },
  "compatibility": { "platforms": ["darwin"] }
}
```

- [x] **Step 1: Write the failing tests**:
  - `testContents`: unzipped, it has exactly those two files; the JSON parses with the values above.
  - `testHoldsNoAddressOrPassword`: with a reading server saved, neither is in any file.
  - `testLauncherQuotesThePath`: an app at `/tmp/It's $HOME "LCS".app` is started, checked by running the script against a stub executable that records its arguments: `--claude`.
  - `testLauncherSaysWhenLCSMoved`: with no app there, it exits 1 with "LCS isn't where it was. Open LCS and click Connect again." on standard error.
- [x] **Step 2:** Run the Swift tests. Expected: FAIL.
- [x] **Step 3:** Implement. Zip with `/usr/bin/ditto -c -k --norsrc`. Open with `NSWorkspace` and Claude's app (`com.anthropic.claudefordesktop`); when it isn't installed, `connectClaude` fails with code `noClaude`. When LCS runs from a disk image or a translocated path, fail with "Move LCS to your Applications folder first."
- [x] **Step 4:** Run them again. Expected: PASS.
- [x] **Step 5:** Commit: `feat(mac): make Claude's extension file`

### Task 9: The Claude section in Settings

**Files:**
- Modify: `lib/screens/mac_settings_screen.dart` (after Metadata), `CLAUDE.md`, `GLOSSARY.md`, `docs/adr/0001-lcs-is-server-first.md`, `docs/issues.md`
- Test: `test/screens/mac_settings_screen_test.dart`

**Copy:**
- Rows: "Reading server" ("Not set", else the address, with "Connected. {n} issues read.") and "Connect Claude" ("Claude asks before it installs.", then "Not used yet." or "Claude last used this {time}.").
- Dialog: title "Reading server", note "The comic server your iPad reads from. Claude will see your series, issues and reading history. They're sent to Anthropic when you ask Claude about them.", plus "The password isn't encrypted on the network." for an `http` address. Button "Check and Save", then "Checking…" with Cancel.
- Problems, in the dialog: the texts of `msgPassword` ("The reading server refused the password."), `msgUnreachable` and `msgNotComics`; a bad address says "Enter an address like http://homelab:8080."
- No Claude: "Claude isn't installed on this Mac." with a "Get Claude" button that opens `https://claude.ai/download`.

- [x] **Step 1: Write the failing tests**:
  - The section list is now six, with Claude after Metadata.
  - Connect… is disabled with nothing saved and enabled after.
  - A good check saves the trimmed address, password and count, and shows the row's text.
  - Each problem shows its text and saves nothing.
  - Cancel during a check saves nothing, even when the check then succeeds.
  - Remove clears the row and disables Connect…
  - `noClaude` shows the message, and the button opens the address.
  - No text on the screen says "Connected to Claude".
- [x] **Step 2:** Run `flutter test test/screens/mac_settings_screen_test.dart`. Expected: FAIL.
- [x] **Step 3:** Implement with the screen's own `_Row`, `_run` and `SettingsGroup`. The dialog needs two fields, so it's a new small widget beside `_AskDialog`. Refresh "last used" when the screen opens.
- [x] **Step 4:** Docs: a "Claude" bullet in CLAUDE.md, including the signing rule from the spec; "Reading server" in the glossary, defined as "The comic server that holds your reading history, which Claude reads through LCS", and the **Server** entry's "LCS never connects to anyone else's" changed to name that exception; a dated note in ADR 0001; item 9 in the tracker.
- [x] **Step 5:** Run `flutter analyze` and `flutter test`. Expected: no new notes, all pass.
- [x] **Step 6:** Commit: `feat(mac): connect Claude in Settings`, then open PR 2.

### Decided while building PR 2

Claude's calls, not Ryan's. What each costs if it's wrong is in brackets.

1. The password form warns about an unencrypted network for every `http` address, home ones included [one line of copy].
2. The row says "Save it again" when LCS can't read the saved password, and Connect… is off [one line of copy].
3. A password that can't be read back right after saving is removed, and the save fails [the user saves again].
4. Another program running as the same user could get the homelab login, as it already could LCS's own password [that login, on a Mac with such a program].
5. "Connected." is the result of the last save, not a live check [it can be out of date].
6. The extension keeps its `server/` folder, the layout Claude is known to install [none].
7. `main.swift` and the new channel cases have no automated tests; the real run covers them [a later change could break them unnoticed].

---

### Task 10: The real run

Before Step 1: the test copy's password is in a scratch keychain that Claude's own launch can't see, so its launcher is changed to pass the scratch home (CLAUDE.md, "Build & Run").

- [x] **Step 1:** Test copy of the app, with a throwaway library behind a second helper on port 18082 as the reading server. Connect Claude, ask "What should I read next?", then finish an issue on the throwaway server and ask again. Expected: the second answer knows.
- [x] **Step 2:** Stop that server and ask again. Expected: Claude says it can't reach it.
- [x] **Step 3:** Remove the reading server in Settings and ask again. Expected: Claude says it changed. Remove the test extension.

Result of steps 1 to 3 (Dec 22 2026): Claude Desktop installed the extension and started LCS's helper (twice, as it does). A separate Claude started through the installed launcher answered the questions; it suggested only unfinished comics from the library, its second answer knew about the finished issues, it said it couldn't reach a stopped server, and it recovered. After Remove, an open helper said the server changed and a new one asked for a server. An LCS with another signature got "can't read the saved password", with no prompt. The run found one bug: "last used" stayed old when Settings was open the whole time. It now refreshes on coming back to LCS. It also found an older one, in the installed LCS too: about half the test copy's relaunches stayed on "Starting" while the server ran, because the first status answer arrived after a newer update. Fixed; ten launches in a row were fine. Not tried: the question in an ordinary Claude Desktop chat (Step 5 does). The test extension is still installed; Ryan removes it before Step 4.

- [x] **Step 4:** With PR 2 merged and Ryan's yes, install LCS signed with his valid certificate. Ryan types the homelab address and password himself.
- [x] **Step 5:** Ryan asks Claude what to read next. Check with him that every suggestion is a comic he owns and hasn't finished. Note how long the first sync took and how many issues are read.

Result of steps 4 and 5 (Dec 22 2026): installed and connected to the homelab. The overview tool answered with 439 series and 193 finished issues; LCS Settings says 210 issues read. Ryan tried it in a Claude chat and said it works. The first sync wasn't timed. The new build asked for the keychain password once on its first launch, although it's signed with the same certificate.
