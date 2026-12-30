// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/plain_sends.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/matrix_tick_provider.dart';
import 'package:hardline/features/chat/composer_target.dart';
import 'package:hardline/features/chat/mentions.dart';
import 'package:hardline/features/chat/polls/poll_draft.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/widgets/message_composer.dart';
import 'package:hardline/features/people/plain_chat.dart';
import 'package:hardline/features/people/starting_chats.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';

const _card = Key('encryption_down_card');
const _retry = Key('encryption_down_retry');
const _anyway = Key('encryption_down_send');
const _question = Key('send_in_the_clear');
const _yes = Key('send_in_the_clear_yes');
const _no = Key('send_in_the_clear_no');
final _field = find.byKey(const Key('composer_field'));

/// Notes what is sent, and whether it was confirmed.
class _Sink extends TimelineController {
  _Sink(Client client, this.sent) : super(client: client, roomId: _room);

  final List<(String, bool)> sent;

  @override
  Future<void> send(
    String text, {
    List<MentionCandidate> candidates = const [],
    Event? inReplyTo,
    String? threadRootId,
  }) async => sent.add((text, mayGoInTheClear(_room)));

  @override
  Future<bool> edit(
    Event event,
    String text, {
    String? currentText,
    List<MentionCandidate> candidates = const [],
  }) async {
    sent.add((text, mayGoInTheClear(_room)));
    return true;
  }
}

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;
  late List<(String, bool)> sent;

  setUp(() {
    sent = [];
    client = FakeMatrixClient()
      ..canEncrypt = false
      ..addRoom(_room, name: 'Lobby', members: ['@jana:example.org'])
      ..state(_room, EventTypes.Encryption, {
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
      });
  });

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
        timelineControllerProvider.overrideWith((_, _) => _Sink(client, sent)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PlainChatNote(
                roomId: _room,
                composer: MessageComposer(roomId: _room, roomName: 'Lobby'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester) =>
      tester.widget<TextField>(_field).controller!.text;

  testWidgets('Enter sends nothing and keeps the text', (tester) async {
    await pump(tester);
    expect(find.byKey(_card), findsOneWidget);
    expect(find.byKey(_anyway), findsNothing);

    await tester.enterText(_field, 'secret');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(text(tester), 'secret');
    expect(find.byKey(_question), findsNothing);
  });

  testWidgets('lets a command run that sends no message', (tester) async {
    await pump(tester);
    await tester.enterText(_field, '/myroomnick Bob');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(text(tester), isEmpty);
  });

  testWidgets('follows the text from a command to a message', (tester) async {
    await pump(tester);
    await tester.enterText(_field, '/leave');
    await tester.pumpAndSettle();
    expect(find.byKey(_anyway), findsNothing);
    // The SDK takes this for a message.
    await tester.enterText(_field, '/leave\nthanks all');
    await tester.pumpAndSettle();
    expect(find.byKey(_anyway), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(text(tester), '/leave\nthanks all');
  });

  testWidgets('sends one message once it is confirmed', (tester) async {
    await pump(tester);
    await tester.enterText(_field, 'on my way');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_anyway));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(_question),
        matching: find.text('on my way'),
      ),
      findsOneWidget,
    );

    // Enter is the way out, not a yes.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(_question), findsNothing);
    expect(sent, isEmpty);
    expect(text(tester), 'on my way');

    await tester.tap(find.byKey(_anyway));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_yes));
    await tester.pumpAndSettle();
    expect(sent, [('on my way', true)]);
    expect(text(tester), isEmpty);
    expect(find.byKey(_anyway), findsNothing);

    // The next one is asked about again.
    await tester.enterText(_field, 'secret');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    await tester.tap(find.byKey(_anyway));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_no));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
  });

  testWidgets('does not send what changed behind the question', (tester) async {
    await pump(tester);
    await tester.enterText(_field, 'on my way');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_anyway));
    await tester.pumpAndSettle();
    tester.widget<TextField>(_field).controller!.text = 'secret';
    await tester.tap(find.byKey(_yes));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(text(tester), 'secret');
  });

  testWidgets('offers it for text alone', (tester) async {
    await pump(tester);
    await tester.enterText(_field, 'hello');
    await tester.pumpAndSettle();
    expect(find.byKey(_anyway), findsOneWidget);
    container.read(pollDraftsProvider.notifier).set(_room, const PollDraft());
    await tester.pumpAndSettle();
    expect(find.byKey(_anyway), findsNothing);
  });

  testWidgets('holds back an edit, and does not offer it', (tester) async {
    await pump(tester);
    container
        .read(composerTargetsProvider.notifier)
        .edit(
          Event(
            content: {'msgtype': 'm.text', 'body': 'old'},
            type: EventTypes.Message,
            eventId: r'$mine',
            senderId: client.me,
            originServerTs: DateTime(2026),
            room: client.getRoomById(_room)!,
          ),
          text: 'old',
        );
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'new');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(text(tester), 'new');
    expect(find.byKey(_anyway), findsNothing);
  });

  testWidgets('says when the second try fails too', (tester) async {
    await pump(tester);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(_retry));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('It still does not load.'), findsOneWidget);
  });

  testWidgets('goes when it can encrypt again', (tester) async {
    await pump(tester);
    client.canEncrypt = true;
    container.read(matrixTickProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsNothing);
    await tester.enterText(_field, 'secret');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, [('secret', false)]);
  });

  testWidgets('holds back everything else, in encrypted rooms only', (
    tester,
  ) async {
    client.addRoom('!open:example.org');
    await pump(tester);
    final context = tester.element(_field);
    expect(isHeldBack(context, '!open:example.org'), isFalse);
    expect(isHeldBack(context, _room), isTrue);
    await tester.pump();
    expect(
      find.text('Encryption is not working. Nothing was sent.'),
      findsOneWidget,
    );
    expect(isHeldBack(context, _room, calling: true), isTrue);
    await tester.pump();
    expect(
      find.text('Encryption is not working. No call was started.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });
}
