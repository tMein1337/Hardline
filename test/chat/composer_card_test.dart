// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/message_drafts.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/attachments/attachment_draft_controller.dart';
import 'package:hardline/features/chat/attachments/attachment_kind.dart';
import 'package:hardline/features/chat/attachments/pending_attachment.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/emoji_data.dart';
import 'package:hardline/features/chat/mentions.dart';
import 'package:hardline/features/chat/message_grouping.dart';
import 'package:hardline/features/chat/polls/poll_draft.dart';
import 'package:hardline/features/chat/polls/poll_view.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/voice_messages/voice_message_view.dart';
import 'package:hardline/features/chat/widgets/composer_card.dart';
import 'package:hardline/features/chat/widgets/emoji_picker.dart';
import 'package:hardline/features/chat/widgets/transfer_progress.dart';
import 'package:hardline/features/common/short_space.dart';
import 'package:hardline/features/chat/widgets/message_body.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/chat/widgets/reply_preview.dart';
import 'package:hardline/features/chat/widgets/suggestion_card.dart';
import 'package:hardline/features/common/hoverable.dart';
import 'package:hardline/features/shell/split_view.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';

/// Takes messages without a timeline to put them in.
class _Sink extends TimelineController {
  _Sink(Client client, this.sent) : super(client: client, roomId: _room);

  final List<String> sent;

  /// Whether the room is held back once a poll is sent.
  static bool holdBackAfterPoll = false;
  bool _heldBack = false;

  @override
  bool Function() get isHeldBack =>
      () => _heldBack;

  @override
  Future<void> sendPoll({
    required String question,
    required List<String> answers,
    bool disclosed = false,
    Event? inReplyTo,
    String? threadRootId,
  }) async {
    await pollGate?.future;
    sent.add(question);
    _heldBack = holdBackAfterPoll;
  }

  static Completer<void>? pollGate;

  @override
  Future<void> sendFiles(
    List<MatrixFile> files, {
    String caption = '',
    Event? inReplyTo,
    bool replyEach = false,
    String? threadRootId,
  }) async => sent.addAll([for (final file in files) file.name]);

  @override
  Future<void> send(
    String text, {
    List<MentionCandidate> candidates = const [],
    Event? inReplyTo,
    String? threadRootId,
  }) async => sent.add(text);
}

/// Has [timeline] loaded.
class _Loaded extends _Sink {
  _Loaded(super.client, super.sent, this.loaded);

  final Timeline loaded;

  @override
  Timeline? timelineOf(String eventId) => loaded;
}

