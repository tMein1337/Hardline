// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_prefs_controller.dart';
import 'package:hardline/features/activity/activity_providers.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _alice = '@alice:example.org';
const _bob = '@bob:example.org';
const _gone = '@gone:example.org';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    client = FakeMatrixClient();
    container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
  });

  void member(String roomId, String userId, {String? name, String? avatar}) =>
      client.state(
        roomId,
        EventTypes.RoomMember,
        {'membership': 'join', 'displayname': ?name, 'avatar_url': ?avatar},
        stateKey: userId,
        sender: userId,
      );

  // It is now one pass over the rooms rather than two per followed person;
  // what it finds has to stay the same.
  test(
    'names and pictures come from whichever room knows the person',
    () async {
      client.addRoom('!a:x', name: 'A');
      client.addRoom('!b:x', name: 'B');
      member('!a:x', _alice, name: 'Alice');
      member('!a:x', _bob, name: 'Bob');
      // Alice has a picture only in the second room: the first room names her,
      // the second supplies the picture.
      member('!b:x', _alice, name: 'Alice B', avatar: 'mxc://x/alice');

      final follows = container.read(activityPrefsProvider.notifier);
      await follows.follow(_bob);
      await follows.follow(_alice);
      await follows.follow(_gone);

      final rows = container.read(followingProvider).items;

      // Sorted by name, and the bare id of somebody nobody knows sorts first.
      expect(rows.map((row) => row.userId), [_gone, _alice, _bob]);
      expect(rows[1].displayName, 'Alice');
      expect(rows[1].avatarMxc, 'mxc://x/alice');
      expect(rows[2].displayName, 'Bob');
      expect(rows[2].avatarMxc, isNull);
      // In no room any more: the id is the only honest name.
      expect(rows[0].displayName, _gone);
      expect(rows[0].avatarMxc, isNull);
    },
  );
}
