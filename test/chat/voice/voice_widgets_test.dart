// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/features/chat/composer_focus.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/voice_messages/voice_backends.dart';
import 'package:hardline/features/chat/voice_messages/voice_playback.dart';
import 'package:hardline/features/chat/voice_messages/voice_recording.dart';
import 'package:hardline/features/chat/widgets/message_body.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/people/starting_chats.dart';
import 'package:hardline/features/people/starting_groups.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_matrix.dart';
import 'ogg_fixture.dart';
import 'voice_fakes.dart';

const _room = '!r:x';

/// Keeps the voice messages sent rather than uploading them.
class _Sink extends TimelineController {
  _Sink(Client client, this.sent) : super(client: client, roomId: _room);

  final List<VoiceDraft> sent;

  @override
  Future<void> sendVoiceMessage(
    VoiceDraft draft, {
    Event? inReplyTo,
    String? threadRootId,
  }) async => sent.add(draft);
}

void main() {
  late Directory temp;
  late FakeMatrixClient client;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('hardline-voice-ui');
    client = FakeMatrixClient()..addRoom(_room, name: 'Lobby');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    FakeRecorderFactory? recorders,
    Duration? maxLength,
    List<VoiceDraft>? sent,
  }) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        voiceTempDirectoryProvider.overrideWithValue(() async => temp),
        voicePlayerFactoryProvider.overrideWithValue(FakePlayerFactory().call),
        if (sent != null)
          timelineControllerProvider.overrideWith(
            (ref, _) => _Sink(client, sent),
          ),
        if (maxLength != null)
          voiceMaxLengthProvider.overrideWithValue(maxLength),
        if (recorders != null)
          voiceRecorderFactoryProvider.overrideWithValue(recorders.call),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Align(alignment: Alignment.bottomCenter, child: child),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  Event audio(Map<String, Object?> extra) => Event(
    eventId: r'$voice',
    senderId: '@lena:x',
    type: EventTypes.Message,
    content: {
      'msgtype': 'm.audio',
      'body': 'Voice message',
      'filename': 'Voice message.ogg',
      'url': 'mxc://x/voice',
      'info': {'mimetype': 'audio/ogg', 'duration': 7000},
      ...extra,
    },
    originServerTs: DateTime(2026, 12, 13),
    room: client.getRoomById(_room)!,
  );

  testWidgets('a voice message is a player, not a file', (tester) async {
    await pump(
      tester,
      MessageBody(
        event: audio({
          'org.matrix.msc3245.voice': <String, Object?>{},
          'org.matrix.msc1767.audio': {
            'duration': 7000,
            'waveform': [0, 500, 1000],
          },
        }),
        isPending: false,
      ),
    );
    expect(find.byKey(const Key(r'voice_message_$voice')), findsOneWidget);
    expect(find.text('0:07'), findsOneWidget);
    // Element's body is not repeated as a caption.
    expect(find.text('Voice message'), findsNothing);
  });

  testWidgets('the microphone swaps the input for the recorder', (
    tester,
  ) async {
    final recorders = FakeRecorderFactory(
      bytes: oggOpusFixture(granule: 48000 * 2),
    );
    await pump(
      tester,
      const MessageComposer(roomId: _room, roomName: 'Lobby'),
      recorders: recorders,
    );

    // Starting and discarding touch the disk, which only real time moves.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    await tester.tap(find.byKey(const Key('composer_voice')));
    await until(
      () => find.byKey(const Key('voice_recorder_bar')).evaluate().isNotEmpty,
    );
    await tester.pump();
    expect(find.byKey(const Key('voice_recorder_bar')), findsOneWidget);
    expect(find.byKey(const Key('composer_field')), findsNothing);
    expect(recorders.last!.started, isTrue);

    await tester.tap(find.byKey(const Key('voice_discard')));
    await until(
      () => find.byKey(const Key('voice_recorder_bar')).evaluate().isEmpty,
    );
    await tester.pump();
    expect(find.byKey(const Key('voice_recorder_bar')), findsNothing);
    expect(find.byKey(const Key('composer_field')), findsOneWidget);
    expect(recorders.last!.stopped, isTrue);
  });

  group('a recording that reaches its limit', () {
    final bar = find.byKey(const Key('voice_recorder_bar'));
    late ProviderContainer container;
    late FakeRecorderFactory recorders;
    late List<VoiceDraft> sent;

    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(done(), isTrue);
    }

    /// Records in a room, which [hold] holds back meanwhile.
    Future<void> record(WidgetTester tester, {required bool hold}) async {
      recorders = FakeRecorderFactory(
        bytes: oggOpusFixture(granule: 48000 * 2),
      );
      container = await pump(
        tester,
        const MessageComposer(roomId: _room, roomName: 'Lobby'),
        recorders: recorders,
        maxLength: const Duration(milliseconds: 800),
        sent: sent = [],
      );
      await tester.tap(find.byKey(const Key('composer_voice')));
      await until(tester, () => recorders.last?.started ?? false);
      if (hold) {
        final starting = container.read(startingGroupsProvider.notifier);
        starting.made(starting.ask(client, isGroup: false), _room);
        await tester.pump();
        expect(container.read(heldBackRoomsProvider), {_room});
      }
    }

    Future<void> release(WidgetTester tester) async {
      container.read(startingGroupsProvider.notifier).plain(_room);
      await tester.pump();
      expect(container.read(heldBackRoomsProvider), isEmpty);
    }

    testWidgets('is sent', (tester) async {
      await record(tester, hold: false);
      await until(tester, () => bar.evaluate().isEmpty);
      expect(sent, hasLength(1));
    });

    testWidgets('waits for send where the chat was held back', (tester) async {
      await record(tester, hold: true);
      await until(
        tester,
        () => find.text('Not sent yet').evaluate().isNotEmpty,
      );
      // Not while it is held back, nor by itself after that.
      await tester.tap(find.byTooltip('Send voice message'));
      await tester.pump();
      expect(find.text('Not sent yet'), findsOneWidget);
      await release(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(sent, isEmpty);

      await tester.tap(find.byTooltip('Send voice message'));
      await tester.pump();
      expect(bar, findsNothing);
      expect(sent, hasLength(1));
    });

    testWidgets('waits as well when the chat was released before', (
      tester,
    ) async {
      await record(tester, hold: true);
      await release(tester);
      await until(
        tester,
        () => find.text('Not sent yet').evaluate().isNotEmpty,
      );
      expect(sent, isEmpty);
      await tester.tap(find.byKey(const Key('voice_discard')));
      await tester.pump();
      expect(bar, findsNothing);
      expect(find.byKey(const Key('composer_field')), findsOneWidget);
      expect(sent, isEmpty);
    });
  });

  testWidgets('a chat picked while recording leaves the caret alone later', (
    tester,
  ) async {
    final recorders = FakeRecorderFactory(
      bytes: oggOpusFixture(granule: 48000 * 2),
    );
    final container = await pump(
      tester,
      const MessageComposer(
        roomId: _room,
        roomName: 'Lobby',
        focusOnOpen: true,
      ),
      recorders: recorders,
    );
    openRoomIn(container, _room);

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    final bar = find.byKey(const Key('voice_recorder_bar'));
    await tester.tap(find.byKey(const Key('composer_voice')));
    await until(() => bar.evaluate().isNotEmpty);
    container
        .read(composerFocusProvider.notifier)
        .request(_room, unless: () => false);
    await tester.pump();
    await tester.pump();
    expect(container.read(composerFocusProvider), isNull);

    await tester.tap(find.byKey(const Key('voice_discard')));
    await until(() => bar.evaluate().isEmpty);
    await tester.pump();
    final field = find.descendant(
      of: find.byType(MessageComposer),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isFalse);
  });

  testWidgets('other audio stays a file card', (tester) async {
    await pump(
      tester,
      MessageBody(
        event: audio({
          'body': 'song.mp3',
          'filename': 'song.mp3',
          'info': {'mimetype': 'audio/mpeg'},
        }),
        isPending: false,
      ),
    );
    expect(find.byKey(const Key(r'voice_message_$voice')), findsNothing);
    expect(find.text('song.mp3'), findsOneWidget);
  });

  testWidgets('the microphone gives way once something is typed', (
    tester,
  ) async {
    await pump(tester, const MessageComposer(roomId: _room, roomName: 'Lobby'));
    expect(find.byKey(const Key('composer_voice')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('composer_field')), 'hi');
    await tester.pump();
    expect(find.byKey(const Key('composer_voice')), findsNothing);
  });
}
