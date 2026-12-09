#!/usr/bin/env bash
# Review swarm: one headless Claude agent per app area. Each agent reviews its
# area, files GitHub issues (label "swarm") and opens one PR with fixes.
# Nothing is merged. Billing is your API key only.
#
#   export ANTHROPIC_API_KEY=sk-ant-...
#   tool/swarm/swarm.sh                 # all areas
#   tool/swarm/swarm.sh reader library  # some areas
#
# Knobs (env): SWARM_PARALLEL=4  SWARM_BUDGET_USD=5 (per agent)
#   SWARM_MODEL=claude-opus-5-5  SWARM_DRY_RUN=1 (print, run nothing)
# Worktrees: ../gutter-swarm/<area>. Logs: ../gutter-swarm/logs/<area>.json
# Clean up: git worktree remove ../gutter-swarm/<area>
set -euo pipefail

REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
ROOT="$(dirname "$REPO")/gutter-swarm"
PARALLEL="${SWARM_PARALLEL:-4}" # ponytail: flutter test runs contend for CPU; raise on a bigger box
BUDGET="${SWARM_BUDGET_USD:-5}"
MODEL="${SWARM_MODEL:-claude-opus-5-5}"
STAMP="$(date +%m%d)"

area_brief() {
  case "$1" in
    reader)     echo "The reader: lib/screens/reader_screen.dart, PageReader, ScrollReader, ZoomWrapper, ReaderTopBar, FilmstripScrubber, the transform/spread/pan services, PagePrefetcher, reader providers, cover_flight_route.dart. Tests: test/reader/." ;;
    library)    echo "Library tab and series detail: library_screen.dart, series_detail_screen.dart, SeriesDetailPanel, SeriesGridTile, library_view.dart (filter/sort/facets), collections, the split view on iPad." ;;
    read-tab)   echo "Read tab and queues: read_screen.dart, queues_screen.dart, queue_detail_screen.dart, readTabProvider and its shelves, arcs screens that the store build shows." ;;
    onboarding) echo "First launch and servers: onboarding_screen.dart, servers_screen.dart, ServerActions, local import (LocalImportButton, SampleComicButton, local_import.dart), the add-server forms for Gutter/Komga/Kavita/OPDS." ;;
    offline)    echo "Downloads and offline mode: downloads_screen.dart, DownloadManager, connectivityProvider, onDeviceProvider, the offline banner, dimmed tiles, outbox/SyncEngine behaviour as a user sees it." ;;
    settings)   echo "Settings, More and Pro: settings_screen.dart, more_screen.dart, proProvider, ProSheet, requirePro gates, GuidedZoomPreview, the rating prompt. Check the gates match CLAUDE.md and docs/app-store/ copy." ;;
    stats)      echo "Stats: stats_screen.dart, local_stats.dart, LocalSessionStore, fl_chart usage, the session recording path." ;;
    sources)    echo "Non-Gutter sources: KomgaClient, KavitaClient, OpdsClient, LocalClient, SourceUrls, SourceAuthClient, CoverSyncer. Focus on wrong mappings (page base, progress, ids), auth leaks to other origins, and crashes on odd server data." ;;
    *) return 1 ;;
  esac
}
ALL_AREAS=(reader library read-tab onboarding offline settings stats sources)

prompt_for() {
  cat <<EOF
You are one agent in a review swarm for Gutter, a Flutter comic reader for iPhone and iPad (repo rthaines211/gutter, public). Other agents review other areas at the same time, each in its own worktree.

Your area: $1
$(area_brief "$1")

Read CLAUDE.md first and obey it (do not dart format whole files, no flutter install, no version bump). Stay in your area; touch shared files only when a fix needs it.

1. Review. Read the code for your area. Find real faults a user would hit: bugs, crashes, wrong state, broken layouts on phone or iPad, missing accessibility labels, store-build (isStore) leaks of personal-only features, copy that is not true to the build. Prove each one from the code. No style nits, no speculative refactors. At most 6 findings.
2. File issues. For each finding, first run: gh issue list --state all --search "<key words>" --limit 10. Skip it if an issue covers it. Else: gh issue create --label swarm --label <bug|enhancement|accessibility> --title "<area>: <short claim>" --body "<what, where (file:line), how to reproduce, why it matters>". Keep the numbers.
3. Fix. Fix the findings you can fix with a small, safe diff (at most 4). Add or update a test that fails without the fix where the logic is testable. Run flutter analyze on changed files and flutter test on the related test files. Do not run the full suite. Revert any fix you cannot make pass.
4. PR. Commit on the current branch (message ends with "Co-Authored-By: Claude <noreply@anthropic.com>"), git push -u origin HEAD, then gh pr create --base main --label swarm --title "swarm/$1: <summary>" with a body that lists each fix with "Fixes #N", lists findings you filed but did not fix, says which tests ran, and ends with "🤖 Generated with [Claude Code](https://claude.com/claude-code)". If you fixed nothing, open no PR.
Never merge, never force-push, never push to main, never close issues.
End with one line: PR url (or "no PR") and the issue numbers you filed.
EOF
}

