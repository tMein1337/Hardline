// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/composer_insert.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/people/person_cards.dart';
import 'package:hardline/features/people/plain_chat.dart';
import 'package:hardline/features/shell/chat_windows.dart';
import 'package:hardline/features/shell/floating/floating_shell.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/features/spaces/space_summary.dart';
import 'package:hardline/theme/app_layout.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/call_view_prefs.dart';
import 'package:hardline/features/voice/call_view_provider.dart';
import 'package:hardline/features/shell/pane_drag.dart';
import 'package:hardline/features/voice/floating/call_stage.dart';
import 'package:hardline/features/voice/floating/side_call.dart';
import 'package:hardline/features/voice/floating/tile_menu.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/shell/floating/side_card.dart';
import 'package:hardline/features/voice/floating/stage_layout.dart';
import 'package:hardline/features/voice/live_participant.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/voice/speaking_participants.dart';
import 'package:hardline/features/voice/voice_participant.dart';
import 'package:hardline/features/voice/widgets/stream_badges.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!call:example.org';

LiveParticipant person(String name, {bool local = false}) => LiveParticipant(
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
  _Call(this.participants);

  @override
  List<LiveParticipant> participants;

  @override
  bool micMuted = false;

  @override
  bool deafened = false;

  bool left = false;

  void leaves(String name) {
    participants = [
      for (final p in participants)
        if (p.displayName != name) p,
    ];
    notifyListeners();
  }

  @override
  CallStatus get status => CallStatus.connected;

  @override
  String? get errorDetail => null;

  @override
  List<LocalShare> get shares => const [];

  @override
  bool isInCallFor(String roomId) => roomId == _room;

  bool inCall = true;

  @override
  bool get isInCall => inCall;

  void hangUp() {
    inCall = false;
    notifyListeners();
  }

  @override
  String? get roomId => _room;

  @override
  bool get cameraOn => false;

  @override
  bool get screenSharing => false;

  @override
  bool get micBlocked => false;

  @override
  bool get showMicBlocked => false;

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
  Future<void> leave() async => left = true;

  @override
  void setVideoPolicy({
    required ReceiveLimit limit,
    required ReceiveFps fps,
    required bool showCameras,
    required bool showScreens,
  }) {}

  /// People whose screen share comes in one quality only.
  final Set<String> oneQuality = {};

  @override
  bool sendsOneScreenQuality(String userId) => oneQuality.contains(userId);

  @override
  bool hasScreenAudio(String userId) => false;

  @override
  ReceiveLimit? personalReceiveLimit(String userId) => limits[userId];

  @override
  ReceiveLimit receiveLimitFor(String userId) =>
      limits[userId] ?? ReceiveLimit.none;

  final Map<String, ReceiveLimit> limits = {};

  @override
  ReceiveFps? personalReceiveFps(String userId) => rates[userId];

  @override
  ReceiveFps receiveFpsFor(String userId) => rates[userId] ?? ReceiveFps.none;

  final Map<String, ReceiveFps> rates = {};

  @override
  void setReceiveFps(String userId, ReceiveFps fps) {
    rates[userId] = fps;
    notifyListeners();
  }

  int? expected;
  num? received;

  @override
  int? expectedKbpsOf(CallVideoFeed feed, String userId) =>
      rates[userId] == ReceiveFps.fps15 ? 1500 : expected;

  @override
  num? receivedKbpsOf(CallVideoFeed feed) => received;

  @override
  void setReceiveLimit(String userId, ReceiveLimit? limit) {
    if (limit == null) {
      limits.remove(userId);
    } else {
      limits[userId] = limit;
    }
    notifyListeners();
  }

  /// The ping the top bar shows; null hides it.
  int? rtt;

  @override
  Future<int?> roundTripMs() async => rtt;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Chat windows that are there from the start.
class _Windows extends ChatWindows {
  _Windows(this.entries);

  final List<ChatWindowEntry> entries;
  final shown = <int>[];

  @override
  List<ChatWindowEntry> build() => entries;

  @override
  void show(int viewId) => shown.add(viewId);
}

/// Never drawn: the tile menu only asks whether a feed is a screen.
class _Track implements lk.VideoTrack {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('layout rules', () {
    test('auto focuses for a screen or a chosen tile', () {
      expect(
        effectiveLayout(CallLayout.auto, hasScreen: false, hasFocus: false),
        CallLayout.grid,
      );
      expect(
        effectiveLayout(CallLayout.auto, hasScreen: true, hasFocus: false),
        CallLayout.focus,
      );
      expect(
        effectiveLayout(CallLayout.grid, hasScreen: true, hasFocus: true),
        CallLayout.grid,
      );
    });

    test(
      'a bar that is not wanted still shows when hiding it gains nothing',
      () {
        // Very wide: one 16:9 tile is limited by the width, not the height,
        // so the bars' room is no use to it.
        final wide = decideBars(
          size: const Size(800, 1200),
          count: 1,
          layout: CallLayout.grid,
          wantTop: false,
          wantControls: false,
        );
        expect(wide, (top: true, controls: true));

        // Height-bound: both go.
        final tall = decideBars(
          size: const Size(2400, 700),
          count: 1,
          layout: CallLayout.grid,
          wantTop: false,
          wantControls: false,
        );
        expect(tall, (top: false, controls: false));

        // Wanted bars always show.
        expect(
          decideBars(
            size: const Size(2400, 700),
            count: 1,
            layout: CallLayout.grid,
            wantTop: true,
            wantControls: false,
          ),
          (top: true, controls: false),
        );
      },
    );

    test('call durations', () {
      expect(formatCallDuration(const Duration(seconds: 65)), '1:05');
      expect(
        formatCallDuration(const Duration(hours: 1, minutes: 2, seconds: 9)),
        '1:02:09',
      );
    });
  });

  group('prefs', () {
    test('round-trip and clamp the double-click time', () {
      const prefs = CallViewPrefs(
        layout: CallLayout.focus,
        hideBars: false,
        pip: true,
        doubleClickMs: 300,
        receiveLimit: ReceiveLimit.p720,
        receiveFps: ReceiveFps.fps15,
        screenShareFps: ScreenShareFps.fps60,
        showScreens: false,
        hiddenDisplay: HiddenStreamDisplay.remove,
        sendScreenLayers: false,
      );
      expect(
        CallViewPrefs.fromJson(
          jsonDecode(jsonEncode(prefs.toJson())) as Map<String, Object?>,
        ),
        prefs,
      );
      expect(
        CallViewPrefs.fromJson({'doubleClickMs': 5}).doubleClickMs,
        CallViewPrefs.minDoubleClickMs,
      );
      expect(
        CallViewPrefs.fromJson({'layout': 'nope'}).layout,
        CallLayout.auto,
      );
    });
  });

  group('what people send', () {
    test('the membership carries camera and screen, or says nothing', () {
      MatrixRtcMembership? parse(Map<String, Object?> extra) =>
          MatrixRtcMembership.fromContent(
            userId: '@a:x',
            content: {
              'application': 'm.call',
              'device_id': 'DEV',
              'created_ts': DateTime.now().millisecondsSinceEpoch,
              'foci_preferred': const [],
              ...extra,
            },
          );
      expect(
        parse({
          kStreamsKey: ['screen', 'camera', 'bogus'],
        })!.streams,
        {'screen', 'camera'},
      );
      expect(parse({kStreamsKey: <String>[]})!.streams, isEmpty);
      expect(parse({})!.streams, isNull);
    });

    testWidgets('LIVE and CAM, and "?" only where asked', (tester) async {
      VoiceParticipant v(Set<String>? streams) => VoiceParticipant(
        userId: '@a:x',
        deviceIds: const ['DEV'],
        displayName: 'A',
        avatarMxc: null,
        isSelf: false,
        streams: streams,
      );
      Future<void> show(Widget w) => tester.pumpWidget(
        MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: Center(child: w)),
        ),
      );
      await show(StreamBadges(participant: v({'screen', 'camera'})));
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('CAM'), findsOneWidget);
      await show(StreamBadges(participant: v(null)));
      expect(find.text('?'), findsNothing);
      await show(StreamBadges(participant: v(null), unknown: true));
      expect(find.text('?'), findsOneWidget);
    });
  });

  group('stage', () {
    late _Call call;
    late ProviderContainer container;

    Future<void> pump(
      WidgetTester tester, {
      Size size = const Size(1400, 900),
      Map<String, Object> prefs = const {},
      VoidCallback? onClose,
      VoidCallback? onSwap,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(prefs);
      final sp = await SharedPreferences.getInstance();
      final client = FakeMatrixClient()..addRoom(_room, name: 'Lounge');
      call = _Call([
        person('lena'),
        person('jonas'),
        person('kai', local: true),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(sp),
            clientProvider.overrideWithValue(client),
            callControllerProvider.overrideWithValue(call),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: CallStage(roomId: _room, onClose: onClose, onSwap: onSwap),
            ),
          ),
        ),
      );
      await tester.pump();
      container = ProviderScope.containerOf(
        tester.element(find.byType(CallStage)),
      );
    }

    testWidgets('on the right of two chats it can be closed, swapped and '
        'dragged', (tester) async {
      var closed = 0;
      var swapped = 0;
      await pump(tester, onClose: () => closed++, onSwap: () => swapped++);
      await tester.tap(find.byKey(const Key('split_swap')));
      await tester.tap(find.byKey(const Key('split_close')));
      expect((closed, swapped), (1, 1));

      final drag = await tester.startGesture(
        tester.getCenter(find.text('Lounge')),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-30, 0));
      await tester.pump();
      final data = container.read(paneDragProvider)?.data;
      expect((data?.roomId, data?.fromSecond), (_room, true));
      await drag.up();
      await tester.pump();
    });

    for (final width in [170.0, 320.0]) {
      testWidgets('the bars fit a side $width wide', (tester) async {
        var closed = 0;
        await pump(
          tester,
          size: Size(width, 700),
          prefs: {
            'call_view_v1': jsonEncode(
              const CallViewPrefs(
                alwaysShowTop: false,
                pinButtons: true,
              ).toJson(),
            ),
          },
          onClose: () => closed++,
          onSwap: () {},
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Lounge'), findsOneWidget);
        await tester.tap(find.byKey(const Key('split_close')));
        expect(closed, 1);
      });
    }

    testWidgets('shows everyone with both bars, and the bars act', (
      tester,
    ) async {
      await pump(
        tester,
        prefs: {
          'call_view_v1': jsonEncode(
            const CallViewPrefs(hideBars: false).toJson(),
          ),
        },
      );
      expect(find.text('lena'), findsOneWidget);
      expect(find.text('kai (you)'), findsOneWidget);
      expect(find.byKey(const Key('call_top_bar')), findsOneWidget);
      expect(find.textContaining('3 in call'), findsOneWidget);

      await tester.tap(find.byKey(const Key('call_top_side_card')));
      await tester.pump();
      expect(container.read(shellPrefsProvider).sideCardOpen, isTrue);

      await tester.tap(find.byKey(const Key('call_mic')));
      await tester.pump();
      expect(call.micMuted, isTrue);

      await tester.tap(find.byKey(const Key('call_layout')));
      await tester.pump();
      expect(container.read(callViewPrefsProvider).layout, CallLayout.focus);

      await tester.tap(find.byKey(const Key('call_show_chat')));
      await tester.pump();
      expect(container.read(timelinePreferredProvider), isTrue);

      await tester.tap(find.byKey(const Key('call_leave')));
      await tester.pump();
      expect(call.left, isTrue);
      // The clock.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('lets the background behind it show around the tiles', (
      tester,
    ) async {
      await pump(tester);
      final stage = tester.getRect(find.byType(CallStage));
      final fills = find.descendant(
        of: find.byType(CallStage),
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color.a == 1,
        ),
      );
      for (final fill in fills.evaluate()) {
        expect(tester.getRect(find.byWidget(fill.widget)), isNot(stage));
      }
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the top bar shows the ping once there is one', (tester) async {
      await pump(
        tester,
        prefs: {
          'call_view_v1': jsonEncode(
            const CallViewPrefs(hideBars: false).toJson(),
          ),
        },
      );
      expect(find.byKey(const Key('call_top_ping')), findsNothing);

      call.rtt = 24;
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('call_top_ping')), findsOneWidget);
      expect(find.text('24 ms'), findsOneWidget);

      call.rtt = 180;
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('180 ms'), findsOneWidget);
    });

    test('the ping turns amber, then red, as the round trip grows', () {
      const good = Color(0xFF00FF00);
      const fair = Color(0xFFFFFF00);
      const poor = Color(0xFFFF0000);
      expect(pingColor(24, good, fair, poor), good);
      expect(pingColor(150, good, fair, poor), good);
      expect(pingColor(220, good, fair, poor), fair);
      expect(pingColor(450, good, fair, poor), poor);
    });

    testWidgets('the call moves into the side card and back', (tester) async {
      await pump(
        tester,
        prefs: {
          'call_view_v1': jsonEncode(
            const CallViewPrefs(hideBars: false).toJson(),
          ),
        },
      );
      await tester.tap(find.byKey(const Key('call_to_side')));
      await tester.pump();
      expect(container.read(callInSideCardProvider), isTrue);
      expect(container.read(timelinePreferredProvider), isTrue);
      expect(container.read(shellPrefsProvider).sideCardOpen, isTrue);

      container.read(callInSideCardProvider.notifier).back();
      expect(container.read(callInSideCardProvider), isFalse);
      expect(container.read(timelinePreferredProvider), isFalse);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('both bars come and go with the mouse, if tiles gain', (
      tester,
    ) async {
      // Wide and low: the tiles are bound by the height.
      await pump(tester, size: const Size(3000, 600));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(1500, 200));
      await tester.pump();
      double opacity(String key) => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byKey(Key(key)),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      expect(opacity('call_top_bar'), 1);
      expect(opacity('call_control_bar'), 1);

      await tester.pump(kBarRest + const Duration(milliseconds: 100));
      expect(opacity('call_top_bar'), 0);
      expect(opacity('call_control_bar'), 0);

      // Any move brings both back, also far from the bottom.
      await mouse.moveTo(const Offset(1500, 100));
      await tester.pump();
      expect(opacity('call_top_bar'), 1);
      expect(opacity('call_control_bar'), 1);

      await tester.pump(kBarRest + const Duration(milliseconds: 100));
      expect(opacity('call_top_bar'), 0);
      expect(opacity('call_control_bar'), 0);
    });

    testWidgets('a single click focuses at once; two make it full screen', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('lena'));
      await tester.pump();
      expect(
        container.read(focusedTileProvider),
        'avatar|@lena:example.org:DEV',
      );
      // Avatars have no stream to show full screen: a double click on one
      // changes nothing.
      await tester.tap(find.text('lena'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('lena'));
      await tester.pump();
      expect(container.read(fullscreenTileProvider), isNull);
      await tester.pump(const Duration(seconds: 3));
    });
  });
  test('the side card is no longer the call once it has ended', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final call = _Call([]);
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        callControllerProvider.overrideWithValue(call),
      ],
    );
    addTearDown(container.dispose);
    container.listen(sideCardShowsCallProvider, (_, _) {});
    container.read(callInSideCardProvider.notifier).move();
    expect(container.read(sideCardShowsCallProvider), isTrue);

    call.hangUp();
    expect(container.read(sideCardShowsCallProvider), isFalse);
  });

  group('tile menu', () {
    Future<void> show(WidgetTester tester, _Call call, CallTile tile) async {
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
              body: Builder(
                builder: (context) =>
                    TileMenu(tile: tile, roomId: _room, host: context),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('says so when the streamer sends one quality only', (
      tester,
    ) async {
      final lena = person('lena');
      final call = _Call([lena]);
      final screen = CallTile(
        person: lena,
        feed: CallVideoFeed(
          key: '${lena.identity}|TR_1',
          track: _Track(),
          isScreenShare: true,
          isLocal: false,
        ),
      );

      await show(tester, call, screen);
      expect(find.byKey(const Key('tile_limit_p720')), findsOneWidget);
      expect(find.byKey(const Key('tile_limit_off')), findsNothing);

      call.oneQuality.add(lena.userId);
      await show(tester, call, screen);
      expect(find.byKey(const Key('tile_limit_p720')), findsNothing);
      expect(
        find.text('lena turned off lower qualities for their screen share'),
        findsOneWidget,
      );

      // The camera still has its layers.
      await show(tester, call, CallTile(person: lena));
      expect(find.byKey(const Key('tile_limit_p720')), findsOneWidget);
    });

    testWidgets('marks the chosen limit right away', (tester) async {
      final lena = person('lena');
      final call = _Call([lena]);
      await show(tester, call, CallTile(person: lena));

      Color? fill(ReceiveLimit limit) {
        final chip = tester.widget<Container>(
          find.descendant(
            of: find.byKey(Key('tile_limit_${limit.name}')),
            matching: find.byType(Container),
          ),
        );
        return (chip.decoration! as ShapeDecoration).color;
      }

      final selected = fill(ReceiveLimit.none);
      expect(fill(ReceiveLimit.p720), isNot(selected));

      await tester.tap(find.byKey(const Key('tile_limit_p720')));
      await tester.pump();
      expect(call.limits[lena.userId], ReceiveLimit.p720);
      expect(fill(ReceiveLimit.p720), selected);
      expect(fill(ReceiveLimit.none), isNot(selected));
    });

    testWidgets('scrolls to its last row in a short window', (tester) async {
      tester.view.physicalSize = const Size(900, 260);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final lena = person('lena');
      await show(tester, _Call([lena]), CallTile(person: lena));
      expect(tester.takeException(), isNull);

      final last = find.byType(ContextMenuRow).last;
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
    });

    testWidgets('limits the frame rate and says what the stream takes', (
      tester,
    ) async {
      final lena = person('lena');
      final call = _Call([lena])..expected = 2500;
      await show(
        tester,
        call,
        CallTile(
          person: lena,
          feed: CallVideoFeed(
            key: '${lena.identity}|TR_1',
            track: _Track(),
            isScreenShare: true,
            isLocal: false,
          ),
        ),
      );
      expect(find.text('up to 2.5 Mbit/s'), findsOneWidget);

      call.received = 1800;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('1.8 of up to 2.5 Mbit/s'), findsOneWidget);

      await tester.tap(find.byKey(const Key('tile_fps_fps15')));
      await tester.pump();
      expect(call.rates[lena.userId], ReceiveFps.fps15);
      expect(find.text('Frame rate up to'), findsOneWidget);
      expect(find.text('1.8 of up to 1.5 Mbit/s'), findsOneWidget);

      // Nothing to receive, nothing to say.
      await show(tester, call, CallTile(person: lena));
      expect(find.byKey(const Key('tile_bandwidth')), findsNothing);
    });
  });

  // The call covers the chat, so there used to be no composer to type into.
  group('Mention on a profile card during a call', () {
    const lena = PersonRef(userId: '@lena:example.org', displayName: 'lena');
    late ProviderContainer container;
    late _Call call;

    Future<void> pump(
      WidgetTester tester, {
      List<ChatWindowEntry> windows = const [],
    }) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = FakeMatrixClient()
        ..addRoom(_room, name: 'Lounge', members: [lena.userId]);
      call = _Call([person('lena'), person('me', local: true)]);
      container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          callControllerProvider.overrideWithValue(call),
          if (windows.isNotEmpty)
            chatWindowsProvider.overrideWith(() => _Windows(windows)),
        ],
      );
      addTearDown(container.dispose);
      container.read(selectedSpaceIdProvider.notifier).select(kOtherRoomsId);
      container
          .read(selectedRoomIdsProvider.notifier)
          .select(spaceId: kOtherRoomsId, roomId: _room);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            // The test font is far wider than the real one.
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(0.6)),
              child: child!,
            ),
            home: const Scaffold(body: FloatingShell(layout: AppLayout.simple)),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> mention(WidgetTester tester) async {
      showProfileCard(tester.element(find.byType(CallStage)), lena);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('profile_mention')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    /// Lets the timers of the call and of the typing notice run out.
    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await tester.pump(const Duration(minutes: 1));
    }

    TextField composer(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(const Key('composer_field')));

    for (final open in [false, true]) {
      testWidgets(
        'opens the chat beside the call, side card ${open ? 'open' : 'closed'}',
        (tester) async {
          await pump(tester);
          await container
              .read(shellPrefsProvider.notifier)
              .setSideCard(open: open);
          await tester.pump(const Duration(seconds: 1));
          expect(find.byKey(const Key('side_chat')), findsNothing);

          await mention(tester);
          expect(find.byType(CallStage), findsOneWidget);
          expect(container.read(sideCardShownProvider), isTrue);
          expect(find.byKey(const Key('side_chat')), findsOneWidget);
          expect(composer(tester).controller!.text, '@lena ');
          expect(composer(tester).focusNode!.hasFocus, isTrue);

          // The chat is there already: typed in once more, not twice.
          await mention(tester);
          expect(composer(tester).controller!.text, '@lena @lena ');

          // Closed and opened again, the chat does not repeat the mention.
          container.read(sideChatShownProvider.notifier).set(false);
          await tester.pump(const Duration(seconds: 1));
          container.read(sideChatShownProvider.notifier).set(true);
          await tester.pump(const Duration(seconds: 1));
          expect(composer(tester).controller!.text, '@lena @lena ');
          await close(tester);
        },
      );
    }

    testWidgets('shows the chat in place of the call without a side card', (
      tester,
    ) async {
      await pump(tester);
      // The side card holds the call itself.
      container.read(callInSideCardProvider.notifier).move();
      container.read(timelinePreferredProvider.notifier).showCall();
      await tester.pump(const Duration(seconds: 1));

      await mention(tester);
      expect(find.byType(CallStage), findsNothing);
      expect(composer(tester).controller!.text, '@lena ');
      await close(tester);
    });

    testWidgets('says there that a new chat is not encrypted', (tester) async {
      await pump(tester);
      container.read(plainChatsProvider.notifier).add((
        account: container.read(clientProvider).userID,
        roomId: _room,
      ), PlainChatReason.homeserver);
      await mention(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('side_chat')),
          matching: find.byKey(const Key('plain_chat_note')),
        ),
        findsOneWidget,
      );
      await close(tester);
    });

    testWidgets('works though the tile it was opened from is gone', (
      tester,
    ) async {
      await pump(tester);
      final tile = find.descendant(
        of: find.byType(CallStage),
        matching: find.text('lena'),
      );
      showProfileCard(tester.element(tile), lena);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      call.leaves('lena');
      await tester.pump();
      expect(tile, findsNothing);

      await tester.tap(find.byKey(const Key('profile_mention')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('side_chat')), findsOneWidget);
      expect(composer(tester).controller!.text, '@lena ');
      await close(tester);
    });

    testWidgets('brings the window forward that has the chat', (tester) async {
      await pump(
        tester,
        // Minimised: the call is on no stage that can be seen.
        windows: [
          const ChatWindowEntry(viewId: 7, roomId: _room, visible: false),
        ],
      );
      expect(find.byType(CallStage), findsNothing);
      showProfileCard(tester.element(find.byType(FloatingShell)), lena);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('profile_mention')));
      await tester.pump();

      final windows = container.read(chatWindowsProvider.notifier) as _Windows;
      expect(windows.shown, [7]);
      expect(container.read(timelinePreferredProvider), isTrue);
      expect(container.read(composerInsertProvider)?.text, '@lena');
      await tester.pump(const Duration(seconds: 1));
      await close(tester);
    });
  });
}
