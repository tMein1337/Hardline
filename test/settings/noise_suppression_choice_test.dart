// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/voice_pane.dart';
import 'package:hardline/features/voice/audio_devices_provider.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/noise_filter.dart';
import 'package:hardline/features/voice/noise_gate.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

class _Call extends ChangeNotifier implements LiveKitCallController {
  int applied = 0;

  @override
  int? get callMicBitrateKbps => null;

  @override
  final PushToTalkLatch pushToTalk = PushToTalkLatch(
    releaseDelay: () => Duration.zero,
  );

  @override
  bool get isInCall => false;

  @override
  Future<void> applyMicProcessing() async => applied++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final choice = find.byKey(const Key('voice_noise_suppression_level'));
  final toggle = find.byKey(const Key('voice_noise_suppression'));

  tearDown(() => NoiseFilter.debugApplies = null);

  Future<(_Call, Map<String, Object?> Function())> pump(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = FakeMatrixClient();
    final call = _Call();
    addTearDown(call.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          callControllerProvider.overrideWithValue(call),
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
    return (
      call,
      () =>
          jsonDecode(prefs.getString('voice_prefs_v1:${client.userID}')!)
              as Map<String, Object?>,
    );
  }

  testWidgets('with the filter, noise suppression is a choice of three', (
    tester,
  ) async {
    NoiseFilter.debugApplies = true;
    final (call, stored) = await pump(tester);
    expect(toggle, findsNothing);
    expect(choice, findsOneWidget);
    expect(
      find.text('Strong also removes keyboard noise and adds 10 ms of delay.'),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: choice, matching: find.text('Strong')),
    );
    await tester.pump();
    expect(stored()['noiseSuppression'], isTrue);
    expect(stored()['strongNoiseSuppression'], isTrue);
    expect(call.applied, 1);

    // Off remembers which of the two it was.
    await tester.tap(find.descendant(of: choice, matching: find.text('Off')));
    await tester.pump();
    expect(stored()['noiseSuppression'], isFalse);
    expect(stored()['strongNoiseSuppression'], isTrue);
    expect(call.applied, 2);

    await tester.tap(
      find.descendant(of: choice, matching: find.text('Standard')),
    );
    await tester.pump();
    expect(stored()['noiseSuppression'], isTrue);
    expect(stored()['strongNoiseSuppression'], isFalse);
    expect(call.applied, 3);
  });

  testWidgets('without it, a switch', (tester) async {
    NoiseFilter.debugApplies = false;
    final (_, stored) = await pump(tester);
    expect(choice, findsNothing);
    expect(toggle, findsOneWidget);
    expect(find.textContaining('10 ms'), findsNothing);

    await tester.tap(toggle);
    await tester.pump();
    expect(stored()['noiseSuppression'], isFalse);
  });
}
