// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/speaking_participants.dart';
import 'package:hardline/features/voice/voice_participant.dart';
import 'package:hardline/features/voice/widgets/voice_participant_row.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:hardline/theme/theme_context.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!voice:example.org';
const _lena = '@lena:example.org';

class _Call extends ChangeNotifier implements LiveKitCallController {
  bool joined = false;
  bool? lenaMuted;

  @override
  bool deafened = false;

  void changed() => notifyListeners();

  @override
  bool isInCallFor(String roomId) => joined && roomId == _room;

  @override
  bool isScreenSharing(String userId) => false;

  @override
  bool? isMicMuted(String userId) => lenaMuted;

  @override
  final ValueNotifier<SpeakingParticipants> speaking = ValueNotifier(
    const SpeakingParticipants.silent(),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Call call;

  setUp(() => call = _Call());

  Future<void> show(
    WidgetTester tester, {
    bool muted = false,
    bool deafened = false,
    bool self = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(sp),
          clientProvider.overrideWithValue(FakeMatrixClient()),
          callControllerProvider.overrideWithValue(call),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: VoiceParticipantRow(
              roomId: _room,
              participant: VoiceParticipant(
                userId: _lena,
                deviceIds: const ['DEV'],
                displayName: 'lena',
                avatarMxc: null,
                isSelf: self,
                muted: muted,
                deafened: deafened,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void expectIcons({required bool mic, required bool headset}) {
    expect(find.byIcon(Icons.mic_off), mic ? findsOneWidget : findsNothing);
    expect(
      find.byIcon(Icons.headset_off),
      headset ? findsOneWidget : findsNothing,
    );
  }

  testWidgets('shows mute from the membership without joining', (tester) async {
    await show(tester, muted: true);
    expectIcons(mic: true, headset: false);
    expect(find.byTooltip('Muted'), findsOneWidget);
  });

  testWidgets('shows nothing for an open microphone', (tester) async {
    await show(tester);
    expectIcons(mic: false, headset: false);
  });

  testWidgets('names are as large as channel names and equally bright', (
    tester,
  ) async {
    for (final self in [false, true]) {
      await show(tester, self: self);
      final name = find.text('lena');
      final text = tester.element(name).text;
      final style = tester.widget<Text>(name).style!;
      expect(style.fontSize, text.channelName.fontSize);
      expect(style.color, tester.element(name).colors.textPrimary);
    }
  });

  testWidgets('deafened hides the microphone', (tester) async {
    await show(tester, muted: true, deafened: true);
    expectIcons(mic: false, headset: true);
  });

  testWidgets('in the call, LiveKit decides and is followed live', (
    tester,
  ) async {
    call
      ..joined = true
      ..lenaMuted = false;
    await show(tester, muted: true);
    expectIcons(mic: false, headset: false);

    call
      ..lenaMuted = true
      ..changed();
    await tester.pump();
    expectIcons(mic: true, headset: false);
  });

  testWidgets('your own headphones follow the switch, not the membership', (
    tester,
  ) async {
    call
      ..joined = true
      ..lenaMuted = true
      ..deafened = true;
    await show(tester, self: true);
    expectIcons(mic: false, headset: true);
  });
}
