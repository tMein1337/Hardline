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

  testWidgets('a composer too tall for the space shows its bottom', (
    tester,
  ) async {
    const composer = Key('composer');
    Widget chat(double height) => MessagesAndComposer(
      messages: const SizedBox.expand(key: Key('messages')),
      composer: ShortSpaceScroll(
        child: SizedBox(key: composer, height: height),
      ),
    );
    await pump(tester, 200, chat(50));
    expect(tester.getSize(find.byKey(const Key('messages'))).height, 150);
    await pump(tester, 200, chat(320));
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(find.byKey(composer)).dy, 200);
    // Some of the messages stay, or they would be read unseen.
    expect(tester.getSize(find.byKey(const Key('messages'))).height, 40);
  });
}
