// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/call_view_prefs.dart';
import 'package:hardline/features/voice/call_view_provider.dart';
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

  @override
  bool isInCallFor(String roomId) => roomId == _room;

  @override
  bool isInCall = true;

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
  ReceiveLimit? personalReceiveLimit(String userId) => null;

  @override
  ReceiveLimit receiveLimitFor(String userId) => ReceiveLimit.none;

  /// The ping the top bar shows; null hides it.
  int? rtt;

  @override
  Future<int?> roundTripMs() async => rtt;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
            home: const Scaffold(body: CallStage(roomId: _room)),
          ),
        ),
      );
      await tester.pump();
      container = ProviderScope.containerOf(
        tester.element(find.byType(CallStage)),
      );
    }

    testWidgets('the side card keeps room for the call while it is there', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final sp = await SharedPreferences.getInstance();
      final call = _Call([person('lena')])..isInCall = false;
      late double least;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(sp),
            clientProvider.overrideWithValue(FakeMatrixClient()),
            callControllerProvider.overrideWithValue(call),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              least = minSideCardHeight(ref, second: false);
              return const SizedBox();
            },
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
      );
      expect(least, kMinSideCardHeight);

      call.isInCall = true;
      call.notifyListeners();
      container.read(callInSideCardProvider.notifier).move();
      await tester.pump();
      expect(least, kMinSideCardHeightCall);

      call.isInCall = false;
      call.notifyListeners();
      await tester.pump();
      expect(least, kMinSideCardHeight);
    });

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

    testWidgets('the bars go when the mouse rests, if the tiles gain', (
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
      // Away from the bottom, the control bar is not wanted.
      expect(opacity('call_control_bar'), 0);

      await mouse.moveTo(const Offset(1500, 560));
      await tester.pump();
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
  });
}
