// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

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

/// A call that was joined with [bitrate], or none while that is null.
class _Call extends ChangeNotifier implements LiveKitCallController {
  _Call(this._bitrate);

  int? _bitrate;

  set bitrate(int? value) {
    _bitrate = value;
    notifyListeners();
  }

  @override
  int? get callMicBitrateKbps => _bitrate;

  @override
  final PushToTalkLatch pushToTalk = PushToTalkLatch(
    releaseDelay: () => Duration.zero,
  );

  @override
  bool get isInCall => _bitrate != null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final hint = find.byKey(const Key('voice_mic_bitrate_next_call'));

  Future<void> pump(WidgetTester tester, _Call call) async {
    // Tall enough for the whole page, so nothing needs scrolling to.
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(call.dispose);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(FakeMatrixClient()),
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
  }

  Future<void> choose(WidgetTester tester, int kbps) async {
    await tester.tap(find.text('$kbps kbit/s'));
    await tester.pumpAndSettle();
  }

  testWidgets('a bitrate changed during a call says when it applies', (
    tester,
  ) async {
    await pump(tester, _Call(128));
    expect(hint, findsNothing);

    await choose(tester, 64);
    expect(
      find.text(
        'This call stays at 128 kbit/s. Your choice applies from the next call.',
      ),
      findsOneWidget,
    );

    await choose(tester, 128);
    expect(hint, findsNothing);
  });

  testWidgets('the hint goes when the call ends', (tester) async {
    final call = _Call(128);
    await pump(tester, call);
    await choose(tester, 64);
    expect(hint, findsOneWidget);

    call.bitrate = null;
    await tester.pump();
    expect(hint, findsNothing);
  });

  testWidgets('outside a call there is no hint', (tester) async {
    await pump(tester, _Call(null));
    await choose(tester, 64);
    expect(hint, findsNothing);
  });
}
