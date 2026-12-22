/// Reading pace used until the reader has enough sessions of their own:
/// 30 seconds a page, a fair middle for Western comics.
const double kDefaultSecondsPerPage = 30;

/// Pages assumed for an issue whose page count isn't known yet (the archive
/// hasn't been opened). 24 pages is a typical single issue.
const int kTypicalIssuePages = 24;

/// Formats a page count as a reading time, with no "left" suffix.
///
/// [secondsPerPage] is the reader's pace (`readingPaceProvider`), so every
/// estimate in the app agrees: the resume hero card, the next-up card, the
/// TO FINISH tile, the series header and the reader's subtitle.
///
/// Returns an empty string for 0 or fewer pages. Under an hour it reads in
/// minutes ("45 min"), from an hour on in hours and minutes ("2h 5m", or
/// "2h" on the hour), the same style as the Stats screen. Minutes round up,
/// so one page reads "1 min".
///
/// Examples at 30 s/page:
/// - 0 pages → ""
/// - 6 pages → "3 min"
/// - 120 pages → "1h"
/// - 288 pages → "2h 24m"
String formatReadingTime(int pages,
    {double secondsPerPage = kDefaultSecondsPerPage}) {
  if (pages <= 0) return '';
  // Whole seconds first, so 6 pages at 30 s reads 3 min, not 3.0000001.
  final totalSeconds = (pages * secondsPerPage).round();
  final totalMinutes = (totalSeconds / 60).ceil().clamp(1, 1 << 30);
  if (totalMinutes < 60) return '$totalMinutes min';
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  return minutes == 0 ? '${hours}h' : '${hours}h ${minutes}m';
}

/// [formatReadingTime] with a "left" suffix ("3 min left", "2h 24m left"),
/// or an empty string for 0 or fewer pages.
String formatMinutesLeft(int pages,
    {double secondsPerPage = kDefaultSecondsPerPage}) {
  final time = formatReadingTime(pages, secondsPerPage: secondsPerPage);
  return time.isEmpty ? '' : '$time left';
}

/// One recorded reading session, as the pace sees it.
typedef PaceSample = ({DateTime startedAt, int pagesRead, int durationS});

/// Sessions shorter than this many pages say little about pace (a peek, or
/// paging back and forth, which records as net movement).
const int kPaceMinPages = 3;

/// Sessions shorter than this many seconds are dropped.
const int kPaceMinSeconds = 30;

/// Per-session pace outside this range is a flip-through or a session left
/// open, not reading.
const double kPaceSampleMin = 4, kPaceSampleMax = 180;

/// Only the most recent sessions count, so the pace follows the reader.
const int kPaceRecentSessions = 30;

/// Enough data to trust: this many qualifying sessions and pages.
const int kPaceMinSessions = 5, kPaceMinTotalPages = 100;

/// The learned pace is kept inside this range.
const double kPaceFloor = 8, kPaceCeiling = 90;

/// The reader's own pace in seconds per page: the median of their recent
/// sessions, or null when there isn't enough data yet (then the app uses
/// [kDefaultSecondsPerPage]).
double? paceFromSessions(Iterable<PaceSample> sessions) {
  final usable = sessions
      .where((s) => s.pagesRead >= kPaceMinPages && s.durationS >= kPaceMinSeconds)
      .where((s) {
        final pace = s.durationS / s.pagesRead;
        return pace >= kPaceSampleMin && pace <= kPaceSampleMax;
      })
      .toList()
    ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  final recent = usable.take(kPaceRecentSessions).toList();
  final pages = recent.fold<int>(0, (sum, s) => sum + s.pagesRead);
  if (recent.length < kPaceMinSessions || pages < kPaceMinTotalPages) {
    return null;
  }
  final paces = [for (final s in recent) s.durationS / s.pagesRead]..sort();
  final mid = paces.length ~/ 2;
  final median =
      paces.length.isOdd ? paces[mid] : (paces[mid - 1] + paces[mid]) / 2;
  return median.clamp(kPaceFloor, kPaceCeiling).toDouble();
}
