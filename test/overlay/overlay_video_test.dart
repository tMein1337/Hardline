// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStreamTrack;
import 'package:hardline/features/overlay/overlay_channel.dart';
import 'package:hardline/features/overlay/overlay_controller.dart';
import 'package:hardline/features/overlay/overlay_layout.dart';
import 'package:hardline/features/overlay/overlay_prefs_state.dart';
import 'package:hardline/features/overlay/overlay_video.dart';
import 'package:hardline/features/overlay/overlay_wire.dart';
import 'package:hardline/features/overlay/widgets/overlay_hud.dart';
import 'package:hardline/features/voice/live_participant.dart';
import 'package:hardline/features/voice/speaking_participants.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

// Video in the call overlay. The renderer itself is native (a flutter_webrtc
// texture created on the overlay's engine) and is exercised by the Windows
// build; what is tested here is everything around it: which feeds get a
// renderer, when they are let go, and what the HUD makes of the result.

class _MediaTrack extends Fake implements MediaStreamTrack {
  _MediaTrack(this.id);

  @override
  final String id;
}

var _mediaTracks = 0;

class _Track extends Fake implements lk.VideoTrack {
  @override
  MediaStreamTrack mediaStreamTrack = _MediaTrack('m${++_mediaTracks}');
}

class _Renderer implements OverlayVideoRenderer {
  _Renderer(this.textureId, this.track);

  final lk.VideoTrack track;

  @override
  final int textureId;

  final _frame = ValueNotifier(const OverlayVideoFrame());
  final drawnSizes = <Size>[];
  bool disposed = false;

  @override
  ValueListenable<OverlayVideoFrame> get frame => _frame;

  set frameValue(OverlayVideoFrame value) => _frame.value = value;

  @override
  bool shows(lk.VideoTrack track) => identical(track, this.track);

  @override
  void setDrawnSize(Size logical) => drawnSizes.add(logical);

  @override
  Future<void> dispose() async => disposed = true;
}

class _Channel extends OverlayChannel {
  final pushed = <String>[];
  final shownWith = <String>[];

  final _events = StreamController<String>.broadcast(sync: true);

  /// The overlay isolate speaking.
  void say(String payload) => _events.add(payload);

  @override
  Stream<String> get edits => _events.stream;

  @override
  Future<bool> show({
    required String monitorId,
    required bool clickThrough,
    required bool excludeFromCapture,
    required int opacity,
    required String state,
  }) async {
    shownWith.add(state);
    return true;
  }

  @override
  Future<void> hide() async {}

  @override
  Future<void> setOpacity(int alpha) async => opacities.add(alpha);

  final opacities = <int>[];

  @override
  Future<void> setClickThrough(bool value) async {}

  @override
  Future<void> setChromaKey(int key) async {}

  @override
  Future<void> pushState(String state) async => pushed.add(state);

  /// The roster as last sent, by user id.
  Map<String, OverlayPerson> get roster {
    for (final payload in [...shownWith, ...pushed].reversed) {
      final message = decodeOverlayMessage(payload);
      if (message is OverlaySnapshot) {
        return {for (final person in message.people) person.userId: person};
      }
    }
    return const {};
  }
}

CallVideoFeed _feed(
  String key, {
  bool screen = false,
  bool local = false,
  lk.VideoTrack? track,
}) => CallVideoFeed(
  key: key,
  track: track ?? _Track(),
  isScreenShare: screen,
  isLocal: local,
);

LiveParticipant _person(
  String id, {
  List<CallVideoFeed> feeds = const [],
  bool local = false,
}) => LiveParticipant(
  userId: id,
  identity: '$id:D',
  deviceId: 'D',
  displayName: id,
  avatarMxc: null,
  isLocal: local,
  micMuted: false,
  feeds: feeds,
);

const _alice = '@alice:example.org';
const _bob = '@bob:example.org';

