// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/appearance_pane.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/theme/theme_library.dart';
import 'package:hardline/theme/theme_shape.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: AppearancePane()),
          ),
        ),
      ),
    );
  }

  testWidgets('switches the layout', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Legacy'));
    await tester.pump();

    expect(container.read(layoutProvider), AppLayout.legacy);
  });

  testWidgets('the floating layouts have their own options', (tester) async {
    await pump(tester);
    final dock = find.byKey(const Key('layout_dock_auto_hide'));
    expect(dock, findsOneWidget);
    expect(find.byKey(const Key('layout_show_live_now')), findsNothing);

    await tester.tap(dock);
    await tester.pump();
    expect(container.read(shellPrefsProvider).dockAutoHide, isFalse);

    await tester.tap(find.text('Information-rich'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('layout_show_live_now')));
    await tester.pump();
    expect(container.read(shellPrefsProvider).showLiveNow, isFalse);

    await tester.tap(find.text('Legacy'));
    await tester.pump();
    expect(dock, findsNothing);
  });

  testWidgets('a built-in theme shows its shape but will not change it', (
    tester,
  ) async {
    await pump(tester);

    expect(
      find.textContaining('Built-in themes can’t be changed'),
      findsWidgets,
    );
    // The controls are inert, so the tap is expected to land on nothing.
    await tester.tap(find.text('Solid').first, warnIfMissed: false);
    await tester.pump();

    final active = container.read(themeControllerProvider).presetId;
    expect(
      container.read(themeLibraryProvider).byId(active)!.shape,
      ThemeShape.standard,
    );
  });

  testWidgets('a theme of the user’s own changes shape', (tester) async {
    await pump(tester);
    final id = container
        .read(themeLibraryProvider.notifier)
        .duplicate(container.read(themeControllerProvider).presetId);
    await container.read(themeControllerProvider.notifier).setPreset(id);
    await tester.pump();

    // The first "Solid" is the everyday card background.
    await tester.tap(find.text('Solid').first);
    await tester.pump();

    expect(
      container.read(themeLibraryProvider).byId(id)!.shape.cardBackground,
      CardBackground.solid,
    );
    expect(
      find.textContaining('Built-in themes can’t be changed'),
      findsNothing,
    );
  });
}
