// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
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
    required bool floating,
    String? selectedRoom,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final client = FakeMatrixClient()..addRoom(_room, name: 'Lounge');
    call = _Call();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(sp),
          clientProvider.overrideWithValue(client),
          callControllerProvider.overrideWithValue(call),
          selectedRoomIdProvider.overrideWithValue(selectedRoom),
        ],
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: floating,
          ),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: SizedBox(width: 272, child: VoiceStatusFooter()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('floating layouts show a tile whose buttons act', (tester) async {
    await pump(tester, floating: true);
    expect(find.byKey(const Key('call_tile')), findsOneWidget);
    expect(find.textContaining('Lounge'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.mic));
    await tester.pump();
    expect(call.micMuted, isTrue);
    expect(find.byIcon(Icons.mic_off), findsOneWidget);

    await tester.tap(find.byIcon(Icons.call_end));
    expect(call.left, isTrue);
  });

  testWidgets('the tile steps aside while the call fills the view', (
    tester,
  ) async {
    await pump(tester, floating: true, selectedRoom: _room);
    expect(find.byKey(const Key('call_tile')), findsNothing);
    expect(find.byIcon(Icons.call_end), findsNothing);
  });

  testWidgets('the legacy layout keeps its bar', (tester) async {
    await pump(tester, floating: false);
    expect(find.byKey(const Key('call_tile')), findsNothing);
    expect(find.byType(IconButton), findsNWidgets(5));
  });
}
