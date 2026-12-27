// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/live_participant.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/speaking_participants.dart';
import 'package:hardline/features/voice/voice_participant.dart';
import 'package:hardline/features/voice/voice_prefs_controller.dart';
import 'package:hardline/features/voice/widgets/voice_participant_row.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!call:example.org';

LiveParticipant _live(String device) => LiveParticipant(
  userId: '@lena:example.org',
  identity: '@lena:example.org:$device',
  deviceId: device,
  displayName: 'lena',
  avatarMxc: null,
  isLocal: false,
  micMuted: false,
  feeds: const [],
);

class _Call extends ChangeNotifier implements LiveKitCallController {
  _Call({required this.joined});

  final bool joined;

  @override
  bool micMuted = false;

  @override
  bool deafened = false;

  @override
  List<LiveParticipant> participants = const [];

  @override
  bool get micBlocked => false;

  @override
  bool isInCallFor(String roomId) => joined && roomId == _room;

  @override
  bool isScreenSharing(String userId) => false;

  @override
  bool? isMicMuted(String userId) => null;

  @override
  bool hasScreenAudio(String userId) => false;

  @override
  final ValueNotifier<SpeakingParticipants> speaking = ValueNotifier(
    const SpeakingParticipants.silent(),
  );

  @override
  Future<void> setMicMuted(bool muted, {bool persist = true}) async {
    micMuted = muted;
    notifyListeners();
  }

  @override
  Future<void> setDeafened(bool value) async {
    deafened = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Call call;
  late ProviderContainer container;
  late ValueNotifier<bool> inCall;

  Future<void> openMenu(
    WidgetTester tester, {
    required bool self,
    bool joined = true,
    List<String> devices = const ['DEV'],
  }) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    call = _Call(joined: joined);
    inCall = ValueNotifier(true);
    addTearDown(inCall.dispose);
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
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 260,
                child: ValueListenableBuilder(
                  valueListenable: inCall,
                  builder: (_, here, _) => here
                      ? VoiceParticipantRow(
                          roomId: _room,
                          participant: VoiceParticipant(
                            userId: self
                                ? '@kai:example.org'
                                : '@lena:example.org',
                            deviceIds: devices,
                            displayName: self ? 'kai' : 'lena',
                            avatarMxc: null,
                            isSelf: self,
                          ),
                        )
                      : const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.byType(VoiceParticipantRow)),
    );
    await tester.tap(
      find.byType(VoiceParticipantRow),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('user_audio_menu')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  }

  testWidgets('your own row has your microphone and headphones, no volume', (
    tester,
  ) async {
    await openMenu(tester, self: true);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('Mute for me'), findsNothing);
    expect(find.text('Follow in Activity'), findsNothing);
    expect(find.text('Profile'), findsOneWidget);

    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(call.micMuted, isTrue);
    expect(find.byKey(const Key('user_audio_menu')), findsNothing);

    await tester.tap(
      find.byType(VoiceParticipantRow),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Unmute'), findsOneWidget);
    await tester.tap(find.text('Deafen'));
    await tester.pumpAndSettle();
    expect(call.deafened, isTrue);
  });

  testWidgets('a call you are not in leaves only your profile', (tester) async {
    await openMenu(tester, self: true, joined: false);
    expect(find.text('Mute'), findsNothing);
    expect(find.text('Deafen'), findsNothing);
    expect(find.text('Profile'), findsOneWidget);
  });

  testWidgets('somebody else has a volume per device and mute for me', (
    tester,
  ) async {
    await openMenu(tester, self: false, devices: ['A', 'B']);
    expect(find.byKey(const Key('user_volume_A')), findsOneWidget);
    expect(find.byKey(const Key('user_volume_B')), findsOneWidget);
    expect(find.text('Follow in Activity'), findsOneWidget);

    await tester.tap(find.text('Mute for me'));
    await tester.pumpAndSettle();
    expect(
      container
          .read(voicePrefsProvider)
          .forUser('@lena:example.org')
          .locallyMuted,
      isTrue,
    );
  });

  testWidgets('the profile opens although the person has just left', (
    tester,
  ) async {
    await openMenu(tester, self: false);
    inCall.value = false;
    await tester.pump();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('@lena:example.org'), findsOneWidget);
  });

  testWidgets('a volume near 100% becomes exactly 100%', (tester) async {
    await openMenu(tester, self: false);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeEnd!(1.4);
    await tester.pump();
    // Only in the card: the row in the room list never shows a figure.
    expect(find.text('140%'), findsOneWidget);
    slider.onChangeEnd!(1.02);
    await tester.pump();
    expect(
      container
          .read(voicePrefsProvider)
          .audioFor('@lena:example.org', 'DEV')
          .micVolume,
      1,
    );
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('a volume is still there after a restart, also when the person '
      'has signed in again', (tester) async {
    await openMenu(tester, self: false, devices: ['A', 'B']);
    final slider = tester.widget<Slider>(
      find.descendant(
        of: find.byKey(const Key('user_volume_A')),
        matching: find.byType(Slider),
      ),
    );
    slider.onChanged!(0.6);
    slider.onChangeEnd!(0.4);
    await tester.pump();

    // Read from the stored preferences, as the next start does.
    container.invalidate(voicePrefsProvider);
    final prefs = container.read(voicePrefsProvider);
    double mic(String device) =>
        prefs.audioFor('@lena:example.org', device).micVolume;
    expect(mic('A'), 0.4);
    expect(mic('B'), 1);
    expect(mic('NEW'), 0.4);
  });

  testWidgets('a device that joined since the card opened keeps its volume', (
    tester,
  ) async {
    await openMenu(tester, self: false, devices: ['A']);
    call.participants = [_live('A'), _live('B')];
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(0.2);
    await tester.pump();

    final prefs = container.read(voicePrefsProvider);
    expect(prefs.audioFor('@lena:example.org', 'A').micVolume, 0.2);
    expect(prefs.audioFor('@lena:example.org', 'B').micVolume, 1);
  });

  testWidgets('a mute stored for yourself shows and can be undone', (
    tester,
  ) async {
    // It silences your other device in the call.
    await openMenu(tester, self: true);
    final notifier = container.read(voicePrefsProvider.notifier);
    await notifier.setUserLocallyMuted('@kai:example.org', true);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.volume_off), findsOneWidget);

    await tester.tap(find.text('Unmute for me'));
    await tester.pumpAndSettle();
    expect(
      container
          .read(voicePrefsProvider)
          .forUser('@kai:example.org')
          .locallyMuted,
      isFalse,
    );
    expect(find.byIcon(Icons.volume_off), findsNothing);
  });
}
