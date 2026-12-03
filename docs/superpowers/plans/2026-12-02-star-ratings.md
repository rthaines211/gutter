# Personal Star Ratings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 1–5 star personal ratings per issue, given on the end card, synced through the Gutter server, shown on issues/series, used by Library sort/filter and Stats.

**Architecture:** Server gets a `ratings` table (client `rated_at` for newer-wins, server `updated_at` for delta sync, `stars = 0` = tombstone), `PUT /ratings/{comicId}`, and a `ratings` array in `/sync`. The app adds a `RatingRows` mirror table, applies `ratings` from `/sync`, and writes local-first through a `RatingActions` class that enqueues a `rating` outbox entry only for Gutter servers that sent a `ratings` key.

**Tech Stack:** Go + SQLite (gutter-server), Flutter + Riverpod 3 + drift + fl_chart (gutter).

**Spec:** `docs/superpowers/specs/2026-12-02-star-ratings-design.md`

## Global Constraints

- Stars are integers 1–5; `0` only on the wire/server as the cleared tombstone. No half stars.
- Free: no `requirePro` call anywhere in this feature. The Stats card lives inside the existing (Pro) Stats screen.
- Prompt switch: pref key `rating_prompt`, default **true**, label "Rate issues when finished", in Settings → Library section.
- Drift codegen: `dart run build_runner build --delete-conflicting-outputs --force-jit` (AOT hangs).
- Riverpod 3: no `StateProvider`; `.value` not `valueOrNull`.
- Don't `dart format` whole files.
- Server branch: `feat/star-ratings` in `/Users/ryanhaines/projects/gutter-server`. App branch: `feat/star-ratings` (exists, spec committed).

## Review Focus

1. **Outbox replay after hours offline** — a rating queued while offline must still reach other devices: the server filters `/sync` on its own `updated_at`, not `rated_at`. Test: Task 1 `TestRatingSyncUsesServerClock`.
2. **Clear then old write** — after clearing on device A, a delayed older PUT from device B must 409, not revive the rating. Test: Task 1 `TestRatingClearIsTombstone`.
3. **Pull while a rating is pending** — a pull must not overwrite a rating still in the outbox. Test: Task 3 `applySync skips protected rating`.
4. **Komga/Kavita/OPDS/local sync** — their `fetchSync` has no `ratings` key; local ratings must survive. Test: Task 3 `null ratings leaves local rows`.
5. **Mark unread** — deleting progress must not touch the rating. Test: Task 3 `rating survives progress delete`.

---

### Task 1: Server — ratings store, handler, route

**Files (gutter-server):**
- Modify: `store/db.go` (schema block near `CREATE TABLE IF NOT EXISTS queues`, line ~132)
- Create: `store/ratings.go`, `store/ratings_test.go`
- Create: `server/ratings.go`, `server/ratings_test.go`
- Modify: `server/router.go` (~line 129, next to queues), `server/routes.go` (~line 66, docs list)

**Interfaces:**
- Produces (store): `type Rating struct { ComicID string \`json:"comic_id"\`; Stars int \`json:"stars"\`; RatedAt int64 \`json:"rated_at"\`; UpdatedAt time.Time \`json:"updated_at"\` }`, `func (s *Store) UpsertRating(r Rating) error` (returns `ErrStaleWrite` when not newer), `func (s *Store) ListRatingsUpdatedSince(sinceUnixSec int64) ([]Rating, error)`.
- Produces (HTTP): `PUT /ratings/{id}` body `{"stars":0..5,"rated_at":<unix ms>}` → 204; 400 on stars outside 0–5 or missing/zero `rated_at`; 409 on stale.

