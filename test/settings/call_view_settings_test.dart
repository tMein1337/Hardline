// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/call_view_settings.dart';
import 'package:hardline/features/voice/call_view_prefs.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('frame rates are chosen here, with what they take', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(width: 560, child: InCallMoreSettings()),
            ),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(InCallMoreSettings)),
    );
    CallViewPrefs read() => container.read(callViewPrefsProvider);
    Finder inside(String key, String text) =>
        find.descendant(of: find.byKey(Key(key)), matching: find.text(text));
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    expect(read().screenShareFps, ScreenShareFps.fps30);
    expect(inside('call_expected_upload', 'up to 8.2 Mbit/s'), findsOneWidget);
    await tap(inside('call_screen_share_fps', '60 fps'));
    expect(read().screenShareFps, ScreenShareFps.fps60);
    expect(inside('call_expected_upload', 'up to 13 Mbit/s'), findsOneWidget);

    expect(inside('call_expected_bandwidth', 'up to 8 Mbit/s'), findsOneWidget);
    await tap(inside('call_receive_fps', '30 fps'));
    expect(read().receiveFps, ReceiveFps.fps30);
    expect(inside('call_expected_bandwidth', 'up to 5 Mbit/s'), findsOneWidget);
  });
}
