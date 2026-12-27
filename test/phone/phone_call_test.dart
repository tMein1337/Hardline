// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/util/snapshot_list.dart';
import 'package:hardline/features/chat/backgrounds/chat_background.dart';
import 'package:hardline/features/phone/phone_call.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/call_view_prefs.dart';
import 'package:hardline/features/voice/call_view_provider.dart';
import 'package:hardline/features/voice/floating/call_stage.dart';
import 'package:hardline/features/voice/live_participant.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/speaking_participants.dart';
import 'package:hardline/features/voice/voice_participant.dart';
import 'package:hardline/features/voice/voice_participants_provider.dart';
import 'package:hardline/features/voice/widgets/mic_blocked_card.dart';
import 'package:hardline/core/platform/browser_media.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!call:example.org';
const _other = '!other:example.org';

LiveParticipant _person(String name, {bool local = false}) => LiveParticipant(
  userId: '@$name:example.org',
  identity: '@$name:example.org:DEV',
  deviceId: 'DEV',
  displayName: name,
  avatarMxc: null,
  isLocal: local,
  micMuted: false,
  feeds: const [],
);

class _Call extends ChangeNotifier implements LiveKitCallController {
  _Call(this.participants, {this.inRoom = _room});

  @override
  List<LiveParticipant> participants;

  /// The room whose call we are in; null for none.
  String? inRoom;

  @override
  bool micMuted = false;

  @override
  bool deafened = false;

  @override
  bool micBlocked = false;

  bool listened = false;
  bool left = false;
  int retries = 0;

  @override
  bool get showMicBlocked => micBlocked && !listened;
  @override
  MicProblem get micProblem => MicProblem.refused;

  @override
  void listenOnly() {
    listened = true;
    notifyListeners();
  }

  @override
  void showMicBlockedCard() {
    listened = false;
    notifyListeners();
  }

  @override
  Future<bool> retryMicrophone() async {
    retries++;
    return false;
  }

  @override
  bool isInCallFor(String roomId) => roomId == inRoom;

  @override
  bool get isInCall => inRoom != null;

  @override
  CallStatus get status =>
      inRoom == null ? CallStatus.idle : CallStatus.connected;

  @override
  String? get roomId => inRoom;

  @override
  DateTime? get connectedSince => DateTime.now();

  @override
  bool cameraOn = false;

  @override
  bool get screenSharing => false;

  @override
  List<HiddenStream> get hiddenStreams => const [];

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
  Future<void> setCameraEnabled(bool enabled) async {
    cameraOn = enabled;
    notifyListeners();
  }

  @override
  Future<void> setDeafened(bool deafened) async {
    this.deafened = deafened;
    notifyListeners();
  }

  @override
  Future<void> leave() async => left = true;

  @override
  Future<int?> roundTripMs() async => 40;

  @override
  void setVideoPolicy({
    required ReceiveLimit limit,
    required ReceiveFps fps,
    required bool showCameras,
    required bool showScreens,
  }) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakeMatrixClient client;
  late _Call call;

  setUp(() {
    debugPhoneLayoutEverywhere = true;
    client = FakeMatrixClient()
      ..addRoom(_room, name: 'Lounge')
      ..addRoom(_other, name: 'Elsewhere');
  });

