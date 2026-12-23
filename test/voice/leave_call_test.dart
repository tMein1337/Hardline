// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/rooms/room_admin.dart';
import 'package:hardline/features/voice/departed_member_check.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/livekit_token_service.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/voice/voice_prefs_state.dart';
import 'package:http/http.dart' show ClientException;
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _bob = '@bob:example.org';
const _a = '!a:example.org';
const _b = '!b:example.org';

/// Holds every state write back until the test lets it through.
class _SlowClient extends FakeMatrixClient {
  final writes = <Completer<void>>[];

  @override
  String? get deviceID => 'DEVICE';

  @override
  Future<String> setRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey,
    Map<String, Object?> body,
  ) async {
    final gate = Completer<void>();
    writes.add(gate);
    await gate.future;
    return super.setRoomStateWithKey(roomId, eventType, stateKey, body);
  }
}

/// Answers every question about a member with [answer], or fails without one.
class _Members extends FakeMatrixClient {
  String? answer = 'ban';

  /// Those that differ from it.
  final answers = <String, String>{};
  int asked = 0;

  /// Whether questions are left without any answer at all.
  bool silent = false;

  @override
  Future<Map<String, Object?>> getRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey, {
    Format? format,
  }) async {
    asked++;
    if (silent) return Completer<Map<String, Object?>>().future;
    final membership = answers[stateKey] ?? answer;
    if (membership == null) throw TimeoutException('no answer');
    return {'membership': membership};
  }
}

/// Never answers, so a join stays "Connecting…".
class _NoTokens extends LiveKitTokenService {
  _NoTokens(Client client) : super(client: client);

  @override
  Future<LiveKitCredentials> fetch({
    required String serviceUrl,
    required String roomId,
    String slotId = '',
  }) => Completer<LiveKitCredentials>().future;
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('hanging up twice does not reset the next call', () async {
    final client = _SlowClient()..homeserver = Uri.parse('https://example.org');
    for (final id in [_a, _b]) {
      client.addRoom(id, levels: {client.me: 100}).partial = false;
    }
    final call = LiveKitCallController(
      client: client,
      tokenService: _NoTokens(client),
      readPrefs: () => const VoicePrefsState(),
      playSound: (_) {},
    );

    unawaited(call.join(_a));
    await _settle();
    expect(call.status, CallStatus.joining);

    unawaited(call.leave());
    unawaited(call.leave());
    await _settle();
    expect(client.writes, hasLength(1));
    client.writes.single.complete();
    await _settle();
    expect(call.status, CallStatus.idle);

    unawaited(call.join(_b));
    await _settle();
    expect(call.status, CallStatus.joining);
    expect(call.roomId, _b);
  });

  group('who is in the call', () {
    for (final (membership, shown) in [
      (Membership.join, true),
      (Membership.leave, false),
      (Membership.ban, false),
    ]) {
      test('${membership.name} in the room: ${shown ? 'yes' : 'no'}', () {
        final client = FakeMatrixClient();
        final room = client.addRoom(_a, members: [_bob]);
        client.state(
          _a,
          kCallMemberEventType,
          {
            'application': kCallApplication,
            'device_id': 'B',
            'created_ts': DateTime.now().millisecondsSinceEpoch,
          },
          stateKey: MatrixRtcMembership.stateKeyFor(
            userId: _bob,
            deviceId: 'B',
          ),
          sender: _bob,
        );
        client.member(_a, _bob, membership: membership);
        expect(liveMembershipsOf(room), hasLength(shown ? 1 : 0));
      });
    }
  });

