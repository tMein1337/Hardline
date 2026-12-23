// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/core/platform/browser_media.dart';
import 'package:hardline/features/voice/widgets/mic_blocked_card.dart';
import 'package:hardline/features/voice/widgets/voice_status_footer.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!call:example.org';

class _Call extends ChangeNotifier implements LiveKitCallController {
  @override
  bool micMuted = false;

  @override
  bool deafened = false;

  bool left = false;

  @override
  CallStatus get status => CallStatus.connected;

  @override
  String? get errorDetail => null;

  @override
  String? get error => null;

  @override
  bool get isInCall => true;

  @override
  bool isInCallFor(String roomId) => roomId == _room;

  @override
  String? get roomId => _room;

  @override
  bool get cameraOn => false;

  @override
  bool get screenSharing => false;

  @override
  bool get micBlocked => false;

  @override
  bool showMicBlocked = false;

  @override
  MicProblem get micProblem => MicProblem.refused;

  @override
  Future<bool> retryMicrophone() async => false;

  @override
  void listenOnly() {}

  @override
  List<LocalShare> get shares => const [];

  @override
  Future<void> setMicMuted(bool muted, {bool persist = true}) async {
    micMuted = muted;
    notifyListeners();
  }

  @override
  Future<void> leave() async => left = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Call call;

  Future<void> pump(
    WidgetTester tester, {
    String? selectedRoom,
    bool last = false,
    bool micBlocked = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final client = FakeMatrixClient()..addRoom(_room, name: 'Lounge');
    call = _Call()..showMicBlocked = micBlocked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(sp),
          clientProvider.overrideWithValue(client),
          callControllerProvider.overrideWithValue(call),
          selectedRoomIdProvider.overrideWithValue(selectedRoom),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: SizedBox(width: 272, child: VoiceStatusFooter(last: last)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a tile whose buttons act', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('call_tile')), findsOneWidget);
    expect(find.textContaining('Lounge'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.mic));
    await tester.pump();
    expect(call.micMuted, isTrue);
    expect(find.byIcon(Icons.mic_off), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end));
    expect(call.left, isTrue);
  });

  testWidgets('the tile stays while the call fills the view', (tester) async {
    await pump(tester, selectedRoom: _room);
    expect(find.byKey(const Key('call_tile')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end));
    expect(call.left, isTrue);
  });

  testWidgets('only the big view shows the microphone card', (tester) async {
    await pump(tester, selectedRoom: _room, micBlocked: true);
    expect(find.byKey(const Key('call_tile')), findsOneWidget);
    expect(find.byType(MicBlockedCard), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, micBlocked: true);
    expect(find.byType(MicBlockedCard), findsOneWidget);
  });

  testWidgets('at the end of the card the gaps match on every side', (
    tester,
  ) async {
    await pump(tester, last: true);
    final outer = tester.getRect(find.byType(VoiceStatusFooter));
    final tile = tester.getRect(
      find
          .descendant(
            of: find.byKey(const Key('call_tile')),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final first = tester.getRect(find.byIcon(Icons.videocam_off)).center.dx;
    final hangUp = tester.getRect(find.byIcon(Icons.call_end)).center;

    expect(tile.left - outer.left, 6);
    expect(outer.right - tile.right, 6);
    expect(outer.bottom - tile.bottom, 6);
    expect(first - tile.left, tile.right - hangUp.dx);
    expect(tile.bottom - hangUp.dy, tile.right - hangUp.dx);
  });
}
