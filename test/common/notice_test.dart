// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/common/notice.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  final notice = find.byKey(const Key('notice'));

  /// Two chats side by side, each with a header 56 px high, 12 px in.
  Future<BuildContext> pumpChats(WidgetTester tester) async {
    PointerTracker.ensure();
    late BuildContext inside;
    Widget chat(String name) => Expanded(
      child: Stack(
        children: [
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: NoticeAnchor(child: SizedBox(height: 56, child: Text(name))),
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              inside = context;
              return Row(children: [chat('left'), chat('right')]);
            },
          ),
        ),
      ),
    );
    return inside;
  }

  testWidgets('shows below the header of the chat that was clicked', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    await tester.tapAt(const Offset(600, 300));
    Notices.of(context).done('Link copied');
    await tester.pumpAndSettle();

    final card = tester.getRect(notice);
    expect(card.top, 12 + 56 + kNoticeGap);
    expect(card.center.dx, moreOrLessEquals(600, epsilon: 1));
    // As wide as its words, not as the chat.
    expect(card.width, lessThan(250));

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('a new one replaces the one before at once', (tester) async {
    final context = await pumpChats(tester);
    final notices = Notices.of(context);
    notices.failed('Could not send the reply.');
    await tester.pump();
    notices.done('Link copied');
    await tester.pumpAndSettle();
    expect(find.text('Could not send the reply.'), findsNothing);
    expect(find.text('Link copied'), findsOneWidget);
    expect(notice, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('stays while the mouse is on it, goes on a click', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    Notices.of(context).done('Link copied');
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(notice));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);

    await tester.tap(notice);
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    await mouse.removePointer();
  });

  testWidgets('the action runs once and closes it', (tester) async {
    final context = await pumpChats(tester);
    var undone = 0;
    Notices.of(context).done(
      'Unpinned Jonas',
      action: NoticeAction(label: 'Undo', onPressed: () => undone++),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(notice, findsNothing);
  });

  testWidgets('over a dialog or another page it is at the top of the window', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    showDialog<void>(context: context, builder: (_) => const Text('dialog'));
    await tester.pumpAndSettle();
    Notices.of(context).info('Nothing unread here.');
    await tester.pumpAndSettle();
    final card = tester.getRect(notice);
    expect(card.top, kNoticeGap);
    expect(card.center.dx, moreOrLessEquals(400, epsilon: 1));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('a long error wraps and stays inside its chat', (tester) async {
    final context = await pumpChats(tester);
    await tester.tapAt(const Offset(100, 300));
    Notices.of(context).failed('The server did not answer in time. ' * 20);
    await tester.pumpAndSettle();
    final card = tester.getRect(notice);
    expect(card.left, greaterThanOrEqualTo(12));
    expect(card.right, lessThanOrEqualTo(388));
    expect(card.height, lessThan(80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('follows the header when the window changes size', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final context = await pumpChats(tester);
    await tester.tapAt(const Offset(100, 300));
    Notices.of(context).failed('Could not send the reply.');
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(3600, 1800);
    await tester.pump();
    await tester.pump();
    expect(tester.getCenter(notice).dx, moreOrLessEquals(300, epsilon: 1));
  });

  testWidgets("works from the navigator's own context", (tester) async {
    final context = await pumpChats(tester);
    final menuHost = Navigator.of(context, rootNavigator: true).context;
    Notices.of(menuHost).done('Link copied');
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
  });

  test('confirmations are short, errors and long texts stay longer', () {
    const seconds = Duration(seconds: 1);
    expect(noticeDuration('Link copied', NoticeKind.done), seconds * 2);
    expect(
      noticeDuration('Unpinned', NoticeKind.done, hasAction: true),
      seconds * 5,
    );
    expect(noticeDuration('No', NoticeKind.failed), seconds * 6);
    expect(noticeDuration('x' * 60, NoticeKind.done), seconds * 4);
  });
}