  tearDown(() => debugPhoneLayoutEverywhere = false);

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    List<VoiceParticipant> live = const [],
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          callControllerProvider.overrideWithValue(call),
          voiceParticipantsProvider.overrideWith(
            (ref, roomId) => ListSnapshot(roomId == _room ? live : const []),
          ),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
  }

  group('the call on a phone', () {
    testWidgets('shows everybody and the four buttons, which act', (
      tester,
    ) async {
      call = _Call([
        _person('ana'),
        _person('ben'),
        _person('me', local: true),
      ]);
      await pump(tester, const PhoneCallStage(roomId: _room));

      expect(find.byKey(const Key('phone_call_grid')), findsOneWidget);
      expect(find.text('Lounge'), findsOneWidget);
      expect(find.textContaining('3 in call'), findsOneWidget);
      // No Share: phone browsers cannot share a screen.
      expect(find.byKey(const Key('call_share')), findsNothing);
      expect(find.text('Mic'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_call_mic')));
      await tester.pump();
      expect(call.micMuted, isTrue);
      expect(find.text('Muted'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_call_camera')));
      await tester.pump();
      expect(call.cameraOn, isTrue);

      await tester.tap(find.byKey(const Key('phone_call_leave')));
      expect(call.left, isTrue);
    });

    testWidgets('the mic undeafens rather than talking behind "muted"', (
      tester,
    ) async {
      call = _Call([_person('ana'), _person('me', local: true)])
        ..deafened = true
        ..micMuted = true;
      await pump(tester, const PhoneCallStage(roomId: _room));
      expect(find.text('Muted'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_call_mic')));
      await tester.pump();
      expect(call.deafened, isFalse);
    });

    testWidgets('a swipe over a tile is no tap', (tester) async {
      call = _Call([
        _person('ana'),
        _person('ben'),
        _person('me', local: true),
      ]);
      final container = await pump(tester, const PhoneCallStage(roomId: _room));
      final tile = find.byType(CallEntryView).first;

      await tester.drag(tile, const Offset(0, -60));
      await tester.pump();
      expect(container.read(focusedTileProvider), isNull);

      await tester.tap(tile);
      await tester.pump();
      expect(container.read(focusedTileProvider), isNotNull);
    });

    testWidgets('the background chosen for the room is behind the tiles', (
      tester,
    ) async {
      call = _Call([_person('ana'), _person('me', local: true)]);
      final container = await pump(tester, const PhoneCallStage(roomId: _room));
      ChatBackdrop shown() => tester
          .widget<ChatBackdropView>(find.byType(ChatBackdropView))
          .background
          .kind;
      expect(shown(), ChatBackdrop.aurora);

      container
          .read(chatBackgroundsProvider.notifier)
          .choose(_room, ChatBackdrop.dots);
      await tester.pump();
      expect(shown(), ChatBackdrop.dots);
    });

    testWidgets('alone, it says so', (tester) async {
      call = _Call([_person('me', local: true)]);
      await pump(tester, const PhoneCallStage(roomId: _room));
      expect(find.text('Waiting for others'), findsOneWidget);
    });

    testWidgets('More opens the sheet; Deafen works from there', (
      tester,
    ) async {
      call = _Call([_person('ana'), _person('me', local: true)]);
      await pump(tester, const PhoneCallStage(roomId: _room));

      await tester.tap(find.byKey(const Key('phone_call_more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('phone_call_more_sheet')), findsOneWidget);
      expect(find.text('People in the call'), findsOneWidget);
      expect(find.text('Voice and video settings'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_call_deafen')));
      await tester.pump();
      expect(call.deafened, isTrue);

      await tester.tap(find.byKey(const Key('phone_call_more_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('phone_call_more_sheet')), findsNothing);
    });

    testWidgets('minimizing closes the chat and keeps the call', (
      tester,
    ) async {
      call = _Call([_person('ana'), _person('me', local: true)]);
      final container = await pump(tester, const PhoneCallStage(roomId: _room));
      final spaceId = container.read(selectedSpaceIdProvider);
      container
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: spaceId, roomId: _room);
      await tester.pump();

      await tester.tap(find.byKey(const Key('phone_call_minimize')));
      await tester.pump();
      expect(container.read(selectedRoomIdProvider), isNull);
      expect(container.read(timelinePreferredProvider), isTrue);
      expect(call.left, isFalse);
    });

    testWidgets('a blocked microphone: the card, then listen only', (
      tester,
    ) async {
      call = _Call([_person('ana'), _person('me', local: true)])
        ..micBlocked = true;
      await pump(tester, const PhoneCallStage(roomId: _room));

      expect(find.byType(MicBlockedCard), findsOneWidget);
      expect(find.byKey(const Key('phone_call_grid')), findsNothing);
      expect(find.text('Blocked'), findsOneWidget);

      await tester.tap(find.byKey(const Key('mic_blocked_try_again')));
      await tester.pump();
      expect(call.retries, 1);

      await tester.tap(find.byKey(const Key('mic_blocked_listen_only')));
      await tester.pump();
      expect(find.byType(MicBlockedCard), findsNothing);
      expect(find.byKey(const Key('phone_call_grid')), findsOneWidget);

      // The mic button brings the card back rather than unmuting.
      await tester.tap(find.byKey(const Key('phone_call_mic')));
      await tester.pump();
      expect(find.byType(MicBlockedCard), findsOneWidget);
      expect(call.micMuted, isFalse);
    });
  });

  group('the strip under a chat', () {
    testWidgets('offers Join for a call running here', (tester) async {
      call = _Call(const [], inRoom: null);
      await pump(
        tester,
        const PhoneCallStrip(roomId: _room),
        live: const [
          VoiceParticipant(
            userId: '@ana:example.org',
            deviceIds: ['DEV'],
            displayName: 'ana',
            avatarMxc: null,
            isSelf: false,
          ),
        ],
      );
      expect(find.byKey(const Key('phone_call_join')), findsOneWidget);
      expect(find.text('Call in progress'), findsOneWidget);
    });

    testWidgets('offers Open once we are in it', (tester) async {
      call = _Call([_person('me', local: true)]);
      final container = await pump(tester, const PhoneCallStrip(roomId: _room));
      container.read(timelinePreferredProvider.notifier).showTimeline();
      await tester.tap(find.byKey(const Key('phone_call_open')));
      await tester.pump();
      expect(container.read(timelinePreferredProvider), isFalse);
      expect(container.read(selectedRoomIdProvider), _room);
    });

    testWidgets('in another chat, it is the way back to the call', (
      tester,
    ) async {
      call = _Call([_person('me', local: true)]);
      await pump(tester, const PhoneCallStrip(roomId: _other));
      expect(find.byKey(const Key('phone_call_bar')), findsOneWidget);
      expect(find.text('Lounge'), findsOneWidget);

      await tester.tap(find.byKey(const Key('phone_call_bar_leave')));
      expect(call.left, isTrue);
    });

    testWidgets('says nothing where nothing runs', (tester) async {
      call = _Call(const [], inRoom: null);
      await pump(tester, const PhoneCallStrip(roomId: _room));
      expect(find.byKey(const Key('phone_call_room_strip')), findsNothing);
      expect(find.byKey(const Key('phone_call_bar')), findsNothing);
    });
  });

  test('the blocked microphone is explained per browser', () {
    final hints = {for (final kind in BrowserKind.values) micBlockedHint(kind)};
    expect(hints, hasLength(BrowserKind.values.length));
  });
}