const _palette = OverlayPalette(
  speakingRing: 0xFFFF7A18,
  text: 0xFFFFFFFF,
  plate: 0xFF08080A,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Off Windows the controller never reaches the channel; see the same guard
  // in `overlay_handshake_test.dart`.
  final onWindows = OverlayChannel.isSupported;

  group('the controller', () {
    late _Channel channel;
    late OverlayController controller;
    late Map<String, _Renderer> opened;
    var nextTexture = 0;
    OverlayVideoRenderer? Function()? failNext;

    Future<void> setUpWith({
      bool cameras = false,
      bool screens = false,
      double idleOpacity = kDefaultIdleOpacity,
      Duration linger = Duration.zero,
    }) async {
      await controller.setPrefs(
        OverlayPrefsState(
          enabled: true,
          linger: linger,
          layouts: [
            OverlayLayout(
              id: kDefaultOverlayLayoutId,
              name: 'Default',
              showCameras: cameras,
              showScreens: screens,
              idleOpacity: idleOpacity,
              videoWidth: 200,
            ),
          ],
        ),
      );
    }

    setUp(() {
      channel = _Channel();
      opened = {};
      failNext = null;
      nextTexture = 0;
      controller = OverlayController(
        channel: channel,
        persistLayout: (_) {},
        fetchAvatar: (_, _) async => null,
        openVideo: (track) async {
          if (failNext case final fail?) {
            failNext = null;
            return fail();
          }
          final renderer = _Renderer(++nextTexture, track);
          opened['${renderer.textureId}'] = renderer;
          return renderer;
        },
      );
    });

    tearDown(() => controller.dispose());

    test('draws a camera in place of the avatar', () async {
      await setUpWith(cameras: true);
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam')]),
          _person(_bob),
        ],
      );

      expect(opened, hasLength(1));
      final videos = channel.roster[_alice]!.videos;
      expect(videos.single.textureId, opened.values.single.textureId);
      expect(channel.roster[_bob]!.videos, isEmpty);
      // Told how large it is drawn, so adaptive stream does not pause it.
      expect(opened.values.single.drawnSizes.last.width, 200);
    }, skip: !onWindows);

    test(
      'an idle opacity of zero still hides the window with video',
      () async {
        await setUpWith(cameras: true, idleOpacity: 0);
        await controller.setParticipants(
          inCall: true,
          participants: [
            _person(_alice, feeds: [_feed('a|cam')]),
          ],
        );
        channel.say(
          OverlayDrawn(overlaySerialOf(channel.shownWith.last)).encode(),
        );
        await pumpEventQueue();
        controller.setSpeaking(
          const SpeakingParticipants(roomId: '!r', userIds: {_alice}),
        );
        controller.setSpeaking(const SpeakingParticipants.silent());
        await Future<void>.delayed(const Duration(milliseconds: 5));
        expect(channel.roster[_alice]!.videos, hasLength(1));
        expect(channel.opacities.last, 0);
      },
      skip: !onWindows,
    );

    for (final cameras in [true, false]) {
      test('the window ${cameras ? 'stays up' : 'fades'} in silence '
          '${cameras ? 'with' : 'without'} video', () async {
        await setUpWith(cameras: cameras, idleOpacity: 0.2);
        await controller.setParticipants(
          inCall: true,
          participants: [
            _person(_alice, feeds: [_feed('a|cam')]),
          ],
        );
        channel.say(
          OverlayDrawn(overlaySerialOf(channel.shownWith.last)).encode(),
        );
        await pumpEventQueue();
        controller.setSpeaking(
          const SpeakingParticipants(roomId: '!r', userIds: {_alice}),
        );
        controller.setSpeaking(const SpeakingParticipants.silent());
        await Future<void>.delayed(const Duration(milliseconds: 5));

        expect(channel.roster[_alice]!.videos, hasLength(cameras ? 1 : 0));
        // The quiet tile fades in the HUD instead; the name never does.
        expect(channel.opacities.last, cameras ? 255 : 51);
      }, skip: !onWindows);
    }

    test('draws nothing with video switched off', () async {
      await setUpWith();
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam')]),
        ],
      );
      expect(opened, isEmpty);
      expect(channel.roster[_alice]!.videos, isEmpty);
    }, skip: !onWindows);

    test('screens only when asked, and never one\'s own', () async {
      final participants = [
        _person(_alice, feeds: [_feed('a|screen', screen: true)]),
        _person(
          _bob,
          local: true,
          feeds: [_feed('b|screen', screen: true, local: true)],
        ),
      ];

      await setUpWith(cameras: true);
      await controller.setParticipants(
        inCall: true,
        participants: participants,
      );
      expect(opened, isEmpty);

      await setUpWith(cameras: true, screens: true);
      expect(opened, hasLength(1));
      expect(channel.roster[_alice]!.videos.single.screen, isTrue);
      expect(channel.roster[_bob]!.videos, isEmpty);
    }, skip: !onWindows);

    test('screens without cameras', () async {
      await setUpWith(screens: true);
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(
            _alice,
            feeds: [_feed('a|cam'), _feed('a|screen', screen: true)],
          ),
        ],
      );
      expect(opened, hasLength(1));
      expect(channel.roster[_alice]!.videos.single.screen, isTrue);
    }, skip: !onWindows);

    test('muted only when every device is', () async {
      await setUpWith(cameras: true);
      LiveParticipant device(String id, {required bool muted}) =>
          LiveParticipant(
            userId: id,
            identity: '$id:$muted',
            deviceId: '$muted',
            displayName: id,
            avatarMxc: null,
            isLocal: false,
            micMuted: muted,
            feeds: const [],
          );
      await controller.setParticipants(
        inCall: true,
        participants: [
          device(_alice, muted: true),
          device(_bob, muted: true),
          device(_bob, muted: false),
        ],
      );
      expect(channel.roster[_alice]!.muted, isTrue);
      expect(channel.roster[_bob]!.muted, isFalse);
    }, skip: !onWindows);

    test('mirrors one\'s own camera', () async {
      await setUpWith(cameras: true);
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, local: true, feeds: [_feed('a|cam', local: true)]),
        ],
      );
      expect(channel.roster[_alice]!.videos.single.mirror, isTrue);
    }, skip: !onWindows);

    test('the frame size reaches the overlay', () async {
      await setUpWith(cameras: true);
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam')]),
        ],
      );
      opened.values.single.frameValue = const OverlayVideoFrame(
        width: 640,
        height: 480,
      );
      await pumpEventQueue();

      final video = channel.roster[_alice]!.videos.single;
      expect((video.width, video.height), (640, 480));
      expect(opened.values.single.drawnSizes.last, const Size(200, 150));
    }, skip: !onWindows);

    test('lets go of a camera that is switched off, and of all of them '
        'when the call ends', () async {
      await setUpWith(cameras: true);
      final bobCamera = _feed('b|cam');
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam')]),
          _person(_bob, feeds: [bobCamera]),
        ],
      );
      expect(opened, hasLength(2));

      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice),
          _person(_bob, feeds: [bobCamera]),
        ],
      );
      expect(opened['1']!.disposed, isTrue);
      expect(opened['2']!.disposed, isFalse);
      expect(channel.roster[_alice]!.videos, isEmpty);

      await controller.setParticipants(inCall: false, participants: const []);
      expect(opened['2']!.disposed, isTrue);
    }, skip: !onWindows);

    test('follows a new track under the same feed', () async {
      await setUpWith(cameras: true);
      final first = _Track();
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam', track: first)]),
        ],
      );
      // The same track again is the same renderer.
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam', track: first)]),
        ],
      );
      expect(opened, hasLength(1));

      // Resubscribed after a reconnect: same sid, new track object.
      final second = _Track();
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam', track: second)]),
        ],
      );
      expect(opened['1']!.disposed, isTrue);
      expect(opened['2']!.track, same(second));
      expect(channel.roster[_alice]!.videos.single.textureId, 2);
    }, skip: !onWindows);

    test(
      'keeps its renderers when the overlay announces itself again',
      () async {
        await setUpWith(cameras: true);
        await controller.setParticipants(
          inCall: true,
          participants: [
            _person(_alice, feeds: [_feed('a|cam')]),
          ],
        );
        channel.say(const OverlayReady().encode());
        channel.say(const OverlayReady().encode());
        await pumpEventQueue();
        expect(opened, hasLength(1));
        expect(opened['1']!.disposed, isFalse);
        expect(channel.roster[_alice]!.videos.single.textureId, 1);
      },
      skip: !onWindows,
    );

    test('a failed feed is tried again after a camera switch', () async {
      await setUpWith(cameras: true);
      failNext = () => null;
      final track = _Track();
      final participants = [
        _person(_alice, feeds: [_feed('a|cam', track: track)]),
      ];
      await controller.setParticipants(
        inCall: true,
        participants: participants,
      );
      expect(opened, isEmpty);

      // Same track object, new media track: what a camera switch does.
      track.mediaStreamTrack = _MediaTrack('switched');
      await controller.setParticipants(
        inCall: true,
        participants: participants,
      );
      expect(opened, hasLength(1));
    }, skip: !onWindows);

    test('an opener that throws does not stop the overlay updating', () async {
      await setUpWith(cameras: true);
      failNext = () => throw StateError('no plugin');
      await controller.setParticipants(
        inCall: true,
        participants: [
          _person(_alice, feeds: [_feed('a|cam')]),
          _person(_bob),
        ],
      );
      expect(channel.roster.keys, containsAll([_alice, _bob]));
    }, skip: !onWindows);

    test(
      'retries a failed feed after a backoff, not on every update',
      () async {
        await setUpWith(cameras: true);
        failNext = () => null;
        final participants = [
          _person(_alice, feeds: [_feed('a|cam')]),
        ];
        await controller.setParticipants(
          inCall: true,
          participants: participants,
        );
        await controller.setParticipants(
          inCall: true,
          participants: participants,
        );
        expect(opened, isEmpty);
        expect(channel.roster[_alice]!.videos, isEmpty);

        // A passing failure, such as the native side not knowing the stream
        // yet: the first retry comes a second later.
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        await pumpEventQueue();
        expect(opened, hasLength(1));
        expect(channel.roster[_alice]!.videos, hasLength(1));
      },
      skip: !onWindows,
    );

    test('holds who stopped talking for the linger', () async {
      await setUpWith(cameras: true, linger: const Duration(milliseconds: 50));
      await controller.setParticipants(
        inCall: true,
        participants: [_person(_alice)],
      );
      OverlaySpeaking last() => channel.pushed
          .map(decodeOverlayMessage)
          .whereType<OverlaySpeaking>()
          .last;

      controller.setSpeaking(
        const SpeakingParticipants(roomId: '!r', userIds: {_alice}),
      );
      controller.setSpeaking(const SpeakingParticipants.silent());
      expect(last().userIds, isEmpty);
      expect(last().held, {_alice});

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(last().held, isEmpty);
    }, skip: !onWindows);
  });

  group('the wire', () {
    test('carries who is held after talking', () {
      const speaking = OverlaySpeaking({_alice}, held: {_bob});
      expect(decodeOverlayMessage(speaking.encode()), speaking);
    });

    test('carries a person\'s video', () {
      const person = OverlayPerson(
        userId: _alice,
        name: 'Alice',
        avatar: null,
        videos: [
          OverlayVideo(
            textureId: 7,
            width: 1280,
            height: 720,
            rotation: 90,
            screen: true,
            mirror: true,
          ),
        ],
      );
      final snapshot = OverlaySnapshot(
        people: const [person],
        layout: const OverlayLayout(id: 'a', name: 'A'),
        palette: _palette,
        editing: false,
      );
      final decoded = decodeOverlayMessage(snapshot.encode());
      expect(decoded, snapshot);
      expect(
        (decoded! as OverlaySnapshot).people.single.videos.single,
        person.videos.single,
      );
    });

    test(
      'a layout keeps its video settings, and an old one stays without video',
      () {
        const layout = OverlayLayout(
          id: 'a',
          name: 'A',
          showCameras: true,
          showScreens: true,
          videoWidth: 300,
        );
        expect(OverlayLayout.fromJson(layout.toJson()), layout);

        final old = OverlayLayout.fromJson({'id': 'a', 'name': 'A'});
        expect(old.showCameras, isFalse);
        expect(old.showScreens, isFalse);
        expect(old.videoWidth, kDefaultOverlayVideo);

        final wild = OverlayLayout.fromJson({
          'cameras': 'yes',
          'videoWidth': 100000,
        });
        expect(wild.showsVideo, isFalse);
        expect(wild.videoWidth, kMaxOverlayVideo);
      },
    );

    test('aspect ratio follows rotation, and is 16:9 before a frame', () {
      expect(const OverlayVideo(textureId: 1).aspectRatio, 16 / 9);
      expect(
        const OverlayVideo(textureId: 1, width: 640, height: 480).aspectRatio,
        640 / 480,
      );
      expect(
        const OverlayVideo(
          textureId: 1,
          width: 640,
          height: 480,
          rotation: 90,
        ).aspectRatio,
        480 / 640,
      );
    });
  });

  group('the HUD', () {
    Widget host(OverlaySnapshot snapshot, {Set<String> speaking = const {}}) =>
        MaterialApp(
          home: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 800,
              height: 600,
              child: OverlayHud(snapshot: snapshot, speaking: speaking),
            ),
          ),
        );

    testWidgets('draws the texture in place of the avatar', (tester) async {
      await tester.pumpWidget(
        host(
          const OverlaySnapshot(
            people: [
              OverlayPerson(
                userId: _alice,
                name: 'Alice',
                avatar: null,
                videos: [OverlayVideo(textureId: 42, width: 4, height: 3)],
              ),
            ],
            layout: OverlayLayout(id: 'a', name: 'A', videoWidth: 200),
            palette: _palette,
            editing: false,
          ),
        ),
      );

      final texture = tester.widget<Texture>(find.byType(Texture));
      expect(texture.textureId, 42);
      expect(tester.getSize(find.byType(Texture)), const Size(200, 150));
      // Not keyed through: see `chromaSafeFilter`.
      expect(find.byType(ColorFiltered), findsOneWidget);
      // The initials are gone; the name stays.
      expect(find.text('A'), findsNothing);
      expect(find.text('Alice'), findsOneWidget);
    });

    testWidgets('the name sits under a video, a badge marks a screen, and '
        'a dot a muted microphone', (tester) async {
      await tester.pumpWidget(
        host(
          const OverlaySnapshot(
            people: [
              OverlayPerson(
                userId: _alice,
                name: 'Alice',
                avatar: null,
                muted: true,
                videos: [
                  OverlayVideo(textureId: 1, width: 16, height: 9),
                  OverlayVideo(
                    textureId: 2,
                    width: 16,
                    height: 9,
                    screen: true,
                  ),
                ],
              ),
            ],
            layout: OverlayLayout(id: 'a', name: 'A', videoWidth: 160),
            palette: _palette,
            editing: false,
          ),
        ),
      );
      final tile = tester.getRect(find.byType(Texture).first);
      final name = tester.getRect(find.text('Alice'));
      expect(name.top, greaterThan(tile.bottom));
      // The concept's name pill.
      final style = tester.widget<Text>(find.text('Alice')).style!;
      expect(style.fontSize, 12.5);
      expect(style.fontWeight, FontWeight.w600);
      expect(find.byKey(const Key('overlay_screen_badge')), findsOneWidget);
      // Once, on the camera.
      expect(find.byKey(const Key('overlay_muted_dot')), findsOneWidget);
    });

    testWidgets('a quiet tile fades towards the plate, a speaking one not', (
      tester,
    ) async {
      const snapshot = OverlaySnapshot(
        people: [
          OverlayPerson(
            userId: _alice,
            name: 'Alice',
            avatar: null,
            videos: [OverlayVideo(textureId: 1, width: 16, height: 9)],
          ),
        ],
        layout: OverlayLayout(id: 'a', name: 'A', idleOpacity: 0.55),
        palette: _palette,
        editing: false,
      );
      ColorFilter filter() => tester
          .widget<ColorFiltered>(find.byKey(const Key('overlay_video_picture')))
          .colorFilter;

      await tester.pumpWidget(host(snapshot));
      await tester.pumpAndSettle();
      expect(
        filter(),
        chromaSafeFilter(
          _palette.chromaKey,
          brightness: 0.55,
          towards: _palette.plate,
        ),
      );

      await tester.pumpWidget(host(snapshot, speaking: const {_alice}));
      await tester.pumpAndSettle();
      expect(filter(), chromaSafeFilter(_palette.chromaKey));
    });

    testWidgets('with real alpha a quiet tile turns translucent', (
      tester,
    ) async {
      const snapshot = OverlaySnapshot(
        people: [
          OverlayPerson(
            userId: _alice,
            name: 'Alice',
            avatar: null,
            videos: [OverlayVideo(textureId: 1, width: 16, height: 9)],
          ),
        ],
        layout: OverlayLayout(id: 'a', name: 'A', idleOpacity: 0.55),
        palette: _palette,
        editing: false,
      );
      Widget unkeyed({Set<String> speaking = const {}}) => MaterialApp(
        home: Material(
          type: MaterialType.transparency,
          child: OverlayHud(
            snapshot: snapshot,
            speaking: speaking,
            keyed: false,
          ),
        ),
      );
      double opacity() => tester
          .widget<Opacity>(find.byKey(const Key('overlay_video_picture')))
          .opacity;

      await tester.pumpWidget(unkeyed());
      await tester.pumpAndSettle();
      expect(opacity(), 0.55);
      // No colour matrix where there is no key to keep off.
      expect(find.byType(ColorFiltered), findsNothing);

      await tester.pumpWidget(unkeyed(speaking: const {_alice}));
      await tester.pumpAndSettle();
      expect(opacity(), 1);
    });

    testWidgets('a held tile stays bright, and with video on the HUD a quiet '
        'avatar fades too while its name does not', (tester) async {
      const snapshot = OverlaySnapshot(
        people: [
          OverlayPerson(
            userId: _alice,
            name: 'Alice',
            avatar: null,
            videos: [OverlayVideo(textureId: 1, width: 16, height: 9)],
          ),
          OverlayPerson(userId: _bob, name: 'Bob', avatar: null),
        ],
        // The window is held at the talking opacity, so an entry fades to
        // idle / active: 0.3 overall.
        layout: OverlayLayout(
          id: 'a',
          name: 'A',
          idleOpacity: 0.3,
          activeOpacity: 0.6,
        ),
        palette: _palette,
        editing: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            type: MaterialType.transparency,
            child: OverlayHud(
              snapshot: snapshot,
              speaking: const {},
              held: const {_alice},
              keyed: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Opacity>(find.byKey(const Key('overlay_video_picture')))
            .opacity,
        1,
      );
      final bobFade = tester.widget<Opacity>(
        find
            .descendant(
              of: find.byKey(const ValueKey(_bob)),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(bobFade.opacity, closeTo(0.5, 1e-9));
      expect(
        find.ancestor(of: find.text('Bob'), matching: find.byType(Opacity)),
        findsNothing,
      );
    });

    testWidgets('a quiet video wears the light edge, an avatar the plate', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          const OverlaySnapshot(
            people: [
              OverlayPerson(
                userId: _alice,
                name: 'Alice',
                avatar: null,
                videos: [OverlayVideo(textureId: 1)],
              ),
              OverlayPerson(userId: _bob, name: 'Bob', avatar: null),
            ],
            layout: OverlayLayout(id: 'a', name: 'A'),
            palette: _palette,
            editing: false,
          ),
        ),
      );
      Color ringOf(String userId) {
        final ring = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byKey(ValueKey(userId)),
            matching: find.byType(AnimatedContainer),
          ),
        );
        final border = (ring.decoration! as BoxDecoration).border! as Border;
        return border.top.color;
      }

      expect(ringOf(_alice), Color(_palette.quietRing));
      expect(ringOf(_bob), Color(_palette.plate));
    });

    testWidgets('a roster placed near the edge stays on screen', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          const OverlaySnapshot(
            people: [
              OverlayPerson(
                userId: _alice,
                name: 'Alice',
                avatar: null,
                videos: [OverlayVideo(textureId: 1, width: 16, height: 9)],
              ),
            ],
            layout: OverlayLayout(
              id: 'a',
              name: 'A',
              x: 0.95,
              y: 0.95,
              videoWidth: 320,
            ),
            palette: _palette,
            editing: false,
          ),
        ),
      );
      final rect = tester.getRect(find.byKey(const ValueKey(_alice)));
      expect(rect.right, lessThanOrEqualTo(800));
      expect(rect.bottom, lessThanOrEqualTo(600));
    });

    testWidgets('dragging stops at the edge, with no slack to drag back', (
      tester,
    ) async {
      final drags = <(double, double)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 800,
              height: 600,
              child: OverlayHud(
                snapshot: const OverlaySnapshot(
                  people: [
                    OverlayPerson(userId: _alice, name: 'Alice', avatar: null),
                  ],
                  layout: OverlayLayout(id: 'a', name: 'A', x: 1, y: 0.5),
                  palette: _palette,
                  editing: true,
                ),
                speaking: const {},
                onDrag: (x, y) => drags.add((x, y)),
              ),
            ),
          ),
        ),
      );
      final roster = tester.getRect(find.byKey(const ValueKey(_alice)));
      expect(roster.right, lessThanOrEqualTo(800));

      await tester.drag(
        find.byKey(const ValueKey(_alice)),
        const Offset(200, 0),
        touchSlopX: 0,
      );
      final edge = (800 - roster.width) / 800;
      expect(drags.every((drag) => drag.$1 <= edge + 1e-9), isTrue);

      drags.clear();
      await tester.drag(
        find.byKey(const ValueKey(_alice)),
        const Offset(-40, 0),
        touchSlopX: 0,
      );
      // Moves at once from where it is drawn, rather than first using up a
      // hidden overshoot past the edge.
      expect(drags.first.$1, lessThan(edge));
    });

    testWidgets('edit mode shows a stand-in camera when video is on', (
      tester,
    ) async {
      OverlaySnapshot editing({required bool video}) => OverlaySnapshot(
        people: const [],
        layout: OverlayLayout(id: 'a', name: 'A', showScreens: video),
        palette: _palette,
        editing: true,
      );

      await tester.pumpWidget(host(editing(video: true)));
      expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);

      await tester.pumpWidget(host(editing(video: false)));
      expect(find.byIcon(Icons.videocam_outlined), findsNothing);
    });
  });

  group('chromaSafeFilter', () {
    for (final plate in [
      0xFF08080A,
      0xFFFFFFFF,
      0xFF1E1F22,
      0xFFF2F3F5,
      // A custom mid-tone surface.
      0xFF5A6070,
    ]) {
      test('no value lands on the key for plate '
          '${plate.toRadixString(16)}', () {
        final key = _paletteWith(plate).chromaKey;
        final (:channel, :scale, :offset) = chromaSafeChannel(key);
        final keyValue = (key >> (16 - 8 * channel)) & 0xFF;
        final out = [
          for (var v = 0; v <= 255; v++) (v * scale + offset).round(),
        ];
        expect(out, everyElement(isNot(keyValue)));
        expect(out, everyElement(inInclusiveRange(0, 255)));
      });
    }

    for (final brightness in [0.0, 0.35, 0.55, 1.0]) {
      test('a tile faded to $brightness stays off the key', () {
        for (final plate in [0xFF08080A, 0xFFF2F3F5, 0xFF5A6070]) {
          final key = _paletteWith(plate).chromaKey;
          final m = chromaSafeMatrix(
            key,
            brightness: brightness,
            towards: plate,
          );
          final (:channel, scale: _, offset: _) = chromaSafeChannel(key);
          final keyValue = (key >> (16 - 8 * channel)) & 0xFF;
          final row = channel * 5;
          for (var v = 0; v <= 255; v++) {
            final out = (v * m[row + channel] + m[row + 4]).round();
            expect(out, isNot(keyValue), reason: 'input $v');
            expect(out, inInclusiveRange(0, 255));
          }
          if (brightness == 0) {
            // Nothing of the picture left: the plate, squeezed.
            final target = (plate >> (16 - 8 * channel)) & 0xFF;
            expect(m[row + channel], 0);
            expect(
              (m[row + 4]).round(),
              isNot(keyValue),
              reason: 'plate $target',
            );
          }
        }
      });
    }

    test('squeezes the channel that costs least', () {
      // 0x5A6070 ^ 0x010101 = 0x5B6171: red is nearest an end.
      final key = _paletteWith(0xFF5A6070).chromaKey;
      final (:channel, :scale, :offset) = chromaSafeChannel(key);
      expect(channel, 0);
      expect(offset, 0x5B + 2);
      expect(scale, closeTo((255 - 0x5D) / 255, 1e-9));
    });
  });
}

OverlayPalette _paletteWith(int plate) =>
    OverlayPalette(speakingRing: 0xFFFF7A18, text: 0xFFFFFFFF, plate: plate);
