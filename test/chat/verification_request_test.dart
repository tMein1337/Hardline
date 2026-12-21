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

VerificationReply _reply(
  String type, {
  String sender = _alice,
  String? code,
  String? device,
}) => (
  type: type,
  senderId: sender,
  fromDevice: device,
  code: code,
  redacted: false,
);

void main() {
  VerificationEnd? endFrom(Iterable<VerificationReply> replies) =>
      verificationRecordFrom(
        replies,
        me: _me,
        myDevice: 'HERE',
        parties: {_me, _alice},
      ).end;

  group('what the room recorded', () {
    test('a ready from one of our sessions means it was answered', () {
      expect(
        verificationRecordFrom(
          [_reply(EventTypes.KeyVerificationReady)],
          me: _me,
          myDevice: 'HERE',
          parties: {_me, _alice},
        ).answeredByUs,
        isFalse,
      );
      expect(
        verificationRecordFrom(
          [
            _reply(
              EventTypes.KeyVerificationReady,
              sender: _me,
              device: 'PHONE',
            ),
          ],
          me: _me,
          myDevice: 'HERE',
          parties: {_me, _alice},
        ).answeredByUs,
        isTrue,
      );
    });

    test('our ready from this computer is not another session', () {
      expect(
        verificationRecordFrom(
          [
            _reply(
              EventTypes.KeyVerificationReady,
              sender: _me,
              device: 'HERE',
            ),
          ],
          me: _me,
          myDevice: 'HERE',
          parties: {_me, _alice},
        ).answeredByUs,
        isFalse,
      );
    });

    test('nothing yet while only the steps in between arrived', () {
      expect(
        endFrom([
          _reply(EventTypes.KeyVerificationReady),
          _reply(EventTypes.KeyVerificationStart),
        ]),
        isNull,
      );
    });

    test('done means it went through', () {
      expect(
        endFrom([
          _reply(EventTypes.KeyVerificationReady),
          _reply(EventTypes.KeyVerificationDone),
          _reply(EventTypes.KeyVerificationDone, sender: _me),
        ]),
        const VerificationEnd.done(),
      );
    });

    test('a cancel wins, with who sent it and why', () {
      expect(
        endFrom([
          _reply(EventTypes.KeyVerificationDone, sender: _me),
          _reply(EventTypes.KeyVerificationCancel, code: 'm.mismatched_sas'),
        ]),
        const VerificationEnd.cancelled(by: _alice, code: 'm.mismatched_sas'),
      );
    });

    test('a redacted cancel does not count', () {
      expect(
        endFrom([
          (
            type: EventTypes.KeyVerificationCancel,
            senderId: _alice,
            fromDevice: null,
            code: 'm.user',
            redacted: true,
          ),
        ]),
        isNull,
      );
    });

    test('only the two people verifying speak for it', () {
      const carol = '@carol:example.org';
      expect(
        endFrom([
          _reply(EventTypes.KeyVerificationDone, sender: carol),
          _reply(
            EventTypes.KeyVerificationCancel,
            sender: carol,
            code: 'm.mismatched_sas',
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
      bool forUs = true,
      bool fromThisDevice = false,
      KeyVerificationState? live,
      bool liveAtRequest = false,
      VerificationEnd? end,
      bool answeredByUs = false,
      bool answeredByThem = false,
      bool echo = false,
      bool failed = false,
      bool otherVerified = false,
      bool settled = false,
      Duration age = const Duration(minutes: 1),
    }) => verificationRowState(
      mine: mine,
      forUs: forUs,
      fromThisDevice: fromThisDevice,
      live: live,
      liveAtRequest: liveAtRequest,
      record: VerificationRecord(
        end: end,
        answeredByUs: answeredByUs,
        answeredByThem: answeredByThem,
      ),
      echo: echo,
      failed: failed,
      otherVerified: otherVerified,
      settled: settled,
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
          otherVerified: true,
        ),
        VerificationRowState.verified,
      );
      expect(
        state(live: KeyVerificationState.done),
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
          liveAtRequest: true,
        ),
        VerificationRowState.waiting,
      );
      // Not filed yet: still a local echo.
      expect(
        state(mine: true, fromThisDevice: true, echo: true),
        VerificationRowState.waiting,
      );
      // Just sent: the SDK files it a moment after the server answers.
      expect(
        state(mine: true, fromThisDevice: true),
        VerificationRowState.waiting,
      );
      // Answered, then lost to a restart: not "did not answer".
      expect(
        state(
          mine: true,
          fromThisDevice: true,
          answeredByThem: true,
          settled: true,
        ),
        VerificationRowState.interrupted,
      );
      // Sent from our phone and answered there: still that one's.
      expect(
        state(mine: true, answeredByThem: true, settled: true),
        VerificationRowState.elsewhere,
      );
      // Sent before a restart: the SDK has forgotten it.
      expect(
        state(mine: true, fromThisDevice: true, settled: true),
        VerificationRowState.expired,
      );
      // Never left this computer.
      expect(
        state(mine: true, fromThisDevice: true, failed: true),
        VerificationRowState.failed,
      );
      expect(state(mine: true), VerificationRowState.elsewhere);
    });

    test('waiting for the start to be accepted is running, not waiting', () {
      expect(
        state(mine: true, live: KeyVerificationState.waitingAccept),
        VerificationRowState.active,
      );
      // The receiving side, right after Verify.
      expect(
        state(live: KeyVerificationState.waitingAccept, liveAtRequest: true),
        VerificationRowState.active,
      );
    });

    test('a request between two other people is not ours', () {
      expect(
        state(forUs: false, live: KeyVerificationState.askAccept),
        VerificationRowState.others,
      );
    });

    test('answered in another of our sessions', () {
      expect(state(answeredByUs: true), VerificationRowState.elsewhere);
      // Finished there, but not trusted here yet.
      expect(
        state(answeredByUs: true, end: const VerificationEnd.done()),
        VerificationRowState.finishedUntrusted,
      );
      expect(
        state(
          answeredByUs: true,
          end: const VerificationEnd.done(),
          otherVerified: true,
        ),
        VerificationRowState.verified,
      );
      // The SDK's own copy still says askAccept, or error once it noticed.
      expect(
        state(answeredByUs: true, live: KeyVerificationState.askAccept),
        VerificationRowState.elsewhere,
      );
      expect(
        state(answeredByUs: true, live: KeyVerificationState.error),
        VerificationRowState.elsewhere,
      );
    });

    test('a fresh request the SDK has not filed yet is arriving', () {
      expect(state(), VerificationRowState.arriving);
      // Still not filed after the grace: read back after a restart.
      expect(state(settled: true), VerificationRowState.expired);
    });

    test('a done claim alone is not a green shield', () {
      expect(
        state(end: const VerificationEnd.done(), settled: true),
        VerificationRowState.finishedUntrusted,
      );
      // Nor, hours later, a request nobody answered.
      expect(
        state(
          mine: true,
          fromThisDevice: true,
          end: const VerificationEnd.done(),
          age: const Duration(hours: 3),
        ),
        VerificationRowState.finishedUntrusted,
      );
      expect(
        state(end: const VerificationEnd.done(), otherVerified: true),
        VerificationRowState.verified,
      );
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
      // The SDK keeps an unanswered request as long as it syncs.
      expect(
        state(
          live: KeyVerificationState.askAccept,
          age: const Duration(hours: 4),
        ),
        VerificationRowState.expired,
      );
      expect(
        state(
          mine: true,
          fromThisDevice: true,
          live: KeyVerificationState.waitingAccept,
          liveAtRequest: true,
          age: const Duration(hours: 4),
        ),
        VerificationRowState.expired,
      );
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
              verification: VerificationRecord(end: end),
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

    testWidgets('a done claim without trusted keys is no green shield', (
      tester,
    ) async {
      await pump(tester, request(), end: const VerificationEnd.done());

      expect(find.text('Alice is verified'), findsNothing);
      expect(find.text('Verification finished'), findsOneWidget);
      expect(find.text('Verify Alice'), findsOneWidget);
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

    testWidgets('a request for somebody else has nothing to click', (
      tester,
    ) async {
      final event = request();
      event.content['to'] = '@bob:example.org';
      await pump(tester, event);

      expect(find.textContaining('asked'), findsOneWidget);
      expect(find.text('Verify Alice'), findsNothing);
      expect(find.text('Verify'), findsNothing);
    });
  });
}
