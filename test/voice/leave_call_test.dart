// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/rooms/room_admin.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/livekit_token_service.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';
import 'package:hardline/features/voice/voice_prefs_state.dart';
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

  group('a departure this client knows of', () {
    final start = DateTime.now().subtract(const Duration(minutes: 10));
    late FakeMatrixClient client;
    late Room room;

    Event event(
      String type,
      Map<String, Object?> content,
      String stateKey,
      int minute,
    ) => Event(
      type: type,
      content: content,
      senderId: _bob,
      stateKey: stateKey,
      eventId: '\$$type$minute',
      originServerTs: start.add(Duration(minutes: minute)),
      room: room,
    );
    Event inCall(int minute) => event(
      kCallMemberEventType,
      {'application': kCallApplication, 'device_id': 'B'},
      MatrixRtcMembership.stateKeyFor(userId: _bob, deviceId: 'B'),
      minute,
    );
    Event member(String membership, int minute) =>
        event(EventTypes.RoomMember, {'membership': membership}, _bob, minute);

    setUp(() {
      client = FakeMatrixClient();
      room = client.addRoom(_a, members: [_bob]);
    });

    test('ends a call membership from before it', () {
      room
        ..setState(inCall(1))
        ..setState(member('leave', 2));
      expect(liveMembershipsOf(room), isEmpty);
    });

    // A gap in the sync can leave the rejoin out; see `liveMembershipsOf`.
    test('does not end one from after it', () {
      room
        ..setState(member('leave', 1))
        ..setState(inCall(2));
      expect(liveMembershipsOf(room), hasLength(1));
    });

    test('is news to the call only from somebody in it', () {
      expect(affectsCallMemberships(room, member('leave', 1)), isFalse);
      room.setState(inCall(2));
      expect(affectsCallMemberships(room, inCall(2)), isTrue);
      expect(affectsCallMemberships(room, member('leave', 3)), isTrue);
      expect(affectsCallMemberships(room, member('join', 3)), isFalse);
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
