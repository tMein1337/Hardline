// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/matrix/hero_loader.dart';
import 'package:hardline/core/matrix/room_buckets.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/rooms/room_admin.dart';
import 'package:hardline/features/rooms/room_list_item.dart';
import 'package:hardline/features/rooms/room_members.dart';
import 'package:hardline/features/search/search_engine.dart';
import 'package:hardline/features/search/search_query.dart';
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

  test('a named group shows who is in it, not the heroes from before', () {
    final group = room(_group);
    group.summary.mHeroes = [_alice, _bob];
    client.state(_group, EventTypes.RoomName, {'name': 'Raid night'});
    client.member(_group, _alice, membership: Membership.leave);
    client.member(_group, _cleo, displayName: 'Cleo');
    expect(groupFaces(group).map((face) => face.userId), [_bob, _cleo]);
    // Nor once the name is taken away again.
    client.state(_group, EventTypes.RoomName, {});
    expect(group.shownName(), 'Bob, Cleo');
  });

  test('the members are loaded again when their number changes', () async {
    final group = room(_group);
    client.state(_group, EventTypes.RoomName, {'name': 'Raid night'});
    group.summary
      ..mJoinedMemberCount = 3
      ..mInvitedMemberCount = 1;
    final loader = HeroLoader(client, retryAfter: Duration.zero);
    addTearDown(loader.dispose);
    int asked() => client.calls.where((c) => c.startsWith('members')).length;

    loader.ensureLoaded([group]);
    await pumpEventQueue();
    loader.ensureLoaded([group]);
    await pumpEventQueue();
    expect(asked(), 1);

    group.summary.mJoinedMemberCount = 5;
    loader.ensureLoaded([group]);
    await pumpEventQueue();
    expect(asked(), 2);

    // Back to a number there was before, with other people.
    group.summary.mJoinedMemberCount = 3;
    loader.ensureLoaded([group]);
    await pumpEventQueue();
    expect(asked(), 3);

    // One came and one went in the same sync.
    client.stateEvent(
      group,
      MatrixEvent(
        type: EventTypes.RoomMember,
        content: {'membership': 'leave'},
        senderId: _alice,
        stateKey: _alice,
        eventId: r'$left',
        originServerTs: DateTime(2026),
      ),
    );
    await pumpEventQueue();
    client.refuse['members'] = Exception('offline');
    loader.ensureLoaded([group]);
    await pumpEventQueue();
    expect(asked(), 4);

    // It failed, so it is tried again.
    client.refuse.clear();
    loader.ensureLoaded([group]);
    await pumpEventQueue();
    expect(asked(), 5);
    loader.ensureLoaded([group]);
    await pumpEventQueue();
    expect(asked(), 5);
  });

  test('it is not called by one member while the others are not loaded', () {
    final group = client.addRoom('!new:example.org');
    client.state(group.id, kGroupChatType, {...kGroupChatContent});
    group.summary
      ..mHeroes = [_alice, _bob]
      ..mJoinedMemberCount = 3
      ..mInvitedMemberCount = 0;
    client.member(group.id, _alice, displayName: 'Alice');
    expect(group.shownName(), 'Alice, Bob');
  });

  test('its version is not upgraded: the marker would stay behind', () {
    client.addRoom(
      '!own:example.org',
      creator: client.me,
      levels: {client.me: 100},
    );
    final container = ProviderContainer(
      overrides: [clientProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    bool canUpgrade() => container
        .refresh(roomAdminInfoProvider('!own:example.org'))!
        .canUpgrade;
    expect(canUpgrade(), isTrue);
    client.state('!own:example.org', kGroupChatType, {...kGroupChatContent});
    expect(canUpgrade(), isFalse);
  });

  test('search finds a group by name among the DMs, not the rooms', () {
    client.state(_group, EventTypes.RoomName, {'name': 'Lobby raid'});
    List<String> found(SearchScope scope) => [
      for (final result in searchJumpTargets(
        client,
        const SearchQuery(text: 'lobby'),
        scope,
      ).rooms)
        result.room.id,
    ];
    expect(found(SearchScope.dms), [_group]);
    expect(found(SearchScope.rooms), [_room]);
    expect(found(SearchScope.everywhere), unorderedEquals([_group, _room]));
  });

  test('a person typed among the DMs is the direct chat, not a group', () {
    SearchOutcome found(String text) =>
        searchJumpTargets(client, SearchQuery(text: text), SearchScope.dms);
    client.member(_room, _bob, displayName: 'Bob');
    expect(found('bob').people.single.directRoomId, _dm);
    expect(found('bob').rooms, isEmpty);
    final everywhere = searchJumpTargets(
      client,
      const SearchQuery(text: 'bob'),
      SearchScope.everywhere,
    );
    expect(everywhere.rooms, isEmpty);
    expect(everywhere.people.single.directRoomId, _dm);
    // No direct chat with Alice: the group with her is what there is.
    // The same when somebody else with a direct chat matches as well.
    expect(found('example').people.single.directRoomId, _dm);
    expect(found('alice').people, isEmpty);
    expect(found('alice').rooms.single.room.id, _group);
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
