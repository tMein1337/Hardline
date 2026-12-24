// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/matrix/room_buckets.dart';
import 'package:hardline/features/rooms/room_list_item.dart';
import 'package:hardline/features/rooms/room_members.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _group = '!group:example.org';
const _room = '!room:example.org';
const _dm = '!dm:example.org';
const _alice = '@alice:example.org';
const _bob = '@bob:example.org';
const _cleo = '@cleo:example.org';

void main() {
  late FakeMatrixClient client;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_group);
    client.state(_group, kGroupChatType, {...kGroupChatContent});
    client.member(_group, _alice, displayName: 'Alice');
    client.member(
      _group,
      _bob,
      displayName: 'Bob',
      membership: Membership.invite,
    );
    client.addRoom(_room, name: 'Lobby', members: [_alice, _bob, _cleo]);
    client.addRoom(_dm, members: [_bob]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _bob: [_dm],
      },
    );
  });

  Room room(String id) => client.getRoomById(id)!;

  test('only the marker makes a room a group chat', () {
    expect(isGroupChat(room(_group)), isTrue);
    expect(isGroupChat(room(_room)), isFalse);
    expect(isGroupChat(room(_dm)), isFalse);
    // A redacted marker has no content left.
    client.state(_group, kGroupChatType, {});
    expect(isGroupChat(room(_group)), isFalse);
  });

  test('a group chat is listed with the direct chats', () {
    expect(
      directRooms(client).map((room) => room.id),
      unorderedEquals([_group, _dm]),
    );
    expect(otherRooms(client).map((room) => room.id), [_room]);
  });

  test('writing to a member never lands in the group', () {
    expect(client.getDirectChatFromUserId(_alice), isNull);
    expect(client.getDirectChatFromUserId(_bob), _dm);
  });

  test('without a name it is called by its members', () {
    expect(room(_group).shownName(), 'Alice, Bob');
    client.state(_group, EventTypes.RoomName, {'name': 'Raid night'});
    expect(room(_group).shownName(), 'Raid night');
  });

  test('its row has two faces and counts the invited too', () {
    final item = RoomListItem.from(room(_group));
    expect(item.isDirect, isTrue);
    expect(item.isGroup, isTrue);
    expect(item.faces.map((face) => face.userId), [_alice, _bob]);
    expect(item.groupMembers, 3);

    final direct = RoomListItem.from(room(_dm));
    expect(direct.isGroup, isFalse);
    expect(direct.faces, isEmpty);
    expect(direct.groupMembers, isNull);
  });

  test('people to write to start with the direct chats', () {
    List<String> found(String query) => [
      for (final person in peopleToMessage(client, query: query)) person.userId,
    ];
    expect(found(''), [_bob, _alice, _cleo]);
    expect(found('@AL'), [_alice]);
    expect(found('nobody'), isEmpty);
  });
}
