// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/overlay/overlay_prefs_controller.dart';
import 'package:hardline/features/settings/panes/overlay_pane.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer container;

  setUp(() => OverlayPane.debugAssumeSupported = true);
  tearDown(() => OverlayPane.debugAssumeSupported = false);

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: OverlayPane()),
          ),
        ),
      ),
    );
  }

  testWidgets('the switches change the overlay prefs', (tester) async {
    await pump(tester);
    expect(find.text('Overlay'), findsOneWidget);

    await tester.tap(find.text('Show the overlay during calls'));
    await tester.pump();
    expect(container.read(overlayPrefsProvider).enabled, isTrue);
  });

  testWidgets('a duplicated layout is selected and can be deleted', (
    tester,
  ) async {
    await pump(tester);
    final first = container.read(overlayPrefsProvider).layouts.single;

    await tester.tap(find.byKey(Key('overlay_duplicate_${first.id}')));
    await tester.pump();
    final layouts = container.read(overlayPrefsProvider).layouts;
    expect(layouts, hasLength(2));
    final copy = layouts.last;
    expect(find.text('Preview · ${copy.name}'.toUpperCase()), findsOneWidget);
    expect(find.text('Size, fading and placement of "${copy.name}"'), findsOne);

    await tester.tap(find.byKey(Key('overlay_delete_${copy.id}')));
    await tester.pump();
    expect(container.read(overlayPrefsProvider).layouts, hasLength(1));
    expect(find.text('Preview · ${first.name}'.toUpperCase()), findsOneWidget);
  });

  testWidgets('every layout row has its own Move the overlay button', (
    tester,
  ) async {
    await pump(tester);
    final first = container.read(overlayPrefsProvider).layouts.single;
    await tester.tap(find.byKey(Key('overlay_duplicate_${first.id}')));
    await tester.pump();
    final copy = container.read(overlayPrefsProvider).layouts.last;

    for (final layout in [first, copy]) {
      expect(find.byKey(Key('overlay_move_${layout.id}')), findsOneWidget);
    }
    // Move the overlay, Duplicate, Delete — in that order.
    final move = tester.getCenter(find.byKey(Key('overlay_move_${copy.id}')));
    final duplicate = tester.getCenter(
      find.byKey(Key('overlay_duplicate_${copy.id}')),
    );
    final delete = tester.getCenter(
      find.byKey(Key('overlay_delete_${copy.id}')),
    );
    expect(move.dx, lessThan(duplicate.dx));
    expect(duplicate.dx, lessThan(delete.dx));
    expect(move.dy, closeTo(delete.dy, 1));
  });

  testWidgets('Add game points a game at the selected layout', (tester) async {
    await pump(tester);
    final layout = container.read(overlayPrefsProvider).layouts.single;

    await tester.tap(find.byKey(const Key('overlay_add_game')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('overlay_add_game_field')),
      'Game.exe',
    );
    await tester.tap(find.byKey(const Key('overlay_add_game_confirm')));
    await tester.pumpAndSettle();

    expect(container.read(overlayPrefsProvider).assignments, {
      'game.exe': layout.id,
    });
    expect(find.text('Used by game.exe'), findsOneWidget);
  });

  testWidgets('the layout settings sit behind the more row', (tester) async {
    await pump(tester);
    final names = find.byKey(const Key('overlay_show_names'));
    expect(names, findsNothing);

    await tester.tap(find.byKey(const Key('overlay_more')));
    await tester.pump();
    final before = container.read(overlayPrefsProvider).layouts.single;
    await tester.tap(names);
    await tester.pump();
    expect(
      container.read(overlayPrefsProvider).layouts.single.showNames,
      !before.showNames,
    );
  });
}
