// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/accounts/account_windows.dart';
import 'package:hardline/features/shell/app_shortcuts.dart';
import 'package:hardline/features/shell/floating/first_start_tour.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _space = '!space:example.org';
const _inSpace = '!inspace:example.org';
const _tourKey = 'first_start_tour_v1';

void main() {
  late FakeMatrixClient client;

  // Off: the phone layout has taken the shell's place.
  late ValueNotifier<bool> shellShown;

  setUp(() {
    shellShown = ValueNotifier(true);
    addTearDown(shellShown.dispose);
    client = FakeMatrixClient();
    client.addRoom(_space, name: 'Games', space: true);
    client.addRoom(_inSpace, name: 'Lobby');
    client.child(_space, _inSpace);
  });

  group('first start', () {
    test('the sign-in screen marks the tour, once', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      expect(firstStartTourPending(prefs), isFalse);

      await markFirstStartTour(prefs);
      expect(firstStartTourPending(prefs), isTrue);

      await prefs.setString(_tourKey, 'done');
      await markFirstStartTour(prefs);
      expect(firstStartTourPending(prefs), isFalse);
    });
  });

  group('tour', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      Map<String, Object> values = const {},
      AppLayout layout = AppLayout.simple,
      String? windowAccount,
    }) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(values);
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
            windowAccountProvider.overrideWithValue(windowAccount),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Stack(
                children: [
                  // Where the app has its update banner.
                  Semantics(
                    label: 'Above the shell',
                    child: const SizedBox.square(dimension: 1),
                  ),
                  AppShortcuts(
                    child: ValueListenableBuilder(
                      valueListenable: shellShown,
                      builder: (_, shown, _) => shown
                          ? FloatingShell(layout: layout)
                          : const SizedBox(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      container.read(selectedSpaceIdProvider.notifier).select(_space);
      await tester.pumpAndSettle();
      return container;
    }

    Finder card(TourStep step) => find.byKey(Key('tour_card_${step.name}'));

    testWidgets('does not start for somebody already signed in', (
      tester,
    ) async {
      final c = await pump(tester);
      expect(c.read(tourProvider), isNull);
      expect(find.byKey(const Key('tour_next')), findsNothing);
      // Signing out and in again later does not bring it up either.
      final prefs = c.read(prefsProvider);
      await markFirstStartTour(prefs);
      expect(firstStartTourPending(prefs), isFalse);
    });

    testWidgets('starts after a first sign-in, beside the space name', (
      tester,
    ) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      expect(c.read(tourProvider), TourStep.spaces);
      expect(find.text(l10n.tourSpacesTitle), findsOneWidget);
      expect(find.text(l10n.tourStepOf(1, 6)), findsOneWidget);

      final name = tester.getRect(
        find.byKey(const Key('room_card_space_name')),
      );
      final shown = tester.getRect(card(TourStep.spaces));
      expect(shown.left, greaterThan(name.right));
      // The arrow lines up with the middle of the space name.
      expect(shown.top + 28, moreOrLessEquals(name.center.dy, epsilon: 1));
      // The first step cannot go back.
      expect(find.byKey(const Key('tour_back')), findsNothing);
    });

    testWidgets('does not start in a window opened for another account', (
      tester,
    ) async {
      final c = await pump(
        tester,
        values: {_tourKey: 'pending'},
        windowAccount: 'account-2',
      );
      expect(c.read(tourProvider), isNull);
      expect(find.byKey(const Key('tour_next')), findsNothing);
    });

    testWidgets('walks through all six steps and is then done', (tester) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      final seen = <TourStep>[];
      while (true) {
        final step = c.read(tourProvider);
        if (step == null) break;
        seen.add(step);
        expect(card(step), findsOneWidget);
        await tester.tap(find.byKey(const Key('tour_next')));
        await tester.pumpAndSettle();
      }
      expect(seen, TourStep.values);
      expect(find.byKey(const Key('tour_next')), findsNothing);
      final prefs = c.read(prefsProvider);
      expect(prefs.getString(_tourKey), 'done');
    });

    testWidgets('Back goes one step back', (tester) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('tour_next')));
        await tester.pumpAndSettle();
      }
      expect(c.read(tourProvider), TourStep.jump);
      // Below the search button.
      final search = tester.getRect(find.byKey(const Key('room_card_search')));
      expect(tester.getRect(card(TourStep.jump)).top, greaterThan(search.top));

      await tester.tap(find.byKey(const Key('tour_back')));
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), TourStep.join);
    });

    testWidgets('the dock comes out for its plus and goes again', (
      tester,
    ) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      double handle() => tester
          .widget<AnimatedOpacity>(find.byKey(const Key('dock_edge_handle')))
          .opacity;
      expect(handle(), 1);
      await tester.tap(find.byKey(const Key('tour_next')));
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), TourStep.join);
      expect(handle(), 0);
      expect(find.text(l10n.tourJoinTitle), findsOneWidget);
      final plus = tester.getRect(find.byKey(const Key('dock_add_space')));
      final shown = tester.getRect(card(TourStep.join));
      expect(shown.left, greaterThan(plus.right));
      expect(shown.bottom - 28, moreOrLessEquals(plus.center.dy, epsilon: 1));
      expect(
        find.byKey(const Key('tour_mask')),
        paints
          ..path(includes: [const Offset(700, 450)], excludes: [plus.center])
          ..rrect(),
      );

      await tester.tap(find.byKey(const Key('tour_next')));
      await tester.pumpAndSettle();
      expect(handle(), 1);
      expect(c.read(shellPrefsProvider).dockAutoHide, isTrue);
    });

    testWidgets('Skip ends it for good', (tester) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      await tester.tap(find.byKey(const Key('tour_skip')));
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), isNull);
      expect(c.read(prefsProvider).getString(_tourKey), 'done');
    });

    testWidgets('the last step has Done and no Skip', (tester) async {
      final c = await pump(tester);
      c.read(tourProvider.notifier).start();
      for (var i = 0; i < 5; i++) {
        c.read(tourProvider.notifier).next();
      }
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), TourStep.settings);
      expect(find.byKey(const Key('tour_skip')), findsNothing);
      expect(find.text(l10n.done), findsOneWidget);
      // Beside the settings button, its bottom near the button.
      final gear = tester.getRect(find.byKey(const Key('user_card_settings')));
      final shown = tester.getRect(card(TourStep.settings));
      expect(shown.left, greaterThan(gear.right));
      expect(shown.bottom - 28, moreOrLessEquals(gear.center.dy, epsilon: 1));
    });

    testWidgets('a closed side card: the card points at its button', (
      tester,
    ) async {
      final c = await pump(tester);
      c.read(tourProvider.notifier)
        ..start()
        ..next()
        ..next()
        ..next();
      await tester.pumpAndSettle();
      expect(find.text(l10n.tourSideCardClosedBody), findsOneWidget);
      final button = tester.getRect(
        find.byKey(const Key('overview_side_card')),
      );
      final shown = tester.getRect(card(TourStep.sideCard));
      expect(shown.top, greaterThan(button.bottom));
      expect(shown.right - 28, moreOrLessEquals(button.center.dx, epsilon: 1));
    });

    testWidgets('an open side card: the card points at its tabs', (
      tester,
    ) async {
      final c = await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'sideCardOpen': true}),
        },
      );
      c.read(tourProvider.notifier)
        ..start()
        ..next()
        ..next()
        ..next();
      await tester.pumpAndSettle();
      expect(find.text(l10n.tourSideCardBody), findsOneWidget);
      final tabs = tester.getRect(find.byKey(const Key('side_tab_1_members')));
      expect(
        tester.getRect(card(TourStep.sideCard)).right,
        lessThan(tabs.left),
      );
      expect(c.read(shellPrefsProvider).sideCardOpen, isTrue);
    });

    testWidgets('the side card opening and closing under its step moves it', (
      tester,
    ) async {
      final c = await pump(tester);
      c.read(tourProvider.notifier)
        ..start()
        ..next()
        ..next()
        ..next();
      await tester.pumpAndSettle();
      expect(find.text(l10n.tourSideCardClosedBody), findsOneWidget);

      // The tabs fade in: only once they are painted is there something to
      // point at, frames after the change that opened the card.
      await c.read(shellPrefsProvider.notifier).setSideCard(open: true);
      await tester.pumpAndSettle();
      expect(find.text(l10n.tourSideCardBody), findsOneWidget);
      final tabs = tester.getRect(find.byKey(const Key('side_tab_1_members')));
      expect(
        tester.getRect(card(TourStep.sideCard)).right,
        lessThan(tabs.left),
      );

      // Fading out, the tabs stop being painted: the card goes back to the
      // button rather than vanishing with them.
      await c.read(shellPrefsProvider.notifier).setSideCard(open: false);
      await tester.pumpAndSettle();
      expect(c.read(shellPrefsProvider).sideCardOpen, isFalse);
      expect(find.text(l10n.tourSideCardClosedBody), findsOneWidget);
      final button = tester.getRect(
        find.byKey(const Key('overview_side_card')),
      );
      expect(
        tester.getRect(card(TourStep.sideCard)).top,
        greaterThan(button.bottom),
      );
    });

    testWidgets('with no chat open, the plus step stands on its own', (
      tester,
    ) async {
      final c = await pump(tester);
      c.read(tourProvider.notifier).start();
      for (var i = 0; i < 4; i++) {
        c.read(tourProvider.notifier).next();
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer_add')), findsNothing);
      expect(find.text(l10n.tourAttachTitle), findsOneWidget);
      final shown = tester.getCenter(card(TourStep.attach));
      expect(shown.dx, moreOrLessEquals(720, epsilon: 1));
    });

    testWidgets('the rest of the window takes no clicks while it runs', (
      tester,
    ) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      final button = find.byKey(const Key('overview_side_card'));
      await tester.tap(button, warnIfMissed: false);
      // Nor does the lit part.
      await tester.tap(
        find.byKey(const Key('room_card_space_name')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(c.read(shellPrefsProvider).sideCardOpen, isFalse);
      expect(c.read(shellPrefsProvider).dockAutoHide, isTrue);
      expect(c.read(tourProvider), TourStep.spaces);

      await tester.tap(find.byKey(const Key('tour_skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tour_mask')), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(c.read(shellPrefsProvider).sideCardOpen, isTrue);
    });

    testWidgets('the left edge does not bring the dock out under the mask', (
      tester,
    ) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      double handle() => tester
          .widget<AnimatedOpacity>(find.byKey(const Key('dock_edge_handle')))
          .opacity;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 450));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(1, 450));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(handle(), 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Nor when the pointer came to rest there just before it started.
      await mouse.moveTo(const Offset(2, 450));
      await tester.pump(const Duration(milliseconds: 50));
      c.read(tourProvider.notifier).start();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(handle(), 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(1, 450));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(handle(), 0);
    });

    testWidgets('only what the step explains is lit', (tester) async {
      await pump(tester, values: {_tourKey: 'pending'});
      final mask = find.byKey(const Key('tour_mask'));
      final name = tester.getRect(
        find.byKey(const Key('room_card_space_name')),
      );
      expect(
        mask,
        paints
          ..path(
            includes: [
              const Offset(700, 450),
              name.topLeft - const Offset(9, 9),
            ],
            // The space name, and the handle on the left edge.
            excludes: [name.center, const Offset(5, 450)],
          )
          ..rrect(),
      );

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('tour_next')));
        await tester.pumpAndSettle();
      }
      final search = tester.getCenter(
        find.byKey(const Key('room_card_search')),
      );
      expect(
        mask,
        paints
          ..path(
            includes: [name.center, const Offset(5, 450)],
            excludes: [search],
          )
          ..rrect(),
      );
    });

    testWidgets('the lit part stays on a target that moves', (tester) async {
      final c = await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'sideCardOpen': true}),
        },
      );
      c.read(tourProvider.notifier)
        ..start()
        ..next()
        ..next()
        ..next();
      await tester.pumpAndSettle();
      for (var width = 1430.0; width > 1300; width -= 10) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Measured once painted, so a frame behind.
      await tester.pump(const Duration(milliseconds: 16));
      final tab = tester.getRect(find.byKey(const Key('side_tab_1_members')));
      expect(
        find.byKey(const Key('tour_mask')),
        paints
          ..path(
            includes: [tab.centerLeft - const Offset(20, 0)],
            excludes: [tab.centerLeft],
          )
          ..rrect(),
      );
    });

    testWidgets('holding Enter on Next goes one step, not through', (
      tester,
    ) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(c.read(tourProvider), TourStep.join);
    });

    testWidgets('hides only the shell under it from screen readers', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final c = await pump(tester);
      final banner = find.semantics.byLabel(RegExp('Above the shell'));
      final room = find.semantics.byLabel(RegExp('Lobby'));
      expect(banner, findsOne);
      expect(room, findsAny);

      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(banner, findsOne);
      expect(room, findsNothing);
      handle.dispose();
    });

    testWidgets('Esc ends it at any step, Tab reaches its buttons', (
      tester,
    ) async {
      final c = await pump(tester, values: {_tourKey: 'pending'});
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), TourStep.join);
      // Next has the focus again.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), TourStep.jump);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), isNull);
      expect(c.read(prefsProvider).getString(_tourKey), 'done');
    });

    testWidgets('the composer loses the keyboard to it and gets it back', (
      tester,
    ) async {
      final c = await pump(tester);
      c
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: _space, roomId: _inSpace);
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byKey(const Key('floating_chat_area')),
        matching: find.byType(EditableText),
      );
      FocusNode focus() => tester.widget<EditableText>(field.last).focusNode;
      focus().requestFocus();
      await tester.pumpAndSettle();
      expect(focus().hasFocus, isTrue);

      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(focus().hasFocus, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), isNull);
      expect(focus().hasFocus, isTrue);

      // Started from a page over the shell, as from the settings.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Material(child: TextField(autofocus: true)),
        ),
      );
      await tester.pumpAndSettle();
      navigator.pop();
      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(focus().hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), isNull);
      expect(focus().hasFocus, isTrue);
    });

    testWidgets('has the keyboard when built with a step already running', (
      tester,
    ) async {
      final c = await pump(tester);
      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      shellShown.value = false;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tour_next')), findsNothing);
      shellShown.value = true;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tour_next')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), isNull);
    });

    testWidgets('leaves the keyboard to a page on top until it closes', (
      tester,
    ) async {
      final c = await pump(tester);
      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      shellShown.value = false;
      await tester.pumpAndSettle();
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final page = FocusNode();
      addTearDown(page.dispose);
      navigator.push(
        DialogRoute<void>(
          context: navigator.context,
          builder: (_) =>
              Material(child: TextField(focusNode: page, autofocus: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(page.hasFocus, isTrue);
      shellShown.value = true;
      await tester.pumpAndSettle();
      expect(page.hasFocus, isTrue);

      navigator.pop();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(c.read(tourProvider), isNull);
    });

    testWidgets('the app hotkeys do nothing while it runs', (tester) async {
      final c = await pump(tester);
      Future<void> nextRoom() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        // Taken either way, so a browser does not act on it.
        expect(await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown), isTrue);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
      }

      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      await nextRoom();
      expect(c.read(selectedRoomIdProvider), isNull);

      c.read(tourProvider.notifier).finish();
      await tester.pumpAndSettle();
      await nextRoom();
      expect(c.read(selectedRoomIdProvider), _inSpace);
    });

    testWidgets('in portrait, cards over the plus make way for its step', (
      tester,
    ) async {
      final c = await pump(
        tester,
        values: {
          'shell_prefs_v1': jsonEncode({'sideCardOpen': true}),
        },
      );
      tester.view.physicalSize = const Size(800, 900);
      await tester.pumpAndSettle();
      double opacity(String key) => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byKey(Key(key)),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      c.read(tourProvider.notifier).start();
      await tester.pumpAndSettle();
      expect(opacity('room_card_space_name'), 1);
      expect(opacity('side_tab_1_members'), 0);
      c.read(tourProvider.notifier).finish();
      await tester.pumpAndSettle();

      // Opened by a click, the room card stays out, over the chat.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 450));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(1, 450));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('room_card_space_name')));
      await mouse.moveTo(const Offset(790, 890));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(opacity('room_card_space_name'), 1);

      final tour = c.read(tourProvider.notifier)..start();
      while (c.read(tourProvider) != TourStep.attach) {
        tour.next();
      }
      await tester.pumpAndSettle();
      expect(opacity('room_card_space_name'), 0);
      expect(opacity('side_tab_1_members'), 0);

      // On Home the side card has no tabs: its step points at the button,
      // which the open card would lie on.
      tour.back();
      await tester.pumpAndSettle();
      expect(opacity('side_tab_1_members'), 1);
      c.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      await tester.pumpAndSettle();
      expect(opacity('side_card'), 0);
      expect(find.text(l10n.tourSideCardClosedBody), findsOneWidget);
      c.read(selectedSpaceIdProvider.notifier).select(_space);
      await tester.pumpAndSettle();

      tour.finish();
      await tester.pumpAndSettle();
      expect(opacity('room_card_space_name'), 1);
      expect(opacity('side_tab_1_members'), 1);
    });

    testWidgets('a portrait window brings the room card out for it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({_tourKey: 'pending'});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: const Scaffold(
              body: AppShortcuts(
                child: FloatingShell(layout: AppLayout.simple),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final room = find.byKey(const Key('room_card_space_name'));
      final opacity = tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(of: room, matching: find.byType(AnimatedOpacity))
                .first,
          )
          .opacity;
      expect(opacity, 1);

      // Once it is over, the room card goes again.
      await tester.tap(find.byKey(const Key('tour_skip')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find
                  .ancestor(of: room, matching: find.byType(AnimatedOpacity))
                  .first,
            )
            .opacity,
        0,
      );
    });
  });

  group('narrow window', () {
    testWidgets('the card stays inside the window', (tester) async {
      tester.view.physicalSize = const Size(460, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({_tourKey: 'pending'});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: const Scaffold(
              body: AppShortcuts(
                child: FloatingShell(layout: AppLayout.simple),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final c = ProviderScope.containerOf(
        tester.element(find.byType(FloatingShell)),
      );
      const window = Rect.fromLTWH(0, 0, 460, 800);
      for (final step in [TourStep.spaces, TourStep.join, TourStep.settings]) {
        while (c.read(tourProvider) != step) {
          c.read(tourProvider.notifier).next();
        }
        await tester.pumpAndSettle();
        final shown = tester.getRect(find.byKey(Key('tour_card_${step.name}')));
        expect(window.contains(shown.topLeft), isTrue, reason: '$step');
        expect(
          window.contains(shown.bottomRight - const Offset(1, 1)),
          isTrue,
          reason: '$step',
        );
        await tester.tap(find.byKey(const Key('tour_next')));
        await tester.pumpAndSettle();
      }
    });
  });

  group('dock handle', () {
    testWidgets('shows on the left edge while the dock is away', (
      tester,
    ) async {
      Future<double> handleOpacity(Map<String, Object> values) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues(values);
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              prefsProvider.overrideWithValue(prefs),
              clientProvider.overrideWithValue(client),
            ],
            child: MaterialApp(
              theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
              home: const Scaffold(
                body: FloatingShell(layout: AppLayout.simple),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester
            .widget<AnimatedOpacity>(find.byKey(const Key('dock_edge_handle')))
            .opacity;
      }

      expect(await handleOpacity({}), 1);
      expect(
        await handleOpacity({
          'shell_prefs_v1': jsonEncode({'dockAutoHide': false}),
        }),
        0,
      );
    });
  });
}