- [ ] **Step 1: Write failing store tests** in `store/ratings_test.go`:
  - `TestRatingUpsertNewerWins`: upsert {c1, 4, 1000} then {c1, 2, 900} → second returns `ErrStaleWrite`; list shows stars 4. Then {c1, 5, 1100} → nil; stars 5.
  - `TestRatingClearIsTombstone`: upsert {c1,4,1000}, {c1,0,1100}; list contains c1 with stars 0; upsert {c1,3,1050} → `ErrStaleWrite`.
  - `TestRatingSyncUsesServerClock`: upsert {c1,4,rated_at = 1 (year 1970)}; `ListRatingsUpdatedSince(now-60)` includes c1.
- [ ] **Step 2:** `go test ./store -run Rating` → FAIL (undefined).
- [ ] **Step 3:** Add table `ratings(comic_id TEXT PRIMARY KEY, stars INTEGER NOT NULL CHECK (stars BETWEEN 0 AND 5), rated_at INTEGER NOT NULL, updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP)` to `store/db.go`; implement `store/ratings.go` with the same `INSERT … ON CONFLICT DO UPDATE … WHERE excluded.rated_at > ratings.rated_at` + `RowsAffected()==0 → ErrStaleWrite` shape as `UpsertProgress` (`store/progress.go:28`), and `ListRatingsUpdatedSince` with the same `strftime('%s', updated_at)` filter as `ListProgressUpdatedSince`.
- [ ] **Step 4:** `go test ./store -run Rating` → PASS.
- [ ] **Step 5: Write failing handler test** `server/ratings_test.go` `TestPutRating` using `newTestServer(t)` like `server/queues_test.go`: PUT `/ratings/c1` `{"stars":4,"rated_at":1000}` → 204; same with `rated_at 900` → 409; `{"stars":6,"rated_at":2000}` → 400; `{"stars":3}` → 400.
- [ ] **Step 6:** `go test ./server -run TestPutRating` → FAIL.
- [ ] **Step 7:** Implement `func (s *Server) HandlePutRating(w http.ResponseWriter, r *http.Request)` in `server/ratings.go` (mirror `HandlePutReading`'s 409 mapping); register `{"PUT /ratings/{id}", s.HandlePutRating}` in `router.go` and a `{"PUT", "/ratings/{id}", "Ratings", "Set or clear a personal issue rating"}` row in `routes.go`.
- [ ] **Step 8:** `go test ./...` → PASS.
- [ ] **Step 9:** Commit `feat(ratings): ratings table and PUT /ratings/{id}`.

### Task 2: Server — ratings in `/sync`

**Files:** Modify `server/sync.go` (response struct ~line 42, `HandleSync` ~line 179/239); test in `server/sync_test.go` (or create `server/ratings_sync_test.go`).

**Interfaces:**
- Consumes: `Store.ListRatingsUpdatedSince` (Task 1).
- Produces: `/sync` JSON key `"ratings": [{"comic_id","stars","rated_at"}]`, **always present** (empty array `[]`, never `null`/omitted) — the app treats the key's presence as "server supports ratings".

- [ ] **Step 1: Failing test** `TestSyncIncludesRatings`: PUT a rating, GET `/sync?since=0` → `ratings` has c1 stars 4; on a server with no ratings, raw body contains `"ratings":[]`.
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** Add `Ratings []store.Rating \`json:"ratings"\`` (init to `[]store.Rating{}` so it never encodes `null`), fill from `ListRatingsUpdatedSince(since)` with the same `since` used for progress.
- [ ] **Step 4:** `go test ./...` → PASS.
- [ ] **Step 5:** Commit `feat(ratings): send changed ratings in /sync`. Open PR on gutter-server.

### Task 3: App — mirror table and sync apply

**Files:**
- Modify: `lib/models/sync_response.dart` (add field)
- Modify: `lib/services/mirror/mirror_database.dart` (table, `schemaVersion` 9→10 + migration `createTable(ratingRows)`, `applySync`, new methods), regen `mirror_database.g.dart`
- Modify: `lib/services/mirror/sync_engine.dart` (~line 88: collect pending `rating` comic ids, pass to `applySync`)
- Test: create `test/mirror_ratings_test.dart` (copy setup from `test/mirror_queues_test.dart`)

**Interfaces:**
- Produces:
  - `SyncResponse.ratings`: `List<Map<String, dynamic>>?` — `null` when the JSON has no `ratings` key; constructor default `null` (so Komga/Kavita/OPDS/local `fetchSync` need no change).
  - Table `RatingRows { TextColumn comicId (PK); IntColumn stars; TextColumn updatedAt /* RFC3339 UTC, from rated_at */ }`.
  - `MirrorDatabase.applySync(..., {Set<String> protectedRatingIds = const {}})`.
  - `Future<void> setRatingLocal(String comicId, int stars, DateTime ratedAt)` — `stars == 0` deletes the row.
  - `Stream<Map<String, int>> watchRatings()` (comicId → stars).
  - `Future<List<({String comicId, int stars, DateTime ratedAt})>> allRatings()`.
  - `Future<bool> ratingsSupported()` / `Future<void> setRatingsSupported(bool)` — stored in `SyncState` key `ratings_supported`.

- [ ] **Step 1: Failing tests** in `test/mirror_ratings_test.dart`:
  - `applySync upserts and tombstones`: ratings `[{c1,4,1000},{c2,3,1000}]` → `watchRatings().first == {c1:4, c2:3}`; then `[{c1,0,2000}]` → `{c2:3}`.
  - `applySync keeps newer local`: `setRatingLocal(c1,5,ms 3000)`, apply `{c1,2,1000}` → c1 stays 5.
  - `applySync skips protected rating`: apply `{c1,1,9000}` with `protectedRatingIds:{c1}` after local 5 → stays 5.
  - `null ratings leaves local rows`: local c1=4, apply `SyncResponse(... ratings: null)` → still 4.
  - `rating survives progress delete`: local c1=4, apply a response whose `progressIds` omits c1 → rating still 4.
  - `SyncResponse.fromJson`: no key → `ratings == null`; `"ratings": []` → `[]`.
- [ ] **Step 2:** `flutter test test/mirror_ratings_test.dart` → FAIL.
- [ ] **Step 3:** Implement the above; in `applySync`, when `resp.ratings != null`: for each, skip protected, compare `rated_at` (ms) to the local row's `updatedAt`, apply only when newer. In `SyncEngine`, add `case 'rating':` collecting `payload['comic_id']` into `pendingRatings`, pass as `protectedRatingIds`. Regen drift with `--force-jit`.
- [ ] **Step 4:** `flutter test test/mirror_ratings_test.dart test/mirror_queues_test.dart` → PASS.
- [ ] **Step 5:** Commit `feat(ratings): mirror table and /sync apply`.

### Task 4: App — RatingActions, outbox replay, capability backfill

**Files:**
- Modify: `lib/services/api_client.dart` (add `putRating`)
- Modify: `lib/services/sync_queue_drainer.dart` (`_replay`, ~line 118)
- Modify: `lib/services/mirror/sync_engine.dart` (after `applySync`: capability flag + backfill)
- Create: `lib/providers/rating_provider.dart`
- Test: create `test/rating_actions_test.dart`; extend `test/sync_queue_drainer_test.dart`

**Interfaces:**
- Consumes: Task 3 methods.
- Produces:
  - `Future<void> ApiClient.putRating(String comicId, int stars, int ratedAtMs)` → `PUT /ratings/$comicId`.
  - Outbox entry `{'type': 'rating', 'payload': {'comic_id': String, 'stars': int, 'rated_at': int}}`. Replay uses the payload's `rated_at`, not `queued_at`.
  - `final ratingsProvider = StreamProvider<Map<String, int>>` (from `watchRatings`).
  - `final ratingActionsProvider = Provider<RatingActions>`; `class RatingActions { Future<void> rate(String comicId, int stars); Future<void> clear(String comicId); }` — writes mirror, then enqueues + nudges `syncEngine.sync()` **only if** `isCustomSourceProvider` and `db.ratingsSupported()`.
  - SyncEngine: when `resp.ratings != null` and `ratingsSupported()` was false → `setRatingsSupported(true)` and enqueue one `rating` entry per `allRatings()` row. When `resp.ratings == null` on a Gutter server → `setRatingsSupported(false)`.

- [ ] **Step 1: Failing tests** `test/rating_actions_test.dart` (fake outbox/sync like `test/queue_actions_test.dart`):
  - `rate writes mirror and enqueues when supported`: supported=true, custom=true → mirror c1=4, outbox has one `rating` entry with stars 4.
  - `rate stays local when unsupported`: supported=false → mirror c1=4, outbox empty.
  - `rate stays local on non-Gutter source`: custom=false → outbox empty.
  - `clear enqueues stars 0`.
  - `first ratings key backfills`: local c1=4,c2=2, supported=false, sync responds `ratings: []` → supported=true, outbox has 2 `rating` entries; a second sync adds none.
  - Drainer: `rating entry calls putRating with payload rated_at`; a 409 is dropped (existing 4xx rule).
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test test/rating_actions_test.dart test/sync_queue_drainer_test.dart test/queue_drainer_test.dart` → PASS.
- [ ] **Step 5:** Commit `feat(ratings): local-first rating writes and outbox replay`.

### Task 5: App — prompt setting and end-card stars

**Files:**
- Modify: `lib/providers/rating_provider.dart` (pref notifier)
- Create: `lib/widgets/star_rating.dart` (shared row of 5 tappable stars)
- Modify: `lib/widgets/end_card.dart` (+ `end_card_page.dart` builder params), `lib/screens/reader_screen.dart` (~line 1586 `buildEndCardPageBuilder` call)
- Modify: `lib/screens/settings_screen.dart` (Library `_Section`, ~line 166, add a `_ToggleRow`)
- Test: create `test/widgets/end_card_rating_test.dart`

**Interfaces:**
- Produces:
  - `final ratingPromptProvider = NotifierProvider<RatingPromptNotifier, bool>`; `RatingPromptNotifier` copies `AutoCleanupNotifier` (`lib/providers/download_provider.dart:202`) with key `rating_prompt`, default `true`, `Future<void> set(bool on)`.
  - `class StarRating extends StatelessWidget { const StarRating({required int stars, required ValueChanged<int> onChanged, double size = 28, Color? color}); }` — tap star N → `onChanged(N)`; tap the current star → `onChanged(0)`; each star has a `Semantics` label "N stars", keys `Key('star_$n')`.
  - `EndCard` new optional params `int? rating`, `ValueChanged<int>? onRate`; stars render (under the completion check, on-scrim colours) only when `onRate != null`. Reader passes `onRate` only when `ratingPromptProvider` is true; `onRate` calls `RatingActions.rate`/`clear` and `HapticFeedback.selectionClick()`. Stars are saved on tap, never on leave.

- [ ] **Step 1: Failing tests:** `stars hidden when onRate null` (no `Key('star_1')`); `tap star 4 calls onRate(4)`; `tap current star clears` (rating 4, tap star_4 → 0); `StarRating` shows 3 filled icons for stars 3.
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** Implement widgets, wiring and the Settings toggle ("Rate issues when finished").
- [ ] **Step 4:** `flutter test test/widgets/end_card_rating_test.dart test/reader` → PASS.
- [ ] **Step 5:** Commit `feat(ratings): rate on the end card; Settings switch`.

### Task 6: App — stars on issues and series detail

**Files:**
- Modify: `lib/widgets/series_detail_panel.dart` (issue rows ~lines 494/556; header), `lib/widgets/series_action_sheet.dart` (`showIssueActionSheet`, add "Rate"), `lib/widgets/issue_grid_view.dart` (cover badge)
- Test: create `test/widgets/issue_rating_display_test.dart`

**Interfaces:**
- Consumes: `ratingsProvider`, `ratingActionsProvider`, `StarRating`.
- Produces: `String? seriesRatingLabel(Iterable<int> stars)` in `lib/providers/rating_provider.dart` → `null` when empty, else `'★ ${avg.toStringAsFixed(1)} · $n rated'`.

- [ ] **Step 1: Failing tests:** `seriesRatingLabel([5,4,4]) == '★ 4.3 · 3 rated'`; `seriesRatingLabel([]) == null`; widget: an issue row with rating 3 shows `Key('issue_rating_<id>')`; the action sheet contains "Rate", which opens a sheet with `StarRating` and a "Clear" button. (Override `issueCoverPathsProvider` with `Stream.value(const {})`.)
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** Implement. Header shows the label only when non-null. Grid badge: small star + number on the cover corner.
- [ ] **Step 4:** run → PASS.
- [ ] **Step 5:** Commit `feat(ratings): show and edit ratings in series detail`.

### Task 7: App — Library sort and filter by rating

**Files:**
- Modify: `lib/services/mirror/mirror_database.dart` (`MirrorSeries` + `watchLibrary` subqueries, `readsFrom` adds `ratingRows`)
- Modify: `lib/models/library_filter.dart` (`int? minRating` + `copyWith`, with a way to clear it)
- Modify: `lib/services/mirror/library_view.dart` (`applyLibraryFilter`)
- Modify: the sort picker sheet and filter chip bar (find via `grep -rn "'issue_count'" lib/widgets lib/screens`)
- Test: extend the existing library_view test (`grep -rln applyLibraryFilter test`) or create `test/services/library_rating_test.dart`

**Interfaces:**
- Produces: `MirrorSeries.avgRating` (`double?`, null when no rated issue) and `MirrorSeries.ratedCount` (`int`); sort key `'rating'` (label "Rating"); `LibraryFilter.minRating` (`int?`, 1–5, chip label "★ N+").

- [ ] **Step 1: Failing tests:**
  - `sort rating desc puts unrated last`: A avg 4.5, B avg 3.0, C unrated, order desc → [A, B, C]; order asc → [B, A, C] (unrated last in both, like `recently_read`).
  - `minRating 4 keeps avg ≥ 4.0`: A 4.0, B 3.9, C unrated → [A].
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** Implement; `avg_rating` = `AVG(r.stars)` and `rated_count` = `COUNT(r.stars)` over `issue_rows i JOIN rating_rows r ON r.comic_id = i.id WHERE i.series_id = s.id`.
- [ ] **Step 4:** run plus existing library tests → PASS.
- [ ] **Step 5:** Commit `feat(ratings): sort and filter the Library by rating`.

### Task 8: App — Stats "Ratings" card

**Files:**
- Modify: `lib/providers/rating_provider.dart` (pure summary function)
- Create: `lib/widgets/stats/ratings_card.dart` (or next to the existing stats cards — follow where `stats_screen.dart` builds its cards)
- Modify: `lib/screens/stats_screen.dart`
- Test: create `test/providers/rating_summary_test.dart`

**Interfaces:**
- Produces: `RatingSummary summarizeRatings(Map<String, int> ratings, Map<String, String> comicToSeries, Map<String, String> seriesNames)` with `count`, `average` (double), `distribution` (`List<int>` length 5, index 0 = 1★), `topSeries` (`List<({String name, double avg, int n})>`, top 5 by avg, ties by n desc, only series with n ≥ 2). Card hidden when `count == 0`.

- [ ] **Step 1: Failing test:** ratings {a1:5,a2:4,b1:2,b2:2,c1:5} with a*, b*, c* in series A, B, C → count 5, average 3.6, distribution [0,2,0,1,2], topSeries [A 4.5 (2), B 2.0 (2)] (C excluded, n = 1).
- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3:** Implement the function and card (fl_chart `BarChart` for the distribution, a list for the top series). The card works from mirror data, so it works for every source.
- [ ] **Step 4:** `flutter test` (full suite; the known flakes are listed in CLAUDE.md) → PASS.
- [ ] **Step 5:** Commit `feat(ratings): Ratings card on Stats`. Open the app PR.