void main() {
  group('composerSendNote', () {
    test('says nothing for a plain message or a plain reply', () {
      expect(composerSendNote(poll: false, files: 0, hasText: true), isNull);
      expect(
        composerSendNote(poll: false, files: 0, hasText: true, replyTo: 'Mara'),
        isNull,
      );
      expect(composerSendNote(poll: false, files: 1, hasText: true), isNull);
    });

    test('names a single file sent as a reply', () {
      expect(
        composerSendNote(poll: false, files: 1, hasText: true, replyTo: 'Mara'),
        'Sends the file with your text as caption, as a reply to Mara.',
      );
    });

    test('counts every message, in the order of the blocks', () {
      expect(
        composerSendNote(poll: true, files: 2, hasText: true, replyTo: 'Mara'),
        'Sends 4 messages: the poll, then your text, then 2 files, '
        'each as a reply to Mara.',
      );
      expect(
        composerSendNote(poll: true, files: 0, hasText: true),
        'Sends 2 messages: the poll, then your message.',
      );
    });
  });

  group('PollDraft', () {
    test('needs a question and two answers', () {
      expect(const PollDraft().isComplete, isFalse);
      expect(
        const PollDraft(question: 'When?', options: ['Fri', ' ']).isComplete,
        isFalse,
      );
      expect(
        const PollDraft(question: 'When?', options: ['Fri', 'Sat']).isComplete,
        isTrue,
      );
    });
  });

  group('PollTally', () {
    PollTally tally({
      required Map<String, Set<String>> responses,
      bool ended = false,
      bool disclosed = false,
    }) => PollTally.from(
      responses: responses,
      answerIds: const ['a', 'b'],
      maxSelections: 1,
      me: '@me:x',
      ended: ended,
      disclosed: disclosed,
    );

    test('counts valid votes and finds our own', () {
      final t = tally(
        responses: {
          '@me:x': {'a'},
          '@b:x': {'b'},
          '@c:x': {'a'},
          '@junk:x': {'zzz'},
          '@greedy:x': {'a', 'b'},
        },
      );
      expect(t.counts, {'a': 2, 'b': 1});
      expect(t.voters, 3);
      expect(t.mine, {'a'});
    });

    test('hides results of an undisclosed poll until it ends', () {
      expect(tally(responses: const {}).showResults, isFalse);
      expect(tally(responses: const {}, ended: true).showResults, isTrue);
      expect(tally(responses: const {}, disclosed: true).showResults, isTrue);
    });
  });

  test('polls and stickers are drawn as messages', () {
    expect(isMessageType(PollEventContent.startType), isTrue);
    expect(isMessageType(EventTypes.Sticker), isTrue);
    expect(isRenderableType(PollEventContent.startType), isTrue);
    expect(isRenderableType(PollEventContent.responseType), isFalse);
  });

  group('withSkinTone', () {
    test('tones hands and people, and nothing else', () {
      expect(withSkinTone('👍', 0), '👍');
      expect(withSkinTone('👍', 3), '👍\u{1F3FD}');
      expect(withSkinTone('✌️', 1), '✌\u{1F3FB}');
      expect(withSkinTone('🎉', 2), '🎉');
    });

    test('replaces a tone the emoji already has', () {
      expect(withSkinTone('👍\u{1F3FB}', 3), '👍\u{1F3FD}');
    });

    test('a toned emoji keeps its name', () {
      expect(emojiEntry(withSkinTone('👍', 3))?.emoji, '👍');
      expect(emojiEntry(withSkinTone('✌️', 1))?.emoji, '✌️');
    });
  });

  group('the composer card', () {
    late FakeMatrixClient client;
    late ProviderContainer container;
    late List<String> sent;

    setUp(() {
      client = FakeMatrixClient();
      sent = [];
      client.addRoom(_room, name: 'Lobby');
    });

    Future<void> pump(WidgetTester tester, {Widget? body}) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          timelineControllerProvider.overrideWith(
            (ref, _) => _Sink(client, sent),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body:
                  body ??
                  const Align(
                    alignment: Alignment.bottomCenter,
                    child: MessageComposer(roomId: _room, roomName: 'Lobby'),
                  ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('offers members after @, with what was typed in bold', (
      tester,
    ) async {
      client.addRoom(
        _room,
        name: 'Lobby',
        members: ['@jana:example.org', '@benjamin:example.org'],
      );
      await pump(tester);
      final field = find.byKey(const Key('composer_field'));
      final card = find.byKey(const Key('composer_suggestions'));
      Finder row(String name) =>
          find.byKey(Key('mention_suggestion_@$name:example.org'));

      await tester.enterText(field, 'hi @');
      await tester.pump();
      expect(
        find.descendant(of: card, matching: find.text('Members')),
        findsOneWidget,
      );
      expect(row('jana'), findsOneWidget);
      expect(row('benjamin'), findsOneWidget);
      expect(find.text('@jana:example.org'), findsOneWidget);

      await tester.enterText(field, 'hi @ja');
      await tester.pump();
      final bold = <String>[];
      for (final text in tester.widgetList<RichText>(
        find.descendant(of: card, matching: find.byType(RichText)),
      )) {
        text.text.visitChildren((span) {
          if (span is TextSpan && span.style?.fontWeight == FontWeight.w700) {
            if (span.text case final part? when part.length > 1) bold.add(part);
          }
          return true;
        });
      }
      expect(bold.map((part) => part.toLowerCase()), ['ja', 'ja']);

      await tester.tap(row('benjamin'));
      await tester.pump();
      expect(card, findsNothing);
      expect(
        tester.widget<TextField>(field).controller!.text.toLowerCase(),
        'hi @benjamin ',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('a draft from before drafts were off elsewhere can go', (
      tester,
    ) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'I quit');
      // As settings sync does it: the draft is not touched.
      await container.read(chatPrefsProvider.notifier).setKeepDrafts(false);
      expect(container.read(roomDraftProvider(_room)), 'I quit');
      await tester.enterText(find.byType(TextField), '');
      expect(container.read(roomDraftProvider(_room)), '');
      await tester.enterText(find.byType(TextField), 'new');
      expect(container.read(roomDraftProvider(_room)), '');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    group('an edited caption', () {
      Event file(String id, String body, EventStatus status) => Event(
        content: {
          'msgtype': MessageTypes.Audio,
          'body': body,
          'filename': 'song.ogg',
          'url': 'mxc://x/song',
          'info': {'mimetype': 'audio/ogg'},
        },
        type: EventTypes.Message,
        eventId: id,
        senderId: client.me,
        originServerTs: DateTime(2026),
        room: client.getRoomById(_room)!,
        status: status,
      );

      Future<void> show(WidgetTester tester, EventStatus status) async {
        final scope = ProviderContainer(
          overrides: [clientProvider.overrideWithValue(client)],
        );
        addTearDown(scope.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scope,
            child: MaterialApp(
              theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
              home: Scaffold(
                body: MessageBody(
                  event: file('edit', 'my song', status),
                  original: file(r'$1', 'song.ogg', EventStatus.synced),
                  isPending: !status.isSent,
                  edited: true,
                ),
              ),
            ),
          ),
        );
      }

      testWidgets('is marked, and the sound plays on', (tester) async {
        await show(tester, EventStatus.synced);
        expect(find.textContaining('my song (edited)'), findsOneWidget);
        expect(
          tester
              .widget<VoiceMessageView>(find.byType(VoiceMessageView))
              .event
              .eventId,
          r'$1',
        );
      });

      for (final status in [EventStatus.sending, EventStatus.error]) {
        testWidgets('does not touch the attachment while $status', (
          tester,
        ) async {
          await show(tester, status);
          expect(find.byType(UploadBar), findsNothing);
          expect(find.text('Retry'), findsNothing);
          expect(
            tester
                .widget<VoiceMessageView>(find.byType(VoiceMessageView))
                .isPending,
            isFalse,
          );
          expect(find.textContaining('my song'), findsOneWidget);
        });
      }
    });

    group('an edit that was not sent', () {
      Event event(String id, String body, {String? edits}) => Event(
        content: {
          'msgtype': MessageTypes.Image,
          'body': body,
          'filename': 'cat.png',
          'url': 'mxc://x/cat',
          if (edits != null) ...{
            'm.new_content': <String, Object?>{
              'msgtype': MessageTypes.Image,
              'body': body,
              'filename': 'cat.png',
              'url': 'mxc://x/cat',
            },
            'm.relates_to': {'rel_type': 'm.replace', 'event_id': edits},
            if (body.contains('@Bob'))
              'm.mentions': {
                'user_ids': ['@bob:example.org'],
              },
          },
        },
        type: EventTypes.Message,
        eventId: id,
        senderId: client.me,
        originServerTs: DateTime(2026),
        room: client.getRoomById(_room)!,
        status: edits == null ? EventStatus.synced : EventStatus.error,
      );

      (_Loaded, Event) failed(String caption) {
        final original = event(r'$1', 'my cat');
        final timeline = Timeline(
          room: client.getRoomById(_room)!,
          chunk: TimelineChunk(
            events: [
              event('txn', caption, edits: r'$1'),
              original,
            ],
          ),
        );
        return (_Loaded(client, sent, timeline), original);
      }

      test('can be sent once more as it is', () async {
        final (controller, original) = failed('my dog');
        await controller.edit(original, 'my dog', currentText: 'my dog');
        expect(client.sentMessages, hasLength(1));
      });

      test('still notifies the people it mentions', () async {
        client.member(_room, '@bob:example.org', displayName: 'Bob');
        final (controller, original) = failed('my cat @Bob');
        await controller.edit(
          original,
          'my cat @Bob',
          currentText: 'my cat @Bob',
          candidates: const [
            MentionCandidate(userId: '@bob:example.org', displayName: 'Bob'),
          ],
        );
        expect(client.sentMessages.single.content['m.mentions'], {
          'user_ids': ['@bob:example.org'],
        });
      });

      test('does not show when it removes the caption', () async {
        final original = event(r'$1', 'my cat');
        final synced = <Event>[];
        final sub = client.onTimelineEvent.stream.listen(synced.add);
        addTearDown(sub.cancel);
        client.refuse['send'] = FakeMatrixClient.forbidden();
        await _Sink(client, sent).edit(original, '', currentText: 'my cat');
        await pumpEventQueue();
        expect(client.calls, contains('send $_room m.room.message'));
        expect(synced, isEmpty);
      });

      test('makes way for the one that was', () async {
        final (controller, original) = failed('my dog');
        expect(
          await controller.edit(original, '', currentText: 'my dog'),
          isTrue,
        );
        await pumpEventQueue();
        expect(
          editableText(original.getDisplayEvent(controller.loaded)),
          'my cat',
        );
      });

      test('does not notify anybody twice', () async {
        // Of two edits only the newest is loaded; the one before notified Bob.
        final original = event(r'$1', 'my cat');
        final edit = event(r'$3', 'my cat @Bob', edits: r'$1')
          ..status = EventStatus.synced;
        final mentions = edit.content.remove('m.mentions');
        (edit.content['m.new_content']! as Map)['m.mentions'] = mentions;
        final timeline = Timeline(
          room: client.getRoomById(_room)!,
          chunk: TimelineChunk(events: [edit, original]),
        );
        await _Loaded(client, sent, timeline).edit(
          original,
          'my dog @Bob',
          currentText: 'my cat @Bob',
          candidates: const [
            MentionCandidate(userId: '@bob:example.org', displayName: 'Bob'),
          ],
        );
        expect(client.sentMessages.single.content['m.mentions'], isEmpty);
      });
    });

    group('editing a picture', () {
      const field = Key('composer_field');

      Future<void> edit(WidgetTester tester, String body) async {
        await pump(tester);
        final event = Event(
          content: {
            'msgtype': MessageTypes.Image,
            'body': body,
            'filename': 'cat.png',
            'url': 'mxc://x/cat',
          },
          type: EventTypes.Message,
          eventId: r'$1',
          senderId: client.me,
          originServerTs: DateTime(2026),
          room: client.getRoomById(_room)!,
        );
        container
            .read(composerTargetsProvider.notifier)
            .edit(event, text: editableText(event));
        await tester.pump();
      }

      Future<void> finish(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      }

      InkWell send(WidgetTester tester) => tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(const Key('composer_send')),
          matching: find.byType(InkWell),
        ),
      );

      Map<String, Object?> replacement() =>
          client.sentMessages.single.content['m.new_content']!
              as Map<String, Object?>;

      testWidgets('changes the caption and keeps the picture', (tester) async {
        await edit(tester, 'my cat');
        expect(
          tester.widget<TextField>(find.byKey(field)).controller!.text,
          'my cat',
        );
        await tester.enterText(find.byKey(field), 'my dog');
        await tester.pump();
        send(tester).onTap!();
        await tester.pump();
        expect(replacement()['body'], 'my dog');
        expect(replacement()['url'], 'mxc://x/cat');
        await finish(tester);
      });

      testWidgets('an emptied caption is removed', (tester) async {
        await edit(tester, 'my cat');
        await tester.enterText(find.byKey(field), '');
        await tester.pump();
        send(tester).onTap!();
        await tester.pump();
        expect(replacement()['body'], 'cat.png');
        expect(replacement()['url'], 'mxc://x/cat');
        await finish(tester);
      });

      testWidgets('says when it failed', (tester) async {
        await edit(tester, 'my cat');
        client.refuse['send'] = FakeMatrixClient.forbidden();
        await tester.enterText(find.byKey(field), '');
        await tester.pump();
        send(tester).onTap!();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Could not edit the message'), findsOneWidget);
        await finish(tester);
      });

      testWidgets('without a caption, one can be added', (tester) async {
        await edit(tester, 'cat.png');
        expect(
          tester.widget<TextField>(find.byKey(field)).controller!.text,
          isEmpty,
        );
        expect(find.text('Add a caption…'), findsOneWidget);
        expect(send(tester).onTap, isNull);
        await tester.enterText(find.byKey(field), 'my cat');
        await tester.pump();
        send(tester).onTap!();
        await tester.pump();
        expect(replacement()['body'], 'my cat');
        expect(replacement()['filename'], 'cat.png');
        await finish(tester);
      });
    });

    testWidgets('keeps the text of a composer that is gone', (tester) async {
      final gate = _Sink.pollGate = Completer<void>();
      _Sink.holdBackAfterPoll = true;
      addTearDown(() {
        _Sink.pollGate = null;
        _Sink.holdBackAfterPoll = false;
      });
      await pump(tester);
      final drafts = container.read(messageDraftsProvider.notifier);
      container
          .read(pollDraftsProvider.notifier)
          .set(
            _room,
            const PollDraft(question: 'Day?', options: ['Fri', 'Sat']),
          );
      await tester.enterText(
        find.byKey(const Key('composer_field')),
        'Please vote',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('composer_send')));
      await tester.pump();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SizedBox(),
        ),
      );
      gate.complete();
      await tester.pump();
      expect(drafts.forRoom(_room), 'Please vote');
    });

    testWidgets(
      'leaves the tray to others once a poll and its files are sent',
      (tester) async {
        final gate = _Sink.pollGate = Completer<void>();
        addTearDown(() => _Sink.pollGate = null);
        await pump(tester);
        PendingAttachment file(String id) => PendingAttachment(
          id: id,
          name: '$id.txt',
          mimeType: 'text/plain',
          kind: AttachmentKind.file,
          size: 1,
          source: InMemoryBytes(Uint8List(1)),
        );
        final tray = container.read(attachmentDraftsProvider.notifier)
          ..addAll(_room, [file('a')]);
        container
            .read(pollDraftsProvider.notifier)
            .set(
              _room,
              const PollDraft(question: 'Day?', options: ['Fri', 'Sat']),
            );
        await tester.pump();
        await tester.tap(find.byKey(const Key('composer_send')));
        await tester.pump();
        expect(tray.forRoom(_room), isEmpty);
        tray.addAll(_room, [file('b')]);
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();
        expect(sent, ['Day?', 'a.txt']);
        expect(tray.forRoom(_room).single.id, 'b');
      },
    );

    for (final text in ['Please vote', '']) {
      testWidgets('gives the text back when nobody is to write after the poll'
          '${text.isEmpty ? ', if there was one' : ''}', (tester) async {
        _Sink.holdBackAfterPoll = true;
        addTearDown(() => _Sink.holdBackAfterPoll = false);
        await pump(tester);
        final question = Event(
          type: EventTypes.Message,
          content: {'msgtype': 'm.text', 'body': 'When?'},
          eventId: r'$1',
          senderId: '@bob:example.org',
          originServerTs: DateTime(2026),
          room: client.getRoomById(_room)!,
        );
        container.read(composerTargetsProvider.notifier).replyTo(question);
        container
            .read(pollDraftsProvider.notifier)
            .set(
              _room,
              const PollDraft(question: 'Day?', options: ['Fri', 'Sat']),
            );
        await tester.enterText(find.byKey(const Key('composer_field')), text);
        await tester.pump();
        await tester.tap(find.byKey(const Key('composer_send')));
        await tester.pump();
        await tester.pump();
        expect(sent, ['Day?']);
        expect(container.read(roomPollDraftProvider(_room)), isNull);
        final field = tester.widget<TextField>(
          find.byKey(const Key('composer_field')),
        );
        expect(field.controller!.text, text);
        expect(container.read(roomDraftProvider(_room)), text);
        expect(
          container.read(composerTargetProvider(_room))?.event.eventId,
          text.isEmpty ? null : r'$1',
        );
      });
    }

    test('what comes back does not answer what a jump suggested', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final targets = container.read(composerTargetsProvider.notifier);
      Event event(String id) => Event(
        type: EventTypes.Message,
        content: {'msgtype': 'm.text', 'body': id},
        eventId: id,
        senderId: '@bob:example.org',
        originServerTs: DateTime(2026),
        room: client.getRoomById(_room)!,
      );
      String? now() =>
          container.read(composerTargetProvider(_room))?.event.eventId;

      targets.replyTo(event('jump'), automatic: true);
      targets.replyAgain(event('asked'), scope: _room);
      expect(now(), 'asked');
      targets.replyTo(event('jump'), automatic: true);
      targets.replyAgain(null, scope: _room);
      expect(now(), isNull);
      targets.replyTo(event('picked'));
      targets.replyAgain(event('asked'), scope: _room);
      expect(now(), 'picked');
      targets.replyAgain(null, scope: _room);
      expect(now(), 'picked');
    });

    testWidgets('a reply that comes back leaves the caret in the other chat', (
      tester,
    ) async {
      _Sink.holdBackAfterPoll = true;
      final gate = _Sink.pollGate = Completer<void>();
      addTearDown(() {
        _Sink.holdBackAfterPoll = false;
        _Sink.pollGate = null;
      });
      final left = ValueNotifier(false);
      addTearDown(left.dispose);
      final beside = FocusNode();
      addTearDown(beside.dispose);
      await pump(
        tester,
        body: Column(
          children: [
            TextField(focusNode: beside),
            ValueListenableBuilder(
              valueListenable: left,
              builder: (_, left, child) =>
                  SplitPaneScope(active: !left, child: child!),
              child: const MessageComposer(roomId: _room, roomName: 'Lobby'),
            ),
          ],
        ),
      );
      final question = Event(
        type: EventTypes.Message,
        content: {'msgtype': 'm.text', 'body': 'When?'},
        eventId: r'$1',
        senderId: '@bob:example.org',
        originServerTs: DateTime(2026),
        room: client.getRoomById(_room)!,
      );
      container.read(composerTargetsProvider.notifier).replyTo(question);
      container
          .read(pollDraftsProvider.notifier)
          .set(
            _room,
            const PollDraft(question: 'Day?', options: ['Fri', 'Sat']),
          );
      await tester.enterText(
        find.byKey(const Key('composer_field')),
        'Please vote',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('composer_send')));
      await tester.pump();
      beside.requestFocus();
      left.value = true;
      await tester.pump();
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(
        container.read(composerTargetProvider(_room))?.event.eventId,
        r'$1',
      );
      expect(beside.hasFocus, isTrue);
    });

    testWidgets('adds a poll from the add menu and waits for it', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('composer_add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer_add_poll')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('composer_poll')), findsOneWidget);
      final send = find.descendant(
        of: find.byKey(const Key('composer_send')),
        matching: find.byType(InkWell),
      );
      expect(tester.widget<InkWell>(send).onTap, isNull);

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('composer_poll_question')),
          matching: find.byType(TextField),
        ),
        'Game night?',
      );
      for (final (index, option) in ['Friday', 'Saturday'].indexed) {
        await tester.enterText(
          find.descendant(
            of: find.byKey(Key('composer_poll_option_$index')),
            matching: find.byType(TextField),
          ),
          option,
        );
      }
      await tester.pump();
      expect(container.read(roomPollDraftProvider(_room))!.isComplete, isTrue);
      expect(tester.widget<InkWell>(send).onTap, isNotNull);

      await tester.enterText(
        find.byKey(const Key('composer_field')),
        'Vote please',
      );
      await tester.pump();
      expect(
        find.text('Sends 2 messages: the poll, then your message.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('composer_poll_remove')));
      await tester.pump();
      expect(find.byKey(const Key('composer_poll')), findsNothing);
    });

    testWidgets('the emoji picker types into the box and stays open', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('composer_emoji')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('emoji_picker')), findsOneWidget);

      await tester.tap(find.byKey(const Key('emoji_😀')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('emoji_😃')));
      await tester.pump();
      expect(find.byKey(const Key('emoji_picker')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('composer_field')))
            .controller!
            .text,
        '😀😃',
      );

      await tester.tap(find.byKey(const Key('emoji_picker_stickers')));
      await tester.pump();
      expect(find.textContaining('No sticker packs here'), findsOneWidget);
    });

    group('writing :name:', () {
      const field = Key('composer_field');
      const card = Key('composer_suggestions');

      String text(WidgetTester tester) =>
          tester.widget<TextField>(find.byKey(field)).controller!.text;

      int? selected(WidgetTester tester) =>
          tester.widget<SuggestionCard>(find.byKey(card)).selected;

      Future<void> type(WidgetTester tester, String text) async {
        await tester.enterText(find.byKey(field), text);
        await tester.pump();
      }

      Future<void> pumpLow(WidgetTester tester, double height) async {
        await pump(tester);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    height: height,
                    child: const MessagesAndComposer(
                      messages: SizedBox(),
                      composer: MessageComposer(
                        roomId: _room,
                        roomName: 'Lobby',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      testWidgets('the text field stays in sight below a long poll', (
        tester,
      ) async {
        await pumpLow(tester, 260);
        container
            .read(pollDraftsProvider.notifier)
            .set(
              _room,
              PollDraft(options: [for (var i = 0; i < 15; i++) 'Answer $i']),
            );
        await tester.pump();
        final panel = tester.getRect(find.byType(MessagesAndComposer));
        final send = find.byKey(const Key('composer_send'));
        expect(tester.getRect(send).bottom, lessThan(panel.bottom));
        await type(tester, ':smi');
        await tester.pump();
        expect(find.byKey(card).hitTestable(), findsOneWidget);
        expect(tester.getRect(send).bottom, lessThan(panel.bottom));
      });

      testWidgets('Enter sends when there is no room for the list', (
        tester,
      ) async {
        await pumpLow(tester, 100);
        final controller = tester
            .widget<TextField>(find.byKey(field))
            .controller!;
        await type(tester, 'one :smi');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        expect(controller.text, 'one :smi');
        // Escape is still the list's, not that of a reply or an edit.
        await tester.showKeyboard(find.byKey(field));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(card), findsNothing);
      });

      testWidgets('a long text scrolls in a low panel', (tester) async {
        await pumpLow(tester, 120);
        await type(tester, 'line\n' * 9);
        // An overflow fails the test by itself.
        final panel = tester.getRect(find.byType(MessagesAndComposer));
        expect(
          tester.getRect(find.byKey(field)).bottom,
          lessThanOrEqualTo(panel.bottom),
        );
      });

      testWidgets('the list scrolls in a low panel', (tester) async {
        await pumpLow(tester, 260);
        final field = find.byType(EditableText);
        await tester.showKeyboard(field);
        tester.testTextInput.enterText('one\ntwo\nthree\n:sm');
        await tester.pump();
        await tester.pump();

        // An overflow fails the test by itself.
        final panel = tester.getRect(find.byType(MessagesAndComposer));
        expect(
          tester.getRect(find.byType(SuggestionCard)).top,
          greaterThanOrEqualTo(panel.top),
        );
        expect(tester.getRect(field).bottom, lessThan(panel.bottom));

        // Typing on after walking down starts at the top again, in view.
        for (var i = 0; i < 6; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        tester.testTextInput.enterText('one\ntwo\nthree\n:sma');
        await tester.pump();
        await tester.pump();
        final row = tester.getRect(
          find.byKey(
            tester
                .widget<SuggestionCard>(find.byType(SuggestionCard))
                .suggestions
                .first
                .key!,
          ),
        );
        final card = tester.getRect(find.byType(SuggestionCard));
        expect(row.center.dy, inInclusiveRange(card.top, card.bottom));
      });

      testWidgets('offers emoji, moved through and picked by keyboard', (
        tester,
      ) async {
        await pump(tester);
        await type(tester, 'nice :s');
        expect(find.byKey(card), findsOneWidget);

        await type(tester, 'nice :smi');
        expect(find.text(':smile:', findRichText: true), findsOneWidget);
        expect(selected(tester), isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(selected(tester), 0);
        expect(text(tester), 'nice :smi');

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(text(tester), 'nice 😄 ');
        expect(find.byKey(card), findsNothing);
      });

      for (final typed in [':D', 'nice :smile']) {
        testWidgets('Enter sends "$typed" as it is with the list open', (
          tester,
        ) async {
          await pump(tester);
          await type(tester, typed);
          expect(find.byKey(card), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(sent.single, typed);
        });
      }

      testWidgets('typing on after Tab leaves the list again', (tester) async {
        await pump(tester);
        await type(tester, 'nice :smi');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await type(tester, 'nice :smil');
        expect(selected(tester), isNull);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent.single, 'nice :smil');
      });

      testWidgets('Tab goes on through the list, Shift+Tab back', (
        tester,
      ) async {
        await pump(tester);
        await type(tester, 'nice :smi');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(selected(tester), 1);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(selected(tester), 0);
      });

      testWidgets('a held arrow key stays in the list', (tester) async {
        await pump(tester);
        await type(tester, 'nice :smi');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(selected(tester), 6);
      });

      testWidgets('sends what is left of names as emoji', (tester) async {
        await pump(tester);
        await type(tester, 'use `foo :smile: `');
        await type(tester, 'use `foo :smile:');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent.single, 'use `foo 😄');
      });

      testWidgets('a name brought back stays one after a room change', (
        tester,
      ) async {
        await pump(tester);
        await type(tester, 'write :smile');
        await type(tester, 'write :smile:');
        await type(tester, 'write ');
        expect(text(tester), 'write :smile:');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
              home: const Scaffold(
                body: MessageComposer(roomId: _room, roomName: 'Lobby'),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(text(tester), 'write :smile:');
        await tester.showKeyboard(find.byKey(field));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sent.single, 'write :smile:');
      });

      testWidgets('a dismissed list stays closed as the reply ends', (
        tester,
      ) async {
        await pump(tester);
        container
            .read(composerTargetsProvider.notifier)
            .replyTo(
              Event(
                type: EventTypes.Message,
                content: {'msgtype': 'm.text', 'body': 'hello'},
                senderId: '@lena:example.org',
                eventId: r'$1',
                room: client.getRoomById(_room)!,
                originServerTs: DateTime(2026),
              ),
            );
        await tester.pump();
        await type(tester, 'hi :smi');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(container.read(composerTargetProvider(_room)), isNull);
        expect(find.byKey(card), findsNothing);
      });

      testWidgets('the list closes when the focus leaves', (tester) async {
        await pump(tester);
        await type(tester, 'nice :smi');
        expect(find.byKey(card), findsOneWidget);
        tester.widget<TextField>(find.byKey(field)).focusNode!.unfocus();
        await tester.pump();
        expect(find.byKey(card), findsNothing);
        // And opens again when it comes back, as from another window.
        tester.widget<TextField>(find.byKey(field)).focusNode!.requestFocus();
        await tester.pump();
        await tester.pump();
        expect(find.byKey(card), findsOneWidget);
      });

      testWidgets('typing on scrolls back to the first row', (tester) async {
        await pumpLow(tester, 180);
        await type(tester, ':al');
        final names = tester
            .widget<SuggestionCard>(find.byKey(card))
            .suggestions
            .map((suggestion) => suggestion.key)
            .toList();
        final at = names.indexOf(const Key('emoji_suggestion_alembic'));
        for (var i = 0; i <= at; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        await type(tester, ':ale');
        await tester.pump();
        final row = tester.getRect(
          find.byKey(
            tester
                .widget<SuggestionCard>(find.byKey(card))
                .suggestions
                .first
                .key!,
          ),
        );
        final list = tester.getRect(find.byKey(card));
        expect(row.center.dy, inInclusiveRange(list.top, list.bottom));
      });

      testWidgets('Tab scrolls back to the row it chooses', (tester) async {
        await pumpLow(tester, 180);
        await type(tester, ':al');
        await tester.pump();
        await tester.drag(find.byKey(card), const Offset(0, -150));
        await tester.pumpAndSettle();
        final row = find.byKey(
          tester
              .widget<SuggestionCard>(find.byKey(card))
              .suggestions
              .first
              .key!,
        );
        final list = tester.getRect(find.byKey(card));
        expect(tester.getRect(row).bottom, lessThan(list.top));

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.pump();
        expect(selected(tester), 0);
        expect(
          tester.getRect(row).center.dy,
          inInclusiveRange(list.top, list.bottom),
        );
      });

      testWidgets('Enter held after picking does nothing more', (tester) async {
        const key = LogicalKeyboardKey.enter;
        await pump(tester);
        await type(tester, 'nice :smile');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyE);
        await tester.sendKeyDownEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyE);
        await tester.pump();
        expect(await tester.sendKeyRepeatEvent(key), isTrue);
        await tester.sendKeyUpEvent(key);
        await tester.pump();
        expect(text(tester), 'nice 😄 ');
        expect(
          tester.widget<TextField>(find.byKey(field)).focusNode!.hasFocus,
          isTrue,
        );
      });

      testWidgets('picks by click and keeps the focus', (tester) async {
        await pump(tester);
        await type(tester, ':smi');
        await tester.tap(find.byKey(const Key('emoji_suggestion_smiley')));
        await tester.pump();
        expect(text(tester), '😃 ');
        expect(
          tester.widget<TextField>(find.byKey(field)).focusNode!.hasFocus,
          isTrue,
        );
      });

      testWidgets('Escape closes the list and leaves the text', (tester) async {
        await pump(tester);
        await type(tester, ':smi');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(card), findsNothing);
        expect(text(tester), ':smi');
      });

      testWidgets('the second colon replaces it, Backspace brings it back', (
        tester,
      ) async {
        await pump(tester);
        await type(tester, 'hey :smile');
        await type(tester, 'hey :smile:');
        expect(text(tester), 'hey 😄');
        expect(find.byKey(card), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(text(tester), 'hey :smile:');

        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pump();
        expect(text(tester), 'hey :smile');
      });

      for (final editing in [false, true]) {
        testWidgets('a name brought back stays one when it was not sent'
            '${editing ? ' and an edit has begun' : ''}', (tester) async {
          _Sink.holdBackAfterPoll = true;
          final gate = _Sink.pollGate = Completer<void>();
          addTearDown(() {
            _Sink.holdBackAfterPoll = false;
            _Sink.pollGate = null;
          });
          await pump(tester);
          await type(tester, 'hey :smile');
          await type(tester, 'hey :smile:');
          await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
          await tester.pump();
          container
              .read(pollDraftsProvider.notifier)
              .set(
                _room,
                const PollDraft(question: 'Day?', options: ['Fri', 'Sat']),
              );
          await tester.pump();
          await tester.tap(find.byKey(const Key('composer_send')));
          await tester.pump();
          final targets = container.read(composerTargetsProvider.notifier);
          if (editing) {
            targets.edit(
              Event(
                type: EventTypes.Message,
                content: {'msgtype': 'm.text', 'body': 'Old'},
                eventId: r'$1',
                senderId: client.me,
                originServerTs: DateTime(2026),
                room: client.getRoomById(_room)!,
              ),
              text: 'Old',
            );
            await tester.pump();
          }
          gate.complete();
          await tester.pump();
          await tester.pump();
          if (editing) {
            expect(text(tester), 'Old');
            targets.clear(_room);
            await tester.pump();
          }
          expect(text(tester), 'hey :smile:');
          expect(container.read(keptEmojiNamesProvider)[_room], {':smile:'});
        });
      }

      testWidgets('Ctrl+Backspace deletes the emoji', (tester) async {
        await pump(tester);
        await type(tester, 'hey :smile');
        await type(tester, 'hey :smile:');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(text(tester), isNot(contains(':')));
      });

      testWidgets('Shift+Enter is a new line with the list open', (
        tester,
      ) async {
        await pump(tester);
        await type(tester, 'say :no');
        expect(find.byKey(card), findsOneWidget);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(text(tester), startsWith('say :no'));
      });

      testWidgets('moving the caret away closes the list', (tester) async {
        await pump(tester);
        await type(tester, 'see :smi');
        tester.widget<TextField>(find.byKey(field)).controller!.selection =
            const TextSelection.collapsed(offset: 0);
        await tester.pump();
        expect(find.byKey(card), findsNothing);
      });

      testWidgets('offers fewer in a low window', (tester) async {
        await pump(tester);
        await type(tester, ':smi');
        final rows = find.descendant(
          of: find.byKey(card),
          matching: find.byType(Hoverable),
        );
        expect(rows, findsNWidgets(8));

        tester.view.physicalSize = const Size(1000, 560);
        await tester.pump();
        expect(rows, findsNWidgets(3));
      });

      testWidgets('sending closes the list', (tester) async {
        await pump(tester);
        await type(tester, 'hello :smi');
        expect(find.byKey(card), findsOneWidget);
        await tester.tap(find.byKey(const Key('composer_send')));
        await tester.pump();
        expect(text(tester), isEmpty);
        expect(find.byKey(card), findsNothing);
      });

      testWidgets('uses the skin tone of the picker', (tester) async {
        await pump(tester);
        container.read(skinToneProvider.notifier).next();
        await type(tester, ':+1');
        await type(tester, ':+1:');
        expect(text(tester), '👍\u{1F3FB}');
      });
    });
  });
}