run_area() {
  local area="$1" dir="$ROOT/$1" branch="swarm/$1-$STAMP"
  area_brief "$area" >/dev/null || { echo "unknown area: $area" >&2; return 1; }
  if [[ -n "${SWARM_DRY_RUN:-}" ]]; then
    echo "== $area -> $dir ($branch)"; prompt_for "$area" | head -3; return 0
  fi
  [[ -d "$dir" ]] || { echo "FAIL  $area (no worktree)"; return 1; }
  (cd "$dir" && flutter pub get >/dev/null 2>&1 || true)
  echo "start $area"
  # API key only: drop proxy/OAuth vars a Claude session may have exported.
  (cd "$dir" && env -u ANTHROPIC_BASE_URL -u CLAUDE_CODE_OAUTH_TOKEN -u ANTHROPIC_AUTH_TOKEN \
    claude -p "$(prompt_for "$area")" \
      --model "$MODEL" \
      --max-budget-usd "$BUDGET" \
      --permission-mode acceptEdits \
      --allowedTools "Read" "Edit" "Write" "Glob" "Grep" "Bash(git:*)" "Bash(gh:*)" "Bash(flutter:*)" "Bash(dart:*)" "Bash(ls:*)" "Bash(cat:*)" "Bash(grep:*)" "Bash(sed:*)" "Bash(head:*)" "Bash(tail:*)" "Bash(wc:*)" "Bash(find:*)" \
      --disallowedTools "Bash(git push --force:*)" "Bash(git push -f:*)" "Bash(gh pr merge:*)" "Bash(flutter install:*)" \
      --output-format json \
    > "$ROOT/logs/$area.json" 2> "$ROOT/logs/$area.err") \
    && echo "done  $area: \$$(jq -r '.total_cost_usd*100|round/100' "$ROOT/logs/$area.json" 2>/dev/null) $(jq -r '.result // empty' "$ROOT/logs/$area.json" 2>/dev/null | grep -Eo 'https://github.com/[^ )]+/pull/[0-9]+' | tail -1)" \
    || echo "FAIL  $area (see $ROOT/logs/$area.json)"
}
export -f run_area area_brief prompt_for
export REPO ROOT BUDGET MODEL STAMP

[[ -n "${SWARM_DRY_RUN:-}" || -n "${ANTHROPIC_API_KEY:-}" ]] || { echo "set ANTHROPIC_API_KEY first" >&2; exit 1; }
for t in git gh claude flutter jq; do command -v "$t" >/dev/null || { echo "missing: $t" >&2; exit 1; }; done
mkdir -p "$ROOT/logs"
if [[ -z "${SWARM_DRY_RUN:-}" ]]; then
  # claude hangs silently at startup (0% CPU) while the login keychain is locked.
  security show-keychain-info ~/Library/Keychains/login.keychain-db >/dev/null 2>&1 \
    || { echo "login keychain is locked: security unlock-keychain ~/Library/Keychains/login.keychain-db" >&2; exit 1; }
  git -C "$REPO" fetch -q origin main
  gh label create swarm --color 5319e7 --description "Found by the review swarm" --force >/dev/null
fi

areas=("$@"); [[ ${#areas[@]} -gt 0 ]] || areas=("${ALL_AREAS[@]}")
# Worktrees one at a time: parallel `worktree add` races on .git/config.lock.
if [[ -z "${SWARM_DRY_RUN:-}" ]]; then
  for a in "${areas[@]}"; do
    d="$ROOT/$a" b="swarm/$a-$STAMP"
    [[ -d "$d" ]] && continue
    if git -C "$REPO" show-ref -q --verify "refs/heads/$b"; then
      git -C "$REPO" worktree add -q "$d" "$b"
    else
      git -C "$REPO" worktree add -q -b "$b" "$d" origin/main
    fi
  done
fi
printf '%s\n' "${areas[@]}" | xargs -P "$PARALLEL" -I{} bash -c 'run_area "$1"' _ {}
echo "Review: gh pr list --label swarm ; gh issue list --label swarm"
