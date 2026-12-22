// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The patched livekit_client is driven through its own signalling events:
// that is where the bug was, and there is no server to send them here.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:livekit_client/src/internal/events.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as models;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as rtc;

models.ParticipantInfo _info(
  String identity, {
  bool gone = false,
  List<String> tracks = const [],
}) => models.ParticipantInfo(
  sid: 'PA_$identity',
  identity: identity,
  name: identity,
  state: gone
      ? models.ParticipantInfo_State.DISCONNECTED
      : models.ParticipantInfo_State.ACTIVE,
  tracks: [
    for (final sid in tracks)
      models.TrackInfo(sid: sid, type: models.TrackType.AUDIO),
  ],
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<lk.Room> joined({
    List<models.ParticipantInfo> others = const [],
  }) async {
    final room = lk.Room();
    room.engine.events.emit(
      EngineJoinResponseEvent(
        response: rtc.JoinResponse(
          room: models.Room(name: 'room'),
          participant: _info('me'),
          otherParticipants: others,
        ),
      ),
    );
    await _settle();
    return room;
  }

  void update(lk.Room room, models.ParticipantInfo info) => room
      .engine
      .signalClient
      .events
      .emit(SignalParticipantUpdateEvent(participants: [info]));

  // The two updates are handled concurrently: the first was still taking the
  // tracks down when the second removed the person, and then put them back.
  test('an update still being applied does not bring back who left', () async {
    final room = await joined(
      others: [
        _info('bob', tracks: ['TR_1', 'TR_2']),
      ],
    );
    expect(room.remoteParticipants.keys, ['bob']);

    update(room, _info('bob'));
    update(room, _info('bob', gone: true));
    await _settle();
    expect(room.remoteParticipants, isEmpty);
  });

  test('somebody gone while being added does not stay', () async {
    final room = await joined();
    update(room, _info('bob', tracks: ['TR_1']));
    update(room, _info('bob', gone: true));
    await _settle();
    expect(room.remoteParticipants, isEmpty);
  });

  test('coming back after leaving works', () async {
    final room = await joined(others: [_info('bob')]);
    update(room, _info('bob', gone: true));
    await _settle();
    update(room, _info('bob'));
    await _settle();
    expect(room.remoteParticipants.keys, ['bob']);
  });
}
