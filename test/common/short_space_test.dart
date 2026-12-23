// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/short_space.dart';

void main() {
  Future<void> pump(WidgetTester tester, double height, Widget child) =>
      tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 300, height: height, child: child),
          ),
        ),
      );

  testWidgets('content keeps its least height and scrolls', (tester) async {
    const inner = Key('inner');
    const child = AtLeastHeight(height: 200, child: SizedBox(key: inner));
    await pump(tester, 400, child);
    expect(tester.getSize(find.byKey(inner)).height, 400);
    await pump(tester, 80, child);
    expect(tester.getSize(find.byKey(inner)).height, 200);
    await tester.drag(find.byType(AtLeastHeight), const Offset(0, -300));
    await tester.pump();
    expect(tester.getBottomLeft(find.byKey(inner)).dy, closeTo(80, 0.01));
  });

  testWidgets('a composer too tall for the space shows its bottom', (
    tester,
  ) async {
    const composer = Key('composer');
    Widget chat(double height) => MessagesAndComposer(
      messages: const SizedBox.expand(key: Key('messages')),
      composer: SizedBox(key: composer, height: height),
    );
    await pump(tester, 200, chat(50));
    expect(tester.getSize(find.byKey(const Key('messages'))).height, 150);
    await pump(tester, 200, chat(320));
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(find.byKey(composer)).dy, 200);
  });

  group('suggestions', () {
    Widget chat(int selected, {double field = 60, String prefix = 'a'}) =>
        MessagesAndComposer(
          messages: const SizedBox.expand(),
          composer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ComposerSuggestions(
                ids: [for (var i = 0; i < 8; i++) '$prefix$i'],
                selected: selected,
                child: Column(
                  children: [
                    for (var i = 0; i < 8; i++)
                      SizedBox(
                        key: ValueKey(i),
                        height: 36,
                        width: 200,
                        child: const ColoredBox(color: Color(0xFF000000)),
                      ),
                  ],
                ),
              ),
              SizedBox(key: const Key('field'), height: field),
            ],
          ),
        );
    Rect rect(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

    testWidgets('keep the selected one and the field in view', (tester) async {
      for (final selected in [0, 1, 4, 7, 0]) {
        await pump(tester, 116, chat(selected));
        await tester.pumpAndSettle();
        final row = rect(tester, ValueKey(selected));
        expect(row.top, greaterThanOrEqualTo(-0.01), reason: '$selected');
        expect(row.bottom, lessThanOrEqualTo(56.01), reason: '$selected');
        expect(rect(tester, const Key('field')).bottom, closeTo(116, 0.01));
      }
    });

    testWidgets('go before a tall field where both do not fit', (tester) async {
      for (final selected in [0, 7]) {
        await pump(tester, 116, chat(selected, field: 100));
        await tester.pumpAndSettle();
        final row = rect(tester, ValueKey(selected));
        expect(row.top, greaterThanOrEqualTo(-0.01), reason: '$selected');
        expect(row.bottom, lessThanOrEqualTo(44.01), reason: '$selected');
      }
    });

    testWidgets('scroll back for new ones', (tester) async {
      await pump(tester, 116, chat(0));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ComposerSuggestions), const Offset(0, -90));
      await tester.pumpAndSettle();
      expect(rect(tester, const ValueKey(0)).top, lessThan(0));
      await pump(tester, 116, chat(0, prefix: 'b'));
      await tester.pumpAndSettle();
      expect(rect(tester, const ValueKey(0)).top, closeTo(0, 0.01));
    });
  });
}
