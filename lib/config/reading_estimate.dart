/// Average reading speed: 0.5 minutes per comic page.
/// The one pace for every estimate in the app: the resume hero card, the
/// next-up card, the TO FINISH tile, the series header and the reader's
/// subtitle all format through [formatReadingTime].
const double kMinutesPerPage = 0.5;

/// Pages assumed for an issue whose page count isn't known yet (the archive
/// hasn't been opened). 24 pages is a typical single issue.
const int kTypicalIssuePages = 24;

/// Formats a page count as a reading time, with no "left" suffix.
///
/// Returns an empty string for 0 or fewer pages. Under an hour it reads in
/// minutes ("45 min"), from an hour on in hours and minutes ("2h 5m", or
/// "2h" on the hour), the same style as the Stats screen. Minutes round up,
/// so one page reads "1 min".
///
/// Examples:
/// - 0 pages → ""
/// - 6 pages → "3 min"
/// - 120 pages → "1h"
/// - 288 pages → "2h 24m"
String formatReadingTime(int pages) {
  if (pages <= 0) return '';
  final totalMinutes = (pages * kMinutesPerPage).ceil();
  if (totalMinutes < 60) return '$totalMinutes min';
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  return minutes == 0 ? '${hours}h' : '${hours}h ${minutes}m';
}

/// [formatReadingTime] with a "left" suffix ("3 min left", "2h 24m left"),
/// or an empty string for 0 or fewer pages.
String formatMinutesLeft(int pages) {
  final time = formatReadingTime(pages);
  return time.isEmpty ? '' : '$time left';
}
