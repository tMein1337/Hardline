// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/forwarding.dart';
import 'package:hardline/features/chat/widgets/forward_dialog.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _from = '!from:example.org';
const _general = '!general:example.org';
const _random = '!random:example.org';

void main() {
  late FakeMatrixClient client;
  late Room from;

  setUp(() {
    client = FakeMatrixClient();
    from = client.addRoom(_from, name: 'Origin');
  });

  Event message(
    Map<String, Object?> content, {
    String type = EventTypes.Message,
    EventStatus status = EventStatus.synced,
  }) => Event(
    content: content,
    type: type,
    eventId: r'$1',
    senderId: '@alice:example.org',
    originServerTs: DateTime(2026),
    room: from,
    status: status,
  );

  group('forwardContent', () {
    test('keeps the text and its formatting, pings nobody', () {
      final content = forwardContent(
        message({
          'msgtype': MessageTypes.Text,
          'body': 'hello **@bob**',
          'format': 'org.matrix.custom.html',
          'formatted_body': 'hello <strong>@bob</strong>',
          'm.mentions': {
            'user_ids': ['@bob:example.org'],
          },
        }),
      );

      expect(content, {
        'msgtype': MessageTypes.Text,
        'body': 'hello **@bob**',
        'format': 'org.matrix.custom.html',
        'formatted_body': 'hello <strong>@bob</strong>',
        'm.mentions': <String, Object?>{},
      });
    });

    test('a reply loses its relation and its quoted fallback', () {
      final content = forwardContent(
        message({
          'msgtype': MessageTypes.Text,
          'body': '> <@bob:example.org> question\n\nthe answer',
          'format': 'org.matrix.custom.html',
          'formatted_body':
              '<mx-reply><blockquote>In reply to question</blockquote>'
              '</mx-reply>the <em>answer</em>',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': r'$q'},
          },
        }),
      )!;

      expect(content['body'], 'the answer');
      expect(content['formatted_body'], 'the <em>answer</em>');
      expect(content.containsKey('m.relates_to'), isFalse);
    });

    test('a quote typed by hand is not mistaken for a reply', () {
      final content = forwardContent(
        message({
          'msgtype': MessageTypes.Text,
          'body': '> <@bob:example.org> said this\n\nand I agree',
        }),
      )!;

      expect(content['body'], '> <@bob:example.org> said this\n\nand I agree');
    });

    test('a CRLF reply fallback is stripped', () {
      expect(
        stripReplyFallback('> <@a:x.org> hi\r\n> more\r\n\r\nanswer'),
        'answer',
      );
    });

    // `[^\n]*` could take a line's `\r` or leave it, so a fallback with no
    // blank line after it backtracked exponentially before failing.
    test('CRLF quote lines with no blank line after them fail fast', () {
      final body = '> <@a:x.org> hi\r\n${'> q\r\n' * 40}answer';
      final watch = Stopwatch()..start();

      expect(stripReplyFallback(body), body);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('a thread message arrives as a plain message', () {
      final content = forwardContent(
        message({
          'msgtype': MessageTypes.Text,
          'body': 'in a thread',
          'm.relates_to': {'rel_type': 'm.thread', 'event_id': r'$root'},
        }),
      )!;

      expect(content.containsKey('m.relates_to'), isFalse);
    });

    test('an encrypted picture passes on its file block, not a new upload', () {
      final file = {
        'url': 'mxc://example.org/cat',
        'key': {'k': 'secret', 'alg': 'A256CTR'},
        'iv': 'iv',
        'hashes': {'sha256': 'hash'},
        'v': 'v2',
      };
      final content = forwardContent(
        message({
          'msgtype': MessageTypes.Image,
          'body': 'cat.png',
          'file': file,
          'info': {'w': 10, 'h': 10, 'mimetype': 'image/png'},
        }),
      )!;

      expect(content['msgtype'], MessageTypes.Image);
      expect(content['file'], file);
      expect(content['info'], {'w': 10, 'h': 10, 'mimetype': 'image/png'});
      expect(client.calls, isEmpty);
    });

    test('a sticker stays a sticker', () {
      final event = message({
        'body': 'wave',
        'url': 'mxc://example.org/wave',
        'info': <String, Object?>{},
      }, type: EventTypes.Sticker);

      expect(forwardContent(event)?['url'], 'mxc://example.org/wave');
    });

    test('what cannot be forwarded', () {
      expect(
        forwardContent(
          message({
            'msgtype': 'm.key.verification.request',
            'body': 'wants to verify',
          }),
        ),
        isNull,
      );
      expect(
        forwardContent(message({'body': 'no type'})),
        isNull,
        reason: 'a message without a msgtype',
      );
      expect(
        forwardContent(
          message({'body': 'poll'}, type: 'org.matrix.msc3381.poll.start'),
        ),
        isNull,
      );
    });

    test('a copy does not share maps with the event it came from', () {
      final event = message({
        'msgtype': MessageTypes.Image,
        'body': 'cat.png',
        'info': {'w': 10},
      });
      final content = forwardContent(event)!;
      (content['info']! as Map)['w'] = 99;

      expect((event.content['info']! as Map)['w'], 10);
    });
  });

  test('a message still sending cannot be forwarded yet', () {
    final sending = message({
      'msgtype': MessageTypes.Text,
      'body': 'on its way',
    }, status: EventStatus.sending);
    final sent = message({'msgtype': MessageTypes.Text, 'body': 'there'});

    expect(canForward(sending, sending), isFalse);
    expect(canForward(sent, sent), isTrue);
  });

  test('targets: joined rooms where this account may post, no spaces', () {
    client.addRoom(_general, name: 'General');
    client.addRoom('!space:example.org', name: 'A space', space: true);
    client.addRoom(
      '!invited:example.org',
      name: 'Invited',
      membership: Membership.invite,
    );
    client.addRoom(
      '!announce:example.org',
      name: 'Announcements',
      powerLevels: {'events_default': 50},
    );

    final ids = [
      for (final room in forwardTargets(
        client,
        message({'msgtype': MessageTypes.Text, 'body': 'x'}),
      ))
        room.id,
    ];

    expect(ids, unorderedEquals([_from, _general]));
  });

  group('dialog', () {
    Future<void> pumpBar(WidgetTester tester, Event event) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [clientProvider.overrideWithValue(client)],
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
    }

    testWidgets('forwards nothing that could not be encrypted', (tester) async {
      client
        ..canEncrypt = false
        ..addRoom(_general, name: 'General')
        ..state(_general, EventTypes.Encryption, {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
        });
      await pumpBar(
        tester,
        message({'msgtype': MessageTypes.Text, 'body': 'secret'}),
      );
      await tester.tap(find.byKey(const Key('message_action_forward')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('forward_send_$_general')));
      await tester.pump();
      expect(client.sentMessages, isEmpty);
      expect(find.byKey(const Key('forward_sent_$_general')), findsNothing);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('forwards from the hover bar into the rooms picked', (
      tester,
    ) async {
      client.addRoom(_general, name: 'General');
      client.addRoom(_random, name: 'Random');
      final event = message({
        'msgtype': MessageTypes.Text,
        'body': '> <@bob:example.org> hi\n\nworth sharing',
        'm.relates_to': {
          'm.in_reply_to': {'event_id': r'$q'},
        },
      });
      await pumpBar(tester, event);

      await tester.tap(find.byKey(const Key('message_action_forward')));
      await tester.pumpAndSettle();
      expect(find.byType(ForwardDialog), findsOneWidget);
      expect(find.text('worth sharing'), findsOneWidget);

      // Search narrows the list.
      await tester.enterText(find.byKey(const Key('forward_search')), 'gen');
      await tester.pump();
      expect(find.text('General'), findsOneWidget);
      expect(find.text('Random'), findsNothing);

      await tester.tap(find.byKey(const Key('forward_send_$_general')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('forward_sent_$_general')), findsOneWidget);
      expect(client.sentMessages, hasLength(1));
      final sent = client.sentMessages.single;
      expect(sent.roomId, _general);
      expect(sent.type, EventTypes.Message);
      expect(sent.content['body'], 'worth sharing');
      expect(sent.content.containsKey('m.relates_to'), isFalse);

      // A second room in the same visit; the first still says Sent.
      await tester.enterText(find.byKey(const Key('forward_search')), '');
      await tester.pump();
      await tester.tap(find.byKey(const Key('forward_send_$_random')));
      await tester.pumpAndSettle();
      expect(client.sentMessages.map((m) => m.roomId), [_general, _random]);
      expect(find.byKey(const Key('forward_sent_$_general')), findsOneWidget);

      await tester.tap(find.byKey(const Key('forward_done')));
      await tester.pumpAndSettle();
      expect(find.byType(ForwardDialog), findsNothing);
    });

    testWidgets('a refused send can be tried again', (tester) async {
      client.addRoom(_general, name: 'General');
      client.refuse['send'] = FakeMatrixClient.forbidden();
      await pumpBar(
        tester,
        message({'msgtype': MessageTypes.Text, 'body': 'hello'}),
      );

      await tester.tap(find.byKey(const Key('message_action_forward')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('forward_send_$_general')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forward_retry_$_general')), findsOneWidget);

      client.refuse.remove('send');
      await tester.tap(find.byKey(const Key('forward_retry_$_general')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('forward_sent_$_general')), findsOneWidget);
    });

    testWidgets('a verification request offers no forward', (tester) async {
      await pumpBar(
        tester,
        message({'msgtype': 'm.key.verification.request', 'body': 'verify'}),
      );
      expect(find.byKey(const Key('message_action_forward')), findsNothing);
    });
  });
}