  group('somebody who left with a call membership', () {
    late _Members client;
    late Room room;

    void member(String membership) => client.state(
      _a,
      EventTypes.RoomMember,
      {'membership': membership},
      stateKey: _bob,
      sender: _bob,
    );

    setUp(() {
      client = _Members();
      room = client.addRoom(_a, members: [_bob]);
      client.state(
        _a,
        kCallMemberEventType,
        {
          'application': kCallApplication,
          'device_id': 'B',
          'created_ts': DateTime.now().millisecondsSinceEpoch,
        },
        stateKey: MatrixRtcMembership.stateKeyFor(userId: _bob, deviceId: 'B'),
        sender: _bob,
      );
    });

    test('is not back in the call by being invited', () {
      member('invite');
      expect(liveMembershipsOf(room), isEmpty);
    });

    test('is shown again once the server says they returned', () async {
      member('leave');
      expect(liveMembershipsOf(room), isEmpty);

      client.answer = 'join';
      await DepartedMemberCheck(client).check();
      expect(liveMembershipsOf(room), hasLength(1));
    });

    test('stays out if the server says so, and is asked about once', () async {
      member('ban');
      final check = DepartedMemberCheck(client);
      await check.check();
      await check.check();
      expect(liveMembershipsOf(room), isEmpty);
      expect(client.asked, 1);
    });

    test('is asked about once, whatever the number of devices', () async {
      client.state(
        _a,
        kCallMemberEventType,
        {
          'application': kCallApplication,
          'device_id': 'C',
          'created_ts': DateTime.now().millisecondsSinceEpoch - 5,
        },
        stateKey: MatrixRtcMembership.stateKeyFor(userId: _bob, deviceId: 'C'),
        sender: _bob,
      );
      member('ban');
      final check = DepartedMemberCheck(client);
      await check.check();
      await check.check();
      expect(client.asked, 1);
    });

    for (final (answer, shown) in [('ban', 0), ('join', 1)]) {
      test('is up to the server for a join, which says $answer', () async {
        client.answer = answer;
        await refreshCallMembers(room);
        expect(liveMembershipsOf(room), hasLength(shown));
      });
    }

    test('counts as gone for a join that gets no answer', () async {
      const eve = '@eve:example.org';
      Future<void> refresh() => refreshCallMembers(
        room,
        patience: const Duration(milliseconds: 30),
        pause: const Duration(milliseconds: 5),
      );
      client.answer = null;
      expect(liveMembershipsOf(room), hasLength(1));
      await expectLater(refresh(), throwsA(isA<ClientException>()));
      expect(liveMembershipsOf(room), isEmpty);

      // Somebody else is there, so it is known which call to join.
      client.state(
        _a,
        kCallMemberEventType,
        {
          'application': kCallApplication,
          'device_id': 'E',
          'created_ts': DateTime.now().millisecondsSinceEpoch,
        },
        stateKey: MatrixRtcMembership.stateKeyFor(userId: eve, deviceId: 'E'),
        sender: eve,
      );
      client.answers[eve] = 'join';
      await refresh();
      expect(liveMembershipsOf(room).map((call) => call.userId), [eve]);

      client.answer = 'join';
      await DepartedMemberCheck(client).check();
      expect(liveMembershipsOf(room), hasLength(2));
    });

    test('is asked about again if known differently meanwhile', () async {
      member('leave');
      client.answer = 'join';
      final asking = refreshCallMembers(room, pause: Duration.zero);
      member('leave');
      await asking;
      expect(liveMembershipsOf(room), hasLength(1));
      expect(client.asked, 2);
    });

    test('is asked about again by a join after an error', () async {
      client.answer = null;
      final asking = refreshCallMembers(
        room,
        pause: const Duration(milliseconds: 1),
      );
      await pumpEventQueue();
      client.answer = 'ban';
      await asking;
      expect(liveMembershipsOf(room), isEmpty);
    });

    test('is asked about by a join, however they are known as gone', () async {
      member('invite');
      client.answer = 'join';
      await refreshCallMembers(room);
      expect(liveMembershipsOf(room), hasLength(1));
    });

    test('does not hold up the others when the question fails', () async {
      client
        ..answer = null
        ..addRoom(_b, members: [_bob]);
      for (final id in [_a, _b]) {
        for (final type in [EventTypes.RoomMember, kCallMemberEventType]) {
          client.state(
            id,
            type,
            {
              'membership': 'leave',
              'application': kCallApplication,
              'device_id': 'B',
              'created_ts': DateTime.now().millisecondsSinceEpoch,
            },
            stateKey: _bob,
            sender: _bob,
          );
        }
      }
      final check = DepartedMemberCheck(client);
      await check.check();
      expect(client.asked, 2);
      await check.check();
      expect(client.asked, 2, reason: 'a retry waits');
    });

    test('is asked about again when no answer comes at all', () async {
      member('leave');
      final check = DepartedMemberCheck(
        client,
        retryAfter: Duration.zero,
        patience: const Duration(milliseconds: 10),
      );
      client.silent = true;
      await check.check();

      client
        ..silent = false
        ..answer = 'join';
      await check.check();
      expect(liveMembershipsOf(room), hasLength(1));
    });

    test('is asked about again after a failure', () async {
      member('leave');
      final check = DepartedMemberCheck(client, retryAfter: Duration.zero);
      client.answer = null;
      await check.check();
      expect(liveMembershipsOf(room), isEmpty);

      client.answer = 'join';
      await check.check();
      expect(liveMembershipsOf(room), hasLength(1));
    });

    test('is news to the call, others are not', () {
      StrippedStateEvent of(String userId) => StrippedStateEvent(
        type: EventTypes.RoomMember,
        content: {'membership': 'join'},
        senderId: userId,
        stateKey: userId,
      );
      expect(affectsCallMemberships(room, of(_bob)), isTrue);
      expect(affectsCallMemberships(room, of('@eve:example.org')), isFalse);
    });
  });

  test('leaving a room hangs up first', () async {
    final order = <String>[];
    final client = _LeaveClient(order)..addRoom(_a);
    await RoomAdmin(
      client,
      hangUp: (roomId) async => order.add('hang up $roomId'),
    ).leave(_a);
    expect(order, ['hang up $_a', 'leave $_a', 'forget $_a']);
  });
}

class _LeaveClient extends FakeMatrixClient {
  _LeaveClient(this.order);

  final List<String> order;

  @override
  Future<void> leaveRoom(String roomId, {String? reason}) async =>
      order.add('leave $roomId');

  @override
  Future<void> forgetRoom(String roomId) async => order.add('forget $roomId');
}
