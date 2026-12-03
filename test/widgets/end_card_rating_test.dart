import 'package:comic_reader_app/widgets/end_card.dart';
import 'package:comic_reader_app/widgets/star_rating.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _card({int? rating, ValueChanged<int>? onRate}) => MaterialApp(
      home: Scaffold(
        body: EndCard(
          currentIssueTitle: 'Batman 003',
          currentSeriesName: 'Batman (2012)',
          currentCoverUrl: '',
          readCount: 3,
          totalCount: 52,
          nextIssue: null,
          rating: rating,
          onRate: onRate,
          onNext: () {},
          onBackToSeries: () {},
          onClose: () {},
        ),
      ),
    );

void main() {
  testWidgets('stars hidden when onRate null', (tester) async {
    await tester.pumpWidget(_card());
    expect(find.byKey(const Key('star_1')), findsNothing);
  });

  testWidgets('tap star 4 calls onRate(4)', (tester) async {
    final got = <int>[];
    await tester.pumpWidget(_card(rating: 0, onRate: got.add));
    await tester.tap(find.byKey(const Key('star_4')));
    expect(got, [4]);
  });

  testWidgets('tap current star clears', (tester) async {
    final got = <int>[];
    await tester.pumpWidget(_card(rating: 4, onRate: got.add));
    await tester.tap(find.byKey(const Key('star_4')));
    expect(got, [0]);
  });

  testWidgets('StarRating shows 3 filled icons for stars 3', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: StarRating(stars: 3, onChanged: (_) {}))));
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(3));
    expect(find.byIcon(Icons.star_outline_rounded), findsNWidgets(2));
  });

  testWidgets('end card empty stars use the on-scrim colour', (tester) async {
    await tester.pumpWidget(_card(rating: 2, onRate: (_) {}));
    final icon = tester.widget<Icon>(find.byIcon(Icons.star_outline_rounded).first);
    expect(icon.color, const Color(0x6BEBEBF5));
  });
}
