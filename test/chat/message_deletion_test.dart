// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/message_deletion.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/features/chat/widgets/message_body.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _bob = '@bob:example.org';
const _roomId = '!a:example.org';

/// Answers the two requests deleting makes, and writes down what it was
/// asked: one `redact <event> <content>` line per deletion.
class _RedactingClient extends FakeMatrixClient {
  _RedactingClient() : super(me: _me);

  /// What `/relations/{event}/m.replace` returns, by message id.
  final Map<String, List<MatrixEvent>> edits = {};

  final List<String> redactions = [];

  @override
  Future<GetRelatingEventsWithRelTypeResponse> getRelatingEventsWithRelType(
    String roomId,
    String eventId,
    String relType, {
    String? from,
    String? to,
    int? limit,
    Direction? dir,
    bool? recurse,
  }) async =>
      GetRelatingEventsWithRelTypeResponse(chunk: edits[eventId] ?? const []);

  @override
  Future<Map<String, Object?>> request(
    RequestType type,
    String action, {
    dynamic data = '',
    String contentType = 'application/json',
    Map<String, Object?>? query,
  }) async {
    final match = RegExp(r'/redact/([^/]+)/').firstMatch(action);
    if (type != RequestType.PUT || match == null) {
      throw StateError('Unexpected request $type $action');
    }
    redactions.add('redact ${Uri.decodeComponent(match[1]!)} $data');
    return {'event_id': '\$redaction${redactions.length}'};
  }
}

void main() {
  late _RedactingClient client;
  late Room room;

  void inRoom({int myLevel = 0}) {
    room = client.addRoom(_roomId, levels: {_me: myLevel}, members: [_bob]);
  }

  setUp(() {
    client = _RedactingClient();
    inRoom();
  });

  Event message({
    String sender = _me,
    String id = r'$m',
    EventStatus status = EventStatus.synced,
    Map<String, Object?>? redactedBecause,
  }) => Event(
    content: redactedBecause == null
        ? {'msgtype': MessageTypes.Text, 'body': 'hello'}
        : {},
    type: EventTypes.Message,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime(2026),
    status: status,
    unsigned: redactedBecause == null
        ? null
        : {'redacted_because': redactedBecause},
    room: room,
  );

  Map<String, Object?> redaction({
    String sender = _me,
    Map<String, Object?> content = const {},
  }) => {
    'type': EventTypes.Redaction,
    'event_id': r'$r',
    'sender': sender,
    'origin_server_ts': 0,
    'redacts': r'$m',
    'content': content,
  };

  group('who may delete', () {
    test('our own message, as soon as the server has it', () {
      expect(canDeleteMessage(message()), isTrue);
      expect(canDeleteMessage(message(status: EventStatus.sending)), isFalse);
      // Never sent: thrown away rather than deleted, but still offered.
      expect(canDeleteMessage(message(status: EventStatus.error)), isTrue);
    });

    test('somebody else\'s only with the room\'s redact level', () {
      expect(canDeleteMessage(message(sender: _bob)), isFalse);
      expect(deletesSomeoneElses(message(sender: _bob)), isTrue);

      client = _RedactingClient();
      inRoom(myLevel: 50);
      expect(canDeleteMessage(message(sender: _bob)), isTrue);
      // A failed send of somebody else's is not a thing; never offered.
      expect(
        canDeleteMessage(message(sender: _bob, status: EventStatus.error)),
        isFalse,
      );
    });

    test('nothing that is already deleted', () {
      expect(canDeleteMessage(message(redactedBecause: redaction())), isFalse);
    });
  });

  group('deleting', () {
    test('takes the sender\'s edits along first, marked as edits', () async {
      client.edits[r'$m'] = [
        MatrixEvent(
          type: EventTypes.Message,
          content: const {},
          senderId: _me,
          eventId: r'$edit1',
          originServerTs: DateTime(2026),
        ),
        // Somebody else's "edit" was never shown as one; not ours to delete.
        MatrixEvent(
          type: EventTypes.Message,
          content: const {},
          senderId: _bob,
          eventId: r'$bogus',
          originServerTs: DateTime(2026),
        ),
      ];

      await deleteMessage(message(), reason: '  typo  ');

      expect(client.redactions, [
        'redact \$edit1 {reason: typo, $kRedactedEditOfKey: \$m}',
        'redact \$m {reason: typo}',
      ]);
    });

    test('without a reason sends an empty redaction', () async {
      await deleteMessage(message());
      expect(client.redactions, ['redact \$m {}']);
    });
  });

  test('a deleted edit is told apart by its redaction', () {
    expect(isDeletedEdit(redactionContent(editOf: r'$m')), isTrue);
    expect(isDeletedEdit(redactionContent(reason: 'spam')), isFalse);
    expect(isDeletedEdit(null), isFalse);
  });

  group('what is left behind', () {
    test('says who removed it, unless it was the sender', () {
      expect(
        deletedMessageLabel(message(redactedBecause: redaction())),
        'Message deleted',
      );
      expect(
        deletedMessageLabel(
          message(
            redactedBecause: redaction(
              sender: _bob,
              content: {'reason': 'off topic'},
            ),
          ),
        ),
        'Removed by Bob: off topic',
      );
    });

    testWidgets('is drawn in place of the message', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: MessageBody(
              event: message(redactedBecause: redaction()),
              isPending: false,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('message_deleted')), findsOneWidget);
      expect(find.text('Message deleted'), findsOneWidget);
    });
  });

  group('the hover bar', () {
    Future<void> pumpBar(WidgetTester tester, Event event) => tester.pumpWidget(
      ProviderScope(
        // The bar asks the room whether the message is pinned.
        overrides: [clientProvider.overrideWithValue(event.room.client)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Center(
              child: MessageActionBar(original: event, shown: event),
            ),
          ),
        ),
      ),
    );

    testWidgets('asks before deleting our own message', (tester) async {
      await pumpBar(tester, message());

      await tester.tap(find.byKey(const Key('message_action_delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete message?'), findsOneWidget);
      // No reason to give for one's own message.
      expect(find.byKey(const Key('delete_message_reason')), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(client.redactions, isEmpty);

      await tester.tap(find.byKey(const Key('message_action_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete_message_confirm')));
      await tester.pumpAndSettle();
      expect(client.redactions, ['redact \$m {}']);
    });

    testWidgets('offers no delete on somebody else\'s message to a member', (
      tester,
    ) async {
      await pumpBar(tester, message(sender: _bob));
      expect(find.byKey(const Key('message_action_delete')), findsNothing);
    });

    testWidgets('lets a moderator remove it, with a reason', (tester) async {
      client = _RedactingClient();
      inRoom(myLevel: 50);
      await pumpBar(tester, message(sender: _bob));

      await tester.tap(find.byKey(const Key('message_action_delete')));
      await tester.pumpAndSettle();
      expect(find.text('Remove message?'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('delete_message_reason')),
        'spam',
      );
      await tester.tap(find.byKey(const Key('delete_message_confirm')));
      await tester.pumpAndSettle();
      expect(client.redactions, ['redact \$m {reason: spam}']);
    });
  });
}
