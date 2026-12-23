// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/highlight_provider.dart';
import 'package:hardline/features/chat/timeline_controller.dart';
import 'package:hardline/features/chat/timeline_provider.dart';
import 'package:hardline/features/chat/widgets/reply_preview.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

/// Answers the quote from a fixed set of events instead of a timeline.
class _Quotes extends TimelineController {
  _Quotes({required super.client, required super.roomId, required this.known});

  final Map<String, Event> known;

  @override
  Event? loadedDisplayEvent(String eventId) => known[eventId];

  @override
  Future<Event?> fetchEvent(String eventId) async => known[eventId];
}

void main() {
  late FakeMatrixClient client;
  late Room room;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    client = FakeMatrixClient();
    room = client.addRoom('!a:example.org');
  });

  Event message(String id, String sender, String body) => Event(
    content: {'msgtype': MessageTypes.Text, 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime(2026, 12, 19, 12),
    room: room,
  );

  test('an edit keeps emoji that were turned from names on sending', () {
    final event = Event(
      content: {
        'msgtype': MessageTypes.Text,
        'body': '**go** :rocket: `:tada:`',
        'format': 'org.matrix.custom.html',
        'formatted_body': '<strong>go</strong> 🚀 <code>:tada:</code>',
      },
      type: EventTypes.Message,
      eventId: r'$1',
      senderId: '@me:example.org',
      originServerTs: DateTime(2026),
      room: room,
    );
    expect(editableText(event), '**go** 🚀 `:tada:`');
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Map<String, Event> known,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          clientProvider.overrideWithValue(client),
          timelineControllerProvider.overrideWith(
            (ref, roomId) =>
                _Quotes(client: client, roomId: roomId, known: known),
          ),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(
            body: SizedBox(
              width: 900,
              child: ReplyPreview(
                roomId: '!a:example.org',
                replyToEventId: r'$q',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byType(ReplyPreview)));
  }

  testWidgets('names who is answered and shows one line of it', (tester) async {
    await pump(tester, {
      r'$q': message(r'$q', '@alice:example.org', 'first line\nsecond line'),
    });

    expect(find.text('Reply to '), findsOneWidget);
    expect(
      find.textContaining(RegExp('alice', caseSensitive: false)),
      findsOneWidget,
    );
    expect(find.text('first line second line'), findsOneWidget);
  });

  testWidgets('says "You" for an answer to your own message', (tester) async {
    await pump(tester, {r'$q': message(r'$q', '@me:example.org', 'mine')});

    expect(find.text('You'), findsOneWidget);
  });

  testWidgets('stays a quote, not a banner, in a wide chat', (tester) async {
    await pump(tester, {r'$q': message(r'$q', '@alice:example.org', 'hi')});

    final size = tester.getSize(find.byKey(const Key('reply_preview')));
    expect(size.width, lessThanOrEqualTo(520));
  });

  testWidgets('clicking it jumps to the message', (tester) async {
    final container = await pump(tester, {
      r'$q': message(r'$q', '@alice:example.org', 'hi'),
    });

    await tester.tap(find.byKey(const Key('reply_preview')));
    await tester.pump();

    final request = container.read(highlightedEventProvider);
    expect(request?.eventId, r'$q');
    expect(request?.roomId, '!a:example.org');
  });

  testWidgets('says so when the message cannot be found', (tester) async {
    await pump(tester, const {});

    expect(find.text('Original message not available'), findsOneWidget);
    expect(find.byKey(const Key('reply_preview')), findsNothing);
  });
}
