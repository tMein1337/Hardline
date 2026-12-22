// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/notice.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

void main() {
  final notice = find.byKey(const Key('notice'));

  /// Two chats side by side, each with a header 56 px high, 12 px in.
  Future<BuildContext> pumpChats(WidgetTester tester) async {
    late BuildContext inside;
    Widget chat(String name) => Expanded(
      child: NoticeArea(
        child: Stack(
          children: [
            Positioned.fill(child: Text('in $name')),
            Positioned(
              left: 12,
              right: 12,
              top: 12,
              child: NoticeAnchor(
                child: SizedBox(height: 56, child: Text(name)),
              ),
            ),
          ],
        ),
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
    await mouse.moveBy(const Offset(2, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);

    await tester.tap(notice);
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    await mouse.removePointer();
  });

  testWidgets('a mouse lying where it appears does not hold it', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(200, 95));
    Notices.of(context).done('Link copied');
    await tester.pumpAndSettle();
    expect(tester.getRect(notice).contains(const Offset(200, 95)), isTrue);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    await mouse.removePointer();
  });

  testWidgets('a menu reaching over the other chat still means its own', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    final navigator = Navigator.of(context).context;
    await tester.tapAt(const Offset(390, 300));
    showDialog<void>(
      context: context,
      builder: (menu) => Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () {
            Navigator.of(menu).pop();
            Notices.of(navigator).done('Link copied');
          },
          child: const Text('Copy link'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy link'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(notice).dx, moreOrLessEquals(200, epsilon: 1));
  });

  testWidgets('shows in the chat that asked, whichever was pressed', (
    tester,
  ) async {
    await pumpChats(tester);
    await tester.tapAt(const Offset(100, 300));
    Notices.of(tester.element(find.text('in right'))).done('Copied');
    await tester.pumpAndSettle();
    expect(tester.getCenter(notice).dx, moreOrLessEquals(600, epsilon: 1));
  });

  testWidgets('stays put when a menu opens over it', (tester) async {
    final context = await pumpChats(tester);
    await tester.tapAt(const Offset(600, 300));
    Notices.of(context).failed('Could not send the reply.');
    await tester.pumpAndSettle();
    final before = tester.getRect(notice);
    showDialog<void>(context: context, builder: (_) => const Text('menu'));
    await tester.pumpAndSettle();
    expect(tester.getRect(notice), before);
  });

  testWidgets('a chat without a header gets it at its own top', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: const Row(
          children: [
            Expanded(
              child: NoticeArea(child: Center(child: Text('home'))),
            ),
            Expanded(
              child: NoticeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: NoticeAnchor(child: SizedBox(height: 56, width: 376)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Notices.of(tester.element(find.text('home'))).failed('No');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(notice).dy, kNoticeGap);
    expect(tester.getCenter(notice).dx, moreOrLessEquals(200, epsilon: 1));
  });

  testWidgets('follows a header that is still sliding in', (tester) async {
    late BuildContext inside;
    Widget page(double x) => MaterialApp(
      theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
      home: Builder(
        builder: (context) {
          inside = context;
          return AnimatedSlide(
            offset: Offset(x, 0),
            duration: const Duration(milliseconds: 220),
            child: const Align(
              alignment: Alignment.topCenter,
              child: NoticeAnchor(child: SizedBox(height: 56, width: 800)),
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(page(1));
    await tester.pumpWidget(page(0));
    Notices.of(inside).done('Upgraded');
    await tester.pumpAndSettle();
    expect(tester.getCenter(notice).dx, moreOrLessEquals(400, epsilon: 1));
  });

  testWidgets('a context that has gone gets none, and no error', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    await tester.pumpWidget(const SizedBox());
    expect(Notices.maybeOf(context), isNull);
  });

  testWidgets('the action runs once and closes it', (tester) async {
    final context = await pumpChats(tester);
    var undone = 0;
    var gone = 0;
    NoticeAction undo() => NoticeAction(
      label: 'Undo',
      onPressed: () => undone++,
      onGone: () => gone++,
    );
    final notices = Notices.of(context);
    notices.done('Unpinned', action: undo());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((undone, gone), (1, 1));
    expect(notice, findsNothing);

    // Withdrawn, but only while it is the one on screen.
    final offer = undo();
    notices.done('Unpinned', action: offer);
    await tester.pumpAndSettle();
    notices.withdraw(undo());
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    notices.withdraw(offer);
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect((undone, gone), (1, 2));
  });

  testWidgets('an offer comes back after a notice that came between', (
    tester,
  ) async {
    final context = await pumpChats(tester);
    var undone = 0;
    var gone = 0;
    NoticeAction undo() => NoticeAction(
      label: 'Undo',
      onPressed: () => undone++,
      onGone: () => gone++,
    );
    final notices = Notices.of(context);
    notices.done('Unpinned', action: undo());
    await tester.pumpAndSettle();
    notices.done('Link copied');
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(gone, 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    // Pressed: it does not come back after this one.
    notices.done('Link copied');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect((undone, gone), (1, 1));

    // A newer offer takes the place of one set aside.
    notices.done('First', action: undo());
    await tester.pump();
    notices.failed('No');
    await tester.pump();
    notices.done('Second', action: undo());
    await tester.pumpAndSettle();
    expect(gone, 2);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(gone, 3);
  });

  testWidgets('Tab reaches the action, and it waits meanwhile', (tester) async {
    late BuildContext inside;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              inside = context;
              return Center(
                child: TextButton(
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('page'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    var undone = 0;
    Notices.of(inside).done(
      'Unpinned',
      action: NoticeAction(label: 'Undo', onPressed: () => undone++),
    );
    await tester.pumpAndSettle();
    // The notice is above the button, so back is the short way.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.pump(const Duration(seconds: 20));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(notice, findsNothing);
    // The page has the focus again.
    expect(Focus.of(tester.element(find.text('page'))).hasFocus, isTrue);
  });

  testWidgets('one with an action goes on its own, for a screen reader too', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final context = await pumpChats(tester);
    Notices.of(context).done(
      'Unpinned',
      action: NoticeAction(label: 'Undo', onPressed: () {}),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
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
    // Long, but the reason at its end is what counts.
    expect(card.height, inInclusiveRange(80, 250));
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
