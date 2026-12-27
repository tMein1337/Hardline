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
import 'package:hardline/features/voice/noise_gate.dart';
import 'package:hardline/features/voice/push_to_talk.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

class _NoCall extends ChangeNotifier implements LiveKitCallController {
  @override
  int? get callMicBitrateKbps => null;

  @override
  final PushToTalkLatch pushToTalk = PushToTalkLatch(
    releaseDelay: () => Duration.zero,
  );

  @override
  bool get isInCall => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final slider = find.byKey(const Key('voice_app_volume'));

  testWidgets('the app volume is heard while dragging and stored at the end', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = FakeMatrixClient();
    final call = _NoCall();
    addTearDown(call.dispose);
    double? stored() {
      final raw = prefs.getString('voice_prefs_v1:${client.userID}');
      return raw == null
          ? null
          : (jsonDecode(raw) as Map<String, Object?>)['appVolume'] as double?;
    }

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
    expect(tester.widget<Slider>(slider).value, 1);
    expect(find.text('100%'), findsOneWidget);

    final box = tester.getRect(slider);
    final drag = await tester.startGesture(box.center);
    await drag.moveTo(Offset(box.left + box.width / 4, box.center.dy));
    await tester.pump();
    final dragged = tester.widget<Slider>(slider).value;
    expect(dragged, closeTo(0.5, 0.05));
    expect(find.text('${(dragged * 100).round()}%'), findsOneWidget);
    expect(stored(), isNull);

    await drag.up();
    await tester.pump();
    expect(stored(), dragged);

    // Close to the normal volume is the normal volume.
    await tester.tapAt(box.center + const Offset(4, 0));
    await tester.pump();
    expect(stored(), 1);
  });
}
