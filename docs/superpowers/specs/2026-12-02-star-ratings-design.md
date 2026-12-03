# Personal star ratings — design

Date: 2026-12-02. Status: draft, waiting for approval.

## Intent

The reader gives each finished issue a 1–5 star rating for themselves (not the
App Store). Ratings are a personal reading log that the app uses: on issue and
series views, to sort and filter the Library, and on the Stats screen. A
Settings switch turns the end-of-issue prompt off.

## Decisions (made by the user)

- **The issue gets the rating.** The series score is the average of its rated issues.
- **Ratings are used in four places:** sort/filter the Library, show stars on issues and series, Stats, and the stored record.
- **Ratings sync through the Gutter server.** Other source types (Komga, Kavita, OPDS, local) keep ratings on the device only.
- **The prompt is on by default** and can be turned off in Settings.
- **Free for everyone.** No `requirePro` gate.
- **Approach A:** a separate ratings table and endpoint. The table is separate like Queues, but the conflict rule is the progress `read_at` pattern (Queues have no conflict rule). A rating is not part of the progress record.

## Goals

- **Rate on the end card:** the end card (`lib/widgets/end_card.dart`) shows 5 stars. One tap saves the rating, and a second tap on the same star clears it. You do not have to rate.
- **Ratings persist:** a rating stays when you mark the issue unread, re-read it or download it again.
- **Ratings sync:** a rating on the iPad shows on the iPhone after sync (Gutter server only).
- **Change a rating later:** you can change a rating outside the reader.

## Non-goals

- Half stars, written reviews, or a rating for the series itself.
- Writing ratings to Kavita, Komga or ComicInfo.xml.
- Using ratings for recommendations.

## Anti-goals

- The rating prompt must not delay or block Next issue / Back to series / Close.
- The rating prompt and Apple's review dialog (`ReviewPrompt.maybeAsk`) must
  not show at the same time. Today Apple's dialog fires right after the tap on
  Close (after the pop) or Next issue (before the next reader is pushed), so it
  never overlaps the end card. Keep it that way: save the rating on the star tap,
  not on leave.
- If the switch is off, no star UI shows on the end card.

## Approaches considered

- **A. Separate ratings table and endpoint (chosen).** A rating stays after mark unread (mark unread deletes the progress record). You can rate an issue that has no progress. Needs more backend work.
- **B. A rating field on the progress record.** This reuses the progress outbox and sync, but `DELETE /reading/batch` (mark unread) would delete the rating, and you cannot rate an issue with no progress. Rejected.
- **C. Write the rating to ComicInfo.xml through writeback.** That field holds the community rating, not a personal one, and the change rewrites the files. Dropped.

## Design

### Server (gutter-server)

- Table `ratings(comic_id TEXT PRIMARY KEY, stars INTEGER CHECK (stars BETWEEN 0 AND 5), rated_at INTEGER, updated_at TIMESTAMP)`. Two clocks, like progress (`read_at` vs `updated_at`, `store/progress.go`, `store/sync.go`): `rated_at` (unix ms) comes from the client and is used only for the conflict check. The server sets `updated_at`, and `/sync` filters on it. A replayed outbox entry or a device with a slow clock still reaches the other devices. `stars = 0` is the tombstone. *(Claude's call.)*
- `PUT /ratings/{comicId}` with body `{stars, rated_at}`. To clear a rating, send `stars: 0`. Use no DELETE route.
  - The newer write wins. The server returns 409 when `rated_at` is not newer than the stored `rated_at`. The outbox drops a 409 as resolved, the same as `PUT /reading/{id}` does now.
  - The `stars = 0` row stays as a tombstone, so a delta sync deletes the rating on other devices and an old PUT cannot bring it back.
- `/sync` adds `ratings`: the rows whose server `updated_at` is after `since`, tombstones included. Do not copy the Queues full-id-list pruning. Tombstones do that job.
- Ratings are keyed by comic id, so a comic that the scanner removes keeps an orphan row. That is harmless.

### App: storage

- New mirror table `RatingRows(comicId PK, stars int, updatedAt text RFC3339)`, with a drift schema bump from 9 to 10. Regenerate with `--force-jit` (see the build_runner AOT hang memory).
- `SyncEngine` pull: apply `ratings` from `/sync`. Newer `updatedAt` wins, and a tombstone deletes the row.
- Write path (follows the progress rule: local first): write the mirror row, then PUT to the server. If the PUT fails, put it in the outbox (`SyncQueue`).
- **Older Gutter servers** (self-hosters update late): when the `/sync` response has no `ratings` key, the server has no `/ratings` endpoint. The app then keeps ratings on the device only and does not send them to the server, because the outbox drops a 404 with no warning. The first sync that has a `ratings` key uploads every local rating once, and newer-wins settles any conflict. *(Claude's call.)*
- Non-Gutter sources: the write goes only to the mirror. The pull for those sources must not delete local ratings. Their `fetchSync` has no `ratings` key, so treat a missing key as "no change", not "empty".
- Forget-server already deletes `mirror_<id>.sqlite`, so the ratings go with it. That is expected.

### App: setting

- The `ratingPrompt` bool in reader settings, default true, in Settings under the reader section, labelled "Rate issues when finished".
- Treat it as a local preference (shared_preferences), because ratings must also work on sources without server settings. *(Builder's call: if `ReaderSettings` already syncs a field like this one, either place is fine.)*
- The switch hides only the end-card prompt. The stars on issue rows and in series detail stay, because they show data that already exists.

### App: UI

- **End card:** a star row under the completion check. If the issue already has a rating, show it. Saving gives `selectionClick()` haptics.
- **Issue rows (series detail):** small filled stars after the title for rated issues. Add a "Rate" item to the existing long-press `showIssueActionSheet`. It opens 5 stars and Clear. In the grid view (`issue_grid_view.dart`), show a small star badge on the cover. *(Claude's call.)*
- **Series detail header:** the average to one decimal place and the number of rated issues, for example "★ 4.2 · 7 rated". Hide it when no issue is rated.
- **Library:** sort "Rating" (series average, highest first, unrated last) and filter "Rated ★ N+" in the filter chip bar. N is a whole star from 1 to 5, matched against the series average (4+ matches 4.0 and higher). Unrated series never match. *(Claude's call.)* Compute both locally in `library_view.dart`, like the other sorts.
- **Stats:** a "Ratings" card with the number of rated issues, the average rating, a 1–5 star distribution (fl_chart bar) and the top 5 series by average (at least 2 rated issues). Stats is a Pro screen. The card is inside it and does not add a new gate.
- **Offline:** everything works, because it reads from the mirror.

## Constraints

- Follow the Riverpod 3 rules in CLAUDE.md. A rating provider streams from the mirror, like `readTabProvider`.
- Keep the store copy in `docs/app-store/` true. Adding a ratings line is optional and not part of this work.
- Do not run `dart format` on whole files.

## Left to the builder

- The exact star widget, sizes and colours (use the end card's on-scrim colours there).
- The provider and file names.
- Whether the outbox entry reuses the generic `SyncQueue` request shape or adds a new kind.
- Test layout. At least: the mirror upsert/tombstone logic, the 409 and newer-wins rule on the server, the library sort/filter by rating, and the end-card prompt hidden when the switch is off.
