// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/settings/panes/voice_pane.dart';
import 'package:hardline/features/voice/audio_devices_provider.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/noise_gate.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  tearDown(() => debugPhoneLayoutEverywhere = false);

  Future<void> pump(WidgetTester tester, {required bool phone}) async {
    debugPhoneLayoutEverywhere = phone;
    tester.view.physicalSize = phone
        ? const Size(390, 844)
        : const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(FakeMatrixClient()),
          audioDevicesProvider.overrideWith(
            (ref) => Stream.value(const AudioDevices.empty()),
          ),
          micLevelProvider.overrideWithValue(
            ValueNotifier(const MicLevel.none()),
          ),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(body: VoicePane()),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openMore(WidgetTester tester) async {
    final more = find.byKey(const Key('voice_more'));
    await tester.scrollUntilVisible(more, 200);
    await tester.tap(more);
    await tester.pumpAndSettle();
  }

  testWidgets('a phone leaves out what it has no use for', (tester) async {
    await pump(tester, phone: true);
    expect(find.text('MICROPHONE'), findsOneWidget);
    expect(find.byKey(const Key('voice_push_to_talk')), findsNothing);
    expect(find.byKey(const Key('call_hide_bars')), findsNothing);
    expect(find.byKey(const Key('call_show_cameras')), findsOneWidget);
    await openMore(tester);
    expect(find.text('Double-click a channel to join its call'), findsNothing);
  });

  // By what the browser can do, not by the layout: a desktop browser in a
  // narrow window still shares and picks outputs. (The desktop stand-in can
  // do both.)
  testWidgets('output and sharing follow the browser, not the width', (
    tester,
  ) async {
    await pump(tester, phone: true);
    expect(find.text('OUTPUT'), findsOneWidget);
    await openMore(tester);
    expect(find.text('SCREEN SHARING'), findsOneWidget);
  });

  testWidgets('a desktop keeps every row', (tester) async {
    await pump(tester, phone: false);
    expect(find.text('OUTPUT'), findsOneWidget);
    expect(find.byKey(const Key('voice_push_to_talk')), findsOneWidget);
    expect(find.byKey(const Key('call_hide_bars')), findsOneWidget);
    await openMore(tester);
    expect(find.text('SCREEN SHARING'), findsOneWidget);
  });
}
