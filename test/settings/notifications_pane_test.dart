// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/notifications/quiet_hours.dart';
import 'package:hardline/features/settings/panes/chat_pane.dart';
import 'package:hardline/features/settings/panes/notifications_pane.dart';
import 'package:hardline/features/settings/settings_section.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget pane) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(FakeMatrixClient()),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: pane),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('Notifications has a page of its own, right after Chat', () {
    final sections = SettingsSection.values;
    expect(
      sections.indexOf(SettingsSection.notifications),
      sections.indexOf(SettingsSection.chat) + 1,
    );
    expect(sections, hasLength(13));
  });

  testWidgets('the preview follows the notification switches', (tester) async {
    await pump(tester, const NotificationsPane());
    final card = find.byKey(const Key('notifications_preview_card'));
    expect(
      find.descendant(of: card, matching: find.text('Calls tonight at 8?')),
      findsOneWidget,
    );

    await tester.tap(find.text('Show message text in notifications'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: card, matching: find.text('New message')),
      findsOneWidget,
    );

    await tester.tap(find.text('Show desktop notifications'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byKey(const Key('notifications_preview_none')), findsOneWidget);

    expect(find.byKey(const Key('notifications_preview_quiet')), findsNothing);
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('notifications_preview_quiet')),
      findsOneWidget,
    );
  });

  testWidgets('a quiet hours time is picked from a menu opened at it', (
    tester,
  ) async {
    await pump(tester, const NotificationsPane());
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('quiet_hours_start'));
    await tester.ensureVisible(button);
    await tester.tap(
      find.descendant(of: button, matching: find.byIcon(Icons.expand_more)),
    );
    await tester.pumpAndSettle();

    // The whole day does not fit: the menu is scrolled to the current time.
    final menu = find.byType(ContextMenuCard);
    expect(tester.getSize(menu).height, lessThanOrEqualTo(320));
    final tick = tester.getCenter(find.byIcon(Icons.check));
    expect(tester.getRect(menu).contains(tick), isTrue);

    final row = find.ancestor(
      of: find.byIcon(Icons.check),
      matching: find.byType(ContextMenuRow),
    );
    final before = tester.widget<ContextMenuRow>(row).action.label;
    expect(before, '22:00');
    // The keyboard starts there too: the next half hour is one row down.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(
      find.descendant(of: button, matching: find.text('22:30')),
      findsOneWidget,
    );
  });

  testWidgets('a quiet hours time can be typed', (tester) async {
    await pump(tester, const NotificationsPane());
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const Key('quiet_hours_start')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    String shown() => tester.widget<TextField>(field).controller!.text;
    Duration start() => ProviderScope.containerOf(
      tester.element(field),
    ).read(quietHoursProvider).start;
    expect(shown(), '22:00');

    // The whole box takes a click, up to its edge, with the text centred.
    final box = tester.getRect(find.byKey(const Key('quiet_hours_start')));
    await tester.tapAt(box.topLeft + const Offset(20, 2));
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    expect(
      tester
          .getCenter(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .dy,
      moreOrLessEquals(box.center.dy, epsilon: 1),
    );

    // Any minute, not only the menu's half hours.
    await tester.tap(field);
    await tester.enterText(field, '2215');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shown(), '22:15');
    expect(start(), const Duration(hours: 22, minutes: 15));

    // Leaving the field counts too; what is no time is dropped.
    await tester.tap(field);
    await tester.enterText(field, '23.40');
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(start(), const Duration(hours: 23, minutes: 40));

    await tester.tap(field);
    await tester.enterText(field, '25:00');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shown(), '23:40');

    await tester.tap(field);
    await tester.enterText(field, '10:00');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(shown(), '23:40');
    expect(start(), const Duration(hours: 23, minutes: 40));
  });

  testWidgets('Escape still closes the page after a time was typed', (
    tester,
  ) async {
    var closed = 0;
    await pump(
      tester,
      CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => closed++,
        },
        child: const Focus(autofocus: true, child: NotificationsPane()),
      ),
    );
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const Key('quiet_hours_start')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, '2215');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(closed, 1);

    // In the field Escape only takes back what was typed.
    await tester.tap(field);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(closed, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(closed, 2);
  });

  testWidgets('half a typed time is not saved when the window loses focus', (
    tester,
  ) async {
    await pump(tester, const NotificationsPane());
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const Key('quiet_hours_start')),
      matching: find.byType(TextField),
    );
    QuietHours hours() => ProviderScope.containerOf(
      tester.element(field),
    ).read(quietHoursProvider);
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, '1');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(hours().start, const Duration(hours: 22));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final box = tester.widget<TextField>(field);
    expect(box.controller!.text, '1');
    expect(box.focusNode!.hasFocus, isTrue);

    // One click on a weekday saves the time and changes the day.
    await tester.enterText(field, '15:30');
    await tester.tap(find.byKey(const Key('quiet_hours_day_6')));
    await tester.pumpAndSettle();
    expect(hours().start, const Duration(hours: 15, minutes: 30));
    expect(hours().days, isNot(contains(6)));
  });

  testWidgets('half a typed time is not saved for another Hardline window', (
    tester,
  ) async {
    final other = FocusNode();
    addTearDown(other.dispose);
    await pump(
      tester,
      Column(
        children: [
          FocusScope(
            child: Focus(focusNode: other, child: const SizedBox(height: 10)),
          ),
          const Expanded(
            child: FocusScope(
              child: Focus(autofocus: true, child: NotificationsPane()),
            ),
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const Key('quiet_hours_start')),
      matching: find.byType(TextField),
    );
    Duration start() => ProviderScope.containerOf(
      tester.element(field),
    ).read(quietHoursProvider).start;
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, '1');
    other.requestFocus();
    await tester.pumpAndSettle();
    expect(start(), const Duration(hours: 22));
    expect(tester.widget<TextField>(field).controller!.text, '1');

    // Back on the page at something else: that does end the typing.
    Focus.of(tester.element(find.byType(NotificationsPane))).requestFocus();
    await tester.pumpAndSettle();
    expect(start(), const Duration(hours: 1));
  });

  testWidgets('a typed time is saved when the page closes', (tester) async {
    await pump(tester, const SizedBox());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final container = ProviderScope.containerOf(navigator.context);
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: NotificationsPane()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const Key('quiet_hours_start')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, '2215');
    // Like a phone's back button: no tap beside the field first.
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsPane), findsNothing);
    expect(
      container.read(quietHoursProvider).start,
      const Duration(hours: 22, minutes: 15),
    );
  });

  testWidgets('scrolling keeps the typing, the menu replaces it', (
    tester,
  ) async {
    await pump(tester, const NotificationsPane());
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('quiet_hours_start'));
    final field = find.descendant(of: button, matching: find.byType(TextField));
    Duration start() => ProviderScope.containerOf(
      tester.element(field),
    ).read(quietHoursProvider).start;
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.enterText(field, '1');
    await tester.dragFrom(const Offset(300, 300), const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(start(), const Duration(hours: 22));
    expect(tester.widget<TextField>(field).controller!.text, '1');

    // The arrow saves what was typed, then the pick replaces it for good.
    await tester.enterText(field, '15:30');
    await tester.tap(
      find.descendant(of: button, matching: find.byIcon(Icons.expand_more)),
    );
    await tester.pumpAndSettle();
    expect(start(), const Duration(hours: 15, minutes: 30));
    await tester.tap(find.text('16:00'));
    await tester.pumpAndSettle();
    expect(start(), const Duration(hours: 16));
    expect(tester.widget<TextField>(field).controller!.text, '16:00');
  });

  testWidgets('arrow keys scroll a menu past a mouse that lies still', (
    tester,
  ) async {
    await pump(tester, const NotificationsPane());
    await tester.tap(find.byKey(const Key('settings_quiet_hours')));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('quiet_hours_end'));
    await tester.ensureVisible(button);
    await tester.tap(
      find.descendant(of: button, matching: find.byIcon(Icons.expand_more)),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('08:00').last));
    await tester.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: button, matching: find.text('14:00')),
      findsOneWidget,
    );
  });

  testWidgets('Chat keeps what few people change behind "more" rows', (
    tester,
  ) async {
    await pump(tester, const ChatPane());
    expect(find.byKey(const Key('settings_ctrl_enter')), findsOneWidget);
    expect(find.byKey(const Key('settings_24_hour')), findsOneWidget);
    expect(find.byKey(const Key('settings_public_receipts')), findsOneWidget);
    expect(find.byKey(const Key('settings_notify')), findsNothing);

    for (final (more, inside) in [
      ('chat_messages_more', 'settings_show_deleted'),
      ('chat_timeline_more', 'settings_show_join_leave'),
      ('chat_privacy_more', 'settings_send_typing'),
    ]) {
      expect(find.byKey(Key(inside)), findsNothing);
      final row = find.descendant(
        of: find.byKey(Key(more)),
        matching: find.byIcon(Icons.chevron_right),
      );
      await tester.ensureVisible(row.first);
      await tester.tap(row.first);
      await tester.pumpAndSettle();
      expect(find.byKey(Key(inside)), findsOneWidget);
    }
  });
}
