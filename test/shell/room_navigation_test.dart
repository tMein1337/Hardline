// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/hotkeys/hotkey.dart';
import 'package:hardline/features/hotkeys/hotkey_keys.dart';
import 'package:hardline/features/rooms/room_list_item.dart';
import 'package:hardline/features/rooms/room_tags.dart';
import 'package:hardline/features/search/search_engine.dart';
import 'package:hardline/features/search/search_prefs.dart';
import 'package:hardline/features/shell/recent_rooms.dart';
import 'package:hardline/features/shell/room_navigation.dart';
import 'package:hardline/features/voice/voice_joinability.dart';

RoomListItem _room(
  String id, {
  int unread = 0,
  bool markedUnread = false,
  RoomPlacement placement = RoomPlacement.normal,
}) => RoomListItem(
  id: id,
  name: id,
  avatarMxc: null,
  isDirect: false,
  directUserId: null,
  isEncrypted: false,
  notificationCount: unread,
  highlightCount: 0,
  voiceJoinability: VoiceJoinability.forbidden,
  placement: placement,
  markedUnread: markedUnread,
);

void main() {
  group('stepRoom', () {
    const order = ['a', 'b', 'c'];

    test('moves one place and stops at either end', () {
      expect(stepRoom(order, 'b', 1), 'c');
      expect(stepRoom(order, 'b', -1), 'a');
      expect(stepRoom(order, 'c', 1), isNull);
      expect(stepRoom(order, 'a', -1), isNull);
    });

    test('with nothing open, down is the first room and up the last', () {
      expect(stepRoom(order, null, 1), 'a');
      expect(stepRoom(order, null, -1), 'c');
      expect(stepRoom(order, 'elsewhere', 1), 'a');
      expect(stepRoom(const [], null, 1), isNull);
    });
  });

  test('drawnOrder puts favourites first and low priority last', () {
    final order = drawnOrder([
      _room('low', placement: RoomPlacement.lowPriority),
      _room('plain'),
      _room('fav', placement: RoomPlacement.favourite),
    ]);
    expect([for (final r in order) r.id], ['fav', 'plain', 'low']);
  });

  group('nextUnread', () {
    final lists = <SpaceRooms>[
      (spaceId: 'home', rooms: [_room('h1'), _room('h2', unread: 2)]),
      (
        spaceId: 'games',
        rooms: [
          _room('g1', unread: 1),
          _room('g2'),
          _room('g3', markedUnread: true),
        ],
      ),
      (spaceId: 'work', rooms: [_room('w1'), _room('h2', unread: 2)]),
    ];

    test('looks below the open room first, then in the next entries', () {
      expect(nextUnread(lists, 'games', 'g1', 1), (
        spaceId: 'games',
        roomId: 'g3',
      ));
      // After the last entry it goes round to the first.
      expect(nextUnread(lists, 'games', 'g3', 1), (
        spaceId: 'work',
        roomId: 'h2',
      ));
      expect(nextUnread(lists, 'work', 'h2', 1), (
        spaceId: 'games',
        roomId: 'g1',
      ));
    });

    test('goes up the same way', () {
      expect(nextUnread(lists, 'games', 'g3', -1), (
        spaceId: 'games',
        roomId: 'g1',
      ));
      expect(nextUnread(lists, 'games', 'g1', -1), (
        spaceId: 'home',
        roomId: 'h2',
      ));
    });

    test('never answers the open room, wherever else it is filed', () {
      final one = <SpaceRooms>[
        (spaceId: 'home', rooms: [_room('x', unread: 1)]),
        (spaceId: 'work', rooms: [_room('x', unread: 1)]),
      ];
      expect(nextUnread(one, 'home', 'x', 1), isNull);
      expect(nextUnread(one, 'home', null, 1), (spaceId: 'home', roomId: 'x'));
    });

    test('is null when nothing is unread', () {
      expect(
        nextUnread(
          [
            (spaceId: 'home', rooms: [_room('a'), _room('b')]),
          ],
          'home',
          'a',
          1,
        ),
        isNull,
      );
    });
  });

  test('RecentRooms keeps the newest first, each room once', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final recent = container.read(recentRoomsProvider.notifier);
    recent
      ..visit('a')
      ..visit('b')
      ..visit('a');
    expect(container.read(recentRoomsProvider), ['a', 'b']);
    for (var i = 0; i < kRecentRoomsMax + 5; i++) {
      recent.visit('r$i');
    }
    expect(container.read(recentRoomsProvider), hasLength(kRecentRoomsMax));
  });

  test('rankedByMatch: prefix, then word start, then recency', () {
    final ranked = rankedByMatch(
      ['Old games', 'Gaming night', 'Board games', 'The game room'],
      'gam',
      ['Board games', 'The game room'],
      nameOf: (s) => s,
      roomOf: (s) => s,
    );
    expect(ranked, [
      'Gaming night',
      'Board games',
      'The game room',
      'Old games',
    ]);
  });

  group('in-app chords', () {
    KeyDownEvent down(LogicalKeyboardKey key) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.keyA,
      logicalKey: key,
      timeStamp: Duration.zero,
    );
    final defaults = {
      for (final action in AppHotkey.values) action: action.defaultChord,
    };

    test('Alt+arrows walk the rooms, with Shift the unread ones', () {
      final alt = {LogicalKeyboardKey.altLeft};
      final altShift = {
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.shiftLeft,
      };
      expect(
        appHotkeyFor(down(LogicalKeyboardKey.arrowDown), defaults, alt),
        AppHotkey.nextRoom,
      );
      expect(
        appHotkeyFor(down(LogicalKeyboardKey.arrowUp), defaults, alt),
        AppHotkey.previousRoom,
      );
      expect(
        appHotkeyFor(down(LogicalKeyboardKey.arrowDown), defaults, altShift),
        AppHotkey.nextUnread,
      );
      expect(
        appHotkeyFor(down(LogicalKeyboardKey.arrowUp), defaults, altShift),
        AppHotkey.previousUnread,
      );
      expect(
        appHotkeyFor(down(LogicalKeyboardKey.arrowDown), defaults, {}),
        isNull,
      );
    });

    test('Ctrl+/ opens the overview', () {
      expect(
        appHotkeyFor(down(LogicalKeyboardKey.slash), defaults, {
          LogicalKeyboardKey.controlLeft,
        }),
        AppHotkey.shortcuts,
      );
    });

    test('the defaults are all different', () {
      expect(defaults.values.toSet(), hasLength(AppHotkey.values.length));
    });

    test('arrows and slash only count for in-app chords', () {
      expect(virtualKeyFor(LogicalKeyboardKey.arrowUp), isNull);
      expect(appVirtualKeyFor(LogicalKeyboardKey.arrowUp), kVkUp);
      expect(appVirtualKeyFor(LogicalKeyboardKey.slash), kVkSlash);
      expect(
        hotkeyLabel(
          const Hotkey(
            modifiers: HotkeyModifier.alt | HotkeyModifier.shift,
            key: kVkDown,
          ),
        ),
        'Alt + Shift + ↓',
      );
    });
  });
}
