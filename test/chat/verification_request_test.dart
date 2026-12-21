// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/verification_request.dart';
import 'package:hardline/features/chat/widgets/message_body.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _room = '!dm:example.org';
const _me = '@me:example.org';
const _alice = '@alice:example.org';

VerificationReply _reply(String type, {String sender = _alice, String? code}) =>
    (type: type, senderId: sender, code: code, redacted: false);

void main() {
  group('how a verification ended', () {
    test('nothing yet while only the steps in between arrived', () {
      expect(
        verificationEndFrom([
          _reply(EventTypes.KeyVerificationReady),
          _reply(EventTypes.KeyVerificationStart),
        ]),
        isNull,
      );
    });

    test('done means it went through', () {
      expect(
        verificationEndFrom([
          _reply(EventTypes.KeyVerificationReady),
          _reply(EventTypes.KeyVerificationDone),
          _reply(EventTypes.KeyVerificationDone, sender: _me),
        ]),
        const VerificationEnd.done(),
      );
    });

    test('a cancel wins, with who sent it and why', () {
      expect(
        verificationEndFrom([
          _reply(EventTypes.KeyVerificationDone, sender: _me),
          _reply(EventTypes.KeyVerificationCancel, code: 'm.mismatched_sas'),
        ]),
        const VerificationEnd.cancelled(by: _alice, code: 'm.mismatched_sas'),
      );
    });

    test('a redacted cancel does not count', () {
      expect(
        verificationEndFrom([
          (
            type: EventTypes.KeyVerificationCancel,
            senderId: _alice,
            code: 'm.user',
            redacted: true,
          ),
        ]),
        isNull,
      );
    });
  });

  group('what the row shows', () {
    final sent = DateTime(2026, 12, 21, 17);

    VerificationRowState state({
      bool mine = false,
      bool fromThisDevice = false,
      KeyVerificationState? live,
      VerificationEnd? end,
      Duration age = const Duration(minutes: 1),
    }) => verificationRowState(
      mine: mine,
      fromThisDevice: fromThisDevice,
      live: live,
      end: end,
      sent: sent,
      now: sent.add(age),
    );

    test('an incoming request the SDK holds can be answered', () {
      expect(
        state(live: KeyVerificationState.askAccept),
        VerificationRowState.open,
      );
    });

    test('once accepted it runs, then ends as the room recorded', () {
      expect(
        state(live: KeyVerificationState.askSas),
        VerificationRowState.active,
      );
      expect(
        state(
          live: KeyVerificationState.askSas,
          end: const VerificationEnd.done(),
        ),
        VerificationRowState.verified,
      );
      expect(
        state(end: const VerificationEnd.cancelled(by: _alice)),
        VerificationRowState.cancelled,
      );
    });

    test('our own request waits for the other side', () {
      expect(
        state(
          mine: true,
          fromThisDevice: true,
          live: KeyVerificationState.waitingAccept,
        ),
        VerificationRowState.waiting,
      );
      expect(state(mine: true), VerificationRowState.elsewhere);
    });

    test('after ten minutes nothing is left to answer', () {
      expect(
        state(age: const Duration(minutes: 11)),
        VerificationRowState.expired,
      );
      expect(
        state(mine: true, age: const Duration(minutes: 11)),
        VerificationRowState.expired,
      );
      // Not held by the SDK (this computer was off when it came in): it
      // cannot be answered here, however fresh.
      expect(state(), VerificationRowState.expired);
    });
  });

  group('the row in the chat', () {
    late Room room;

    setUp(() {
      final client = FakeMatrixClient(me: _me);
      room = client.addRoom(_room, members: [_alice]);
      client.member(_room, _alice, displayName: 'Alice');
    });

    Event request({String sender = _alice}) => Event(
      type: EventTypes.Message,
      content: {
        'msgtype': EventTypes.KeyVerificationRequest,
        'body':
            'Alice is requesting to verify your key, but your client '
            'does not support in-chat key verification.',
        'from_device': 'ALICEDEVICE',
        'methods': ['m.sas.v1'],
        'to': sender == _me ? _alice : _me,
      },
      senderId: sender,
      eventId: r'$request',
      room: room,
      originServerTs: DateTime(2026),
    );

    Future<void> pump(
      WidgetTester tester,
      Event event, {
      VerificationEnd? end,
    }) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: MessageBody(
              event: event,
              isPending: false,
              verificationEnd: end,
            ),
          ),
        ),
      ),
    );

    testWidgets('is a card, not the fallback text', (tester) async {
      await pump(tester, request());

      expect(find.byKey(const Key('verification_request_row')), findsOneWidget);
      expect(find.textContaining('does not support'), findsNothing);
      // Long past its ten minutes: a new request instead of a dead button.
      expect(find.text('Verification request expired'), findsOneWidget);
      expect(find.text('Verify Alice'), findsOneWidget);
    });

    testWidgets('says when it went through', (tester) async {
      await pump(tester, request(), end: const VerificationEnd.done());

      expect(find.text('Alice is verified'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
      expect(find.text('Verify Alice'), findsNothing);
    });

    testWidgets('names who cancelled, and why', (tester) async {
      await pump(
        tester,
        request(),
        end: const VerificationEnd.cancelled(by: _alice, code: 'm.user'),
      );
      expect(find.text('Verification cancelled'), findsOneWidget);
      expect(find.text('Alice cancelled.'), findsOneWidget);

      await pump(
        tester,
        request(),
        end: const VerificationEnd.cancelled(by: _me, code: 'm.mismatched_sas'),
      );
      expect(find.text('The codes did not match.'), findsOneWidget);
    });

    testWidgets('our own unanswered request offers to try again', (
      tester,
    ) async {
      await pump(tester, request(sender: _me));

      expect(find.text('You asked Alice to verify'), findsOneWidget);
      expect(find.text('Alice did not answer in time.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}
