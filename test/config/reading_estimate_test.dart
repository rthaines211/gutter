import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/reading_estimate.dart';

void main() {
  group('reading_estimate', () {
    test('kMinutesPerPage is 0.5', () {
      expect(kMinutesPerPage, equals(0.5));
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
