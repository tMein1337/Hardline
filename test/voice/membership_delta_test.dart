// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/call_encryption_manager.dart';
import 'package:hardline/features/voice/matrix_rtc_membership.dart';

MatrixRtcMembership _membership({
  String membershipId = 'session-1',
  int createdTs = 1000,
}) => MatrixRtcMembership(
  userId: '@bob:example.org',
  deviceId: 'BOBDEVICE',
  membershipId: membershipId,
  application: kCallApplication,
  createdTs: DateTime.fromMillisecondsSinceEpoch(createdTs),
  expires: kDefaultMembershipLifetime,
  focusPreferred: const [],
  intent: 'audio',
);

final _joined = DateTime.fromMillisecondsSinceEpoch(1000000);

void main() {
  const bob = '@bob:example.org:BOBDEVICE';
  const carol = '@carol:example.org:CAROLDEVICE';

  test('a heartbeat is not a new session', () {
    expect(memberSession(_membership()), memberSession(_membership()));
  });

  test('a rejoin is a new session, by membership id or by created_ts', () {
    final before = memberSession(_membership());
    expect(
      memberSession(_membership(membershipId: 'session-2')),
      isNot(before),
    );
    expect(memberSession(_membership(createdTs: 2000)), isNot(before));
  });

  test('muting or a heartbeat keeps the session of a device', () {
    MatrixRtcMembership at(Duration into, {bool muted = false}) =>
        MatrixRtcMembership.fromContent(
          userId: '@bob:example.org',
          content: {
            'application': kCallApplication,
            'device_id': 'BOBDEVICE',
            'membershipID': bob,
            ...membershipTimes(since: _joined, now: _joined.add(into)),
            kMutedKey: muted,
          },
        )!;

    final first = at(Duration.zero);
    final later = at(const Duration(hours: 3), muted: true);
    expect(memberSessions([later]), memberSessions([first]));
    expect(memberSessions([first]).keys, [bob]);
    expect(later, isNot(first));
    expect(first.expiresAt, _joined.add(kDefaultMembershipLifetime));
    expect(
      later.expiresAt,
      _joined.add(const Duration(hours: 3) + kDefaultMembershipLifetime),
    );
  });

  test('a member already sent this session gets nothing new', () {
    final delta = membershipDelta(
      current: {bob: 's1'},
      sentTo: {bob: 's1'},
      mayHold: {bob},
    );
    expect(delta.departed, isEmpty);
    expect(delta.arrived, isEmpty);
  });

  // The withdrawal and the publish of a rejoin land inside one settle window,
  // so the member id never leaves the list. Its new key provider still has to
  // be sent our key.
  test('a device back in a new session is sent the key again', () {
    final delta = membershipDelta(
      current: {bob: 's2'},
      sentTo: {bob: 's1'},
      mayHold: {bob},
    );
    expect(delta.departed, isEmpty);
    expect(delta.arrived, {bob});
  });

  test('a member whose send failed is tried again', () {
    final delta = membershipDelta(
      current: {bob: 's1'},
      sentTo: const {},
      mayHold: {bob},
    );
    expect(delta.arrived, {bob});
  });

  // A failed send may still have been delivered; leaving with the key must
  // replace it either way.
  test('a member the key may have reached rotates it on leaving', () {
    final delta = membershipDelta(
      current: {carol: 's1'},
      sentTo: {carol: 's1'},
      mayHold: {bob, carol},
    );
    expect(delta.departed, {bob});
    expect(delta.arrived, isEmpty);
  });
}
