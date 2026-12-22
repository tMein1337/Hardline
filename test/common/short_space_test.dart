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

  testWidgets('the selected suggestion stays in view', (tester) async {
    Widget chat(int selected) => MessagesAndComposer(
      messages: const SizedBox.expand(),
      composer: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ComposerSuggestions(
            count: 8,
            selected: selected,
            child: Column(
              children: [
                for (var i = 0; i < 8; i++)
                  SizedBox(key: ValueKey(i), height: 36, width: 200),
              ],
            ),
          ),
          const SizedBox(height: 60),
        ],
      ),
    );
    for (final selected in [0, 1, 4, 7, 0]) {
      await pump(tester, 116, chat(selected));
      await tester.pump();
      final row = tester.getRect(find.byKey(ValueKey(selected)));
      expect(row.top, greaterThanOrEqualTo(0), reason: '$selected');
      expect(row.bottom, lessThanOrEqualTo(56.01), reason: '$selected');
    }
  });
}
