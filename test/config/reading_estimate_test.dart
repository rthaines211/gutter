import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/reading_estimate.dart';

void main() {
  group('reading_estimate', () {
    test('default pace is 30 seconds a page', () {
      expect(kDefaultSecondsPerPage, 30);
    });

    group('formatReadingTime', () {
      test('zero or negative pages return an empty string', () {
        expect(formatReadingTime(0), '');
        expect(formatReadingTime(-3), '');
      });

      test('under an hour reads in minutes, rounded up', () {
        expect(formatReadingTime(1), '1 min');
        expect(formatReadingTime(6), '3 min');
        expect(formatReadingTime(118), '59 min');
        expect(formatReadingTime(119), '1h');
      });

      test('an hour or more reads in hours and minutes', () {
        expect(formatReadingTime(120), '1h');
        expect(formatReadingTime(122), '1h 1m');
        expect(formatReadingTime(240), '2h');
        expect(formatReadingTime(241), '2h 1m');
        expect(formatReadingTime(288), '2h 24m');
      });

      test('a huge omnibus stays readable', () {
        expect(formatReadingTime(1728), '14h 24m');
      });
    });

    group('formatReadingTime at a learned pace', () {
      test('scales with seconds per page', () {
        expect(formatReadingTime(22, secondsPerPage: 20), '8 min');
        expect(formatReadingTime(288, secondsPerPage: 15), '1h 12m');
        expect(formatReadingTime(288, secondsPerPage: 45), '3h 36m');
      });

      test('a fractional pace still lands on whole minutes', () {
        // 60 pages at 12.5 s = 750 s = 12.5 min -> 13 min.
        expect(formatReadingTime(60, secondsPerPage: 12.5), '13 min');
      });
    });

    group('paceFromSessions', () {
      final t0 = DateTime(2026, 12, 1);
      PaceSample s(int pages, int seconds, {int day = 0}) =>
          (startedAt: t0.add(Duration(days: day)), pagesRead: pages, durationS: seconds);

      test('too little data returns null', () {
        expect(paceFromSessions(const []), isNull);
        // 4 sessions, not 5.
        expect(paceFromSessions([for (var i = 0; i < 4; i++) s(30, 600, day: i)]), isNull);
        // 5 sessions but only 50 pages.
        expect(paceFromSessions([for (var i = 0; i < 5; i++) s(10, 200, day: i)]), isNull);
      });

      test('takes the median of recent sessions', () {
        final sessions = [
          s(20, 400, day: 0), // 20 s
          s(20, 500, day: 1), // 25 s
          s(20, 600, day: 2), // 30 s
          s(20, 700, day: 3), // 35 s
          s(20, 1600, day: 4), // 80 s: a slow night, doesn't drag the median
        ];
        expect(paceFromSessions(sessions), 30);
      });

      test('drops peeks, flip-throughs and sessions left open', () {
        final sessions = [
          for (var i = 0; i < 5; i++) s(25, 500, day: i), // 20 s
          s(2, 300, day: 6), // under 3 pages
          s(40, 20, day: 7), // under 30 s
          s(100, 200, day: 8), // 2 s/page flip-through
          s(4, 3600, day: 9), // 900 s/page: left open
        ];
        expect(paceFromSessions(sessions), 20);
      });

      test('only the 30 newest sessions count', () {
        final sessions = [
          for (var i = 0; i < 40; i++) s(20, 200, day: i), // old: 10 s
          for (var i = 0; i < 30; i++) s(20, 800, day: 100 + i), // new: 40 s
        ];
        expect(paceFromSessions(sessions), 40);
      });

      test('the pace is kept between 8 and 90 seconds', () {
        expect(paceFromSessions([for (var i = 0; i < 5; i++) s(30, 150, day: i)]), 8);
        expect(paceFromSessions([for (var i = 0; i < 5; i++) s(30, 3000, day: i)]), 90);
      });
    });

    group('formatMinutesLeft', () {
      test('adds "left" to every non-empty time', () {
        expect(formatMinutesLeft(6), '3 min left');
        expect(formatMinutesLeft(288), '2h 24m left');
      });

      test('zero or negative pages return an empty string', () {
        expect(formatMinutesLeft(0), '');
        expect(formatMinutesLeft(-1), '');
      });
    });
  });
}
