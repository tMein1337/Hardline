// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/rooms/room_list_item.dart';
import 'package:hardline/features/rooms/room_tags.dart';
import 'package:hardline/features/voice/voice_joinability.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';

RoomListItem _item(
  String id, {
  RoomPlacement placement = RoomPlacement.normal,
  bool markedUnread = false,
}) => RoomListItem(
  id: id,
  name: id,
  avatarMxc: null,
  isDirect: false,
  directUserId: null,
  isEncrypted: false,
  notificationCount: 0,
  highlightCount: 0,
  voiceJoinability: VoiceJoinability.forbidden,
  placement: placement,
  markedUnread: markedUnread,
);

void main() {
  group('sections', () {
    test('favourites first, low priority last, order kept within', () {
      final sections = RoomSections.of([
        _item('a'),
        _item('b', placement: RoomPlacement.lowPriority),
        _item('c', placement: RoomPlacement.favourite),
        _item('d'),
        _item('e', placement: RoomPlacement.favourite),
      ]);
      expect(
        sections
            .entries(roomsTitle: 'Rooms')
            .map((e) => e is RoomListItem ? e.id : e),
        ['Favourites', 'c', 'e', 'Rooms', 'a', 'd', 'Low priority', 'b'],
      );
      expect(sections.isSplit, isTrue);
    });

    test('a list without tags is drawn as before', () {
      final sections = RoomSections.of([_item('a'), _item('b')]);
      expect(sections.isSplit, isFalse);
      expect(sections.entries().map((e) => (e as RoomListItem).id), ['a', 'b']);
    });

    test('an empty section has no heading', () {
      final sections = RoomSections.of([
        _item('a', placement: RoomPlacement.favourite),
      ]);
      expect(sections.entries(roomsTitle: 'Rooms').first, 'Favourites');
      expect(sections.entries(roomsTitle: 'Rooms'), hasLength(2));
    });

    test('marked unread counts as unread', () {
      expect(_item('a', markedUnread: true).hasUnread, isTrue);
      expect(_item('a'), isNot(_item('a', markedUnread: true)));
      expect(_item('a'), isNot(_item('a', placement: RoomPlacement.favourite)));
    });
  });

  group('on the account', () {
    late FakeMatrixClient client;
    late Room room;

    setUp(() {
      client = FakeMatrixClient();
      room = client.addRoom(_room, name: 'Room');
    });

    test('favourite and low priority exclude each other', () async {
      await setRoomPlacement(room, RoomPlacement.lowPriority);
      expect(placementOf(room), RoomPlacement.lowPriority);

      await setRoomPlacement(room, RoomPlacement.favourite);
      expect(room.isFavourite, isTrue);
      expect(room.isLowPriority, isFalse);

      await setRoomPlacement(room, RoomPlacement.normal);
      expect(placementOf(room), RoomPlacement.normal);

      expect(client.calls, [
        'tag $_room m.lowpriority',
        'tag $_room m.favourite',
        'untag $_room m.lowpriority',
        'untag $_room m.favourite',
      ]);
    });

    test('setting what is already set sends nothing', () async {
      await setRoomPlacement(room, RoomPlacement.normal);
      expect(client.calls, isEmpty);
    });

    test('a list item carries the placement', () async {
      await setRoomPlacement(room, RoomPlacement.favourite);
      expect(RoomListItem.from(room).placement, RoomPlacement.favourite);
    });

    test('mark as read clears a manual unread flag', () async {
      room.roomAccountData['m.marked_unread'] = BasicEvent(
        type: 'm.marked_unread',
        content: {'unread': true},
      );
      expect(RoomListItem.from(room).markedUnread, isTrue);

      await markRoomRead(room);
      expect(room.markedUnread, isFalse);
      expect(client.calls, ['account-data $_room m.marked_unread false']);
    });
  });
}
