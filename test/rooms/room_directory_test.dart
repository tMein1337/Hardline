// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/rooms/directory/explore_rooms_card.dart';
import 'package:hardline/features/rooms/directory/room_directory.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  group('helpers', () {
    test('server names are cleaned up or refused', () {
      expect(normalizeServerName(' Matrix.org '), 'matrix.org');
      expect(normalizeServerName('https://matrix.org/'), 'matrix.org');
      expect(normalizeServerName('example.org:8448'), 'example.org:8448');
      expect(normalizeServerName('localhost'), 'localhost');
      expect(normalizeServerName(''), isNull);
      expect(normalizeServerName('not a server'), isNull);
      expect(normalizeServerName('matrix'), isNull);
      expect(normalizeServerName('matrix.org/path'), isNull);
    });

    test('server of an id', () {
      expect(serverOf('@me:example.org'), 'example.org');
      expect(serverOf('#room:example.org:8448'), 'example.org:8448');
      expect(serverOf('#room'), isNull);
      expect(serverOf(null), isNull);
    });

    test('members and counts', () {
      expect(memberLabel(1), '1 member');
      expect(memberLabel(0), '0 members');
      expect(memberLabel(1234567), '1,234,567 members');
      expect(groupDigits(999), '999');
    });

    test('a room without a name shows its address, then its id', () {
      expect(
        directoryName(
          FakeMatrixClient.published('!a:x.org', alias: '#a:x.org'),
        ),
        '#a:x.org',
      );
      expect(directoryName(FakeMatrixClient.published('!a:x.org')), '!a:x.org');
    });

    test('the kind filter is sent and checked again locally', () {
      expect(directoryFilter('', DirectoryKind.all), isNull);
      expect(
        directoryFilter(' hi ', DirectoryKind.all)!.genericSearchTerm,
        'hi',
      );
      expect(directoryFilter('', DirectoryKind.spaces)!.roomTypes, ['m.space']);
      expect(directoryFilter('', DirectoryKind.rooms)!.roomTypes, [null]);

      final space = FakeMatrixClient.published('!s:x.org', space: true);
      final room = FakeMatrixClient.published('!r:x.org');
      expect(DirectoryKind.rooms.accepts(space), isFalse);
      expect(DirectoryKind.rooms.accepts(room), isTrue);
      expect(DirectoryKind.spaces.accepts(space), isTrue);
      expect(DirectoryKind.spaces.accepts(room), isFalse);
    });

    test('a refusal from another server is explained', () {
      final forbidden = FakeMatrixClient.forbidden();
      expect(
        describeDirectoryError(forbidden, ownServer: false),
        contains('does not share'),
      );
      expect(
        describeDirectoryError(Exception('offline'), ownServer: true),
        contains('your homeserver'),
      );
    });
  });

  group('the card', () {
    late FakeMatrixClient client;
    late ProviderContainer container;

    setUp(() {
      client = FakeMatrixClient();
      client.publicRooms[null] = [
        FakeMatrixClient.published(
          '!lobby:example.org',
          name: 'Lobby',
          alias: '#lobby:example.org',
          members: 1234,
          topic: 'Say hello',
        ),
        FakeMatrixClient.published(
          '!games:example.org',
          name: 'Games',
          space: true,
          members: 40,
        ),
        FakeMatrixClient.published(
          '!club:example.org',
          name: 'Club',
          joinRule: 'knock',
        ),
      ];
      client.publicRooms['matrix.org'] = [
        FakeMatrixClient.published('!hq:matrix.org', name: 'Matrix HQ'),
      ];
    });

    Future<void> pump(
      WidgetTester tester, {
      DirectoryKind kind = DirectoryKind.all,
      Map<String, Object> prefs = const {},
    }) async {
      tester.view.physicalSize = const Size(1300, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(prefs);
      final store = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(store),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    key: const Key('open'),
                    onPressed: () => showExploreRoomsCard(context, kind: kind),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('explore_input')), text);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    Finder row(String id) => find.byKey(Key('explore_room_$id'));

    testWidgets('lists the own server and searches it', (tester) async {
      await pump(tester);
      expect(row('!lobby:example.org'), findsOneWidget);
      expect(row('!games:example.org'), findsOneWidget);
      expect(find.text('1,234 members · Say hello'), findsOneWidget);
      expect(find.text('Ask to join'), findsOneWidget);
      expect(find.text('Join space'), findsOneWidget);
      expect(find.text('About 3 public rooms on example.org'), findsOneWidget);

      await type(tester, 'lob');
      expect(client.calls.last, 'publicRooms server= since= term=lob');
      expect(row('!lobby:example.org'), findsOneWidget);
      expect(row('!games:example.org'), findsNothing);
    });

    testWidgets('spaces only', (tester) async {
      await pump(tester, kind: DirectoryKind.spaces);
      expect(row('!games:example.org'), findsOneWidget);
      expect(row('!lobby:example.org'), findsNothing);

      await tester.tap(find.byKey(const Key('explore_kind_rooms')));
      await tester.pumpAndSettle();
      expect(row('!games:example.org'), findsNothing);
      expect(row('!lobby:example.org'), findsOneWidget);
    });

    testWidgets('pages in more as the list scrolls', (tester) async {
      client.publicRooms[null] = [
        for (var i = 0; i < 40; i++)
          FakeMatrixClient.published('!r$i:example.org', name: 'Room $i'),
      ];
      client.publicRoomsPageSize = 15;
      await pump(tester);
      expect(row('!r0:example.org'), findsOneWidget);
      await tester.drag(
        find.byKey(const Key('explore_results')),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const Key('explore_results')),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(row('!r39:example.org'), findsOneWidget);
      expect(client.calls.where((c) => c.startsWith('publicRooms')).toList(), [
        'publicRooms server= since= term=',
        'publicRooms server= since=15 term=',
        'publicRooms server= since=30 term=',
      ]);
    });

    testWidgets('another server is added, remembered and browsed', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('explore_add_server')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('explore_server_input')),
        'https://Matrix.org/',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(client.calls.last, 'publicRooms server=matrix.org since= term=');
      expect(row('!hq:matrix.org'), findsOneWidget);
      expect(row('!lobby:example.org'), findsNothing);
      expect(container.read(directoryServersProvider), ['matrix.org']);
      expect(
        container.read(prefsProvider).getString(DirectoryServers.key),
        contains('matrix.org'),
      );

      // Joining from there asks that server too.
      await tester.tap(find.byKey(const Key('explore_join_!hq:matrix.org')));
      await tester.pump();
      expect(client.calls.last, 'join !hq:matrix.org via=matrix.org');
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('explore_card')), findsNothing);
      expect(
        container.read(selectedRoomIdsProvider).values,
        contains('!hq:matrix.org'),
      );
    });

    testWidgets('a refusing server says so and offers to try again', (
      tester,
    ) async {
      client.refuse['publicRooms'] = FakeMatrixClient.forbidden();
      await pump(
        tester,
        prefs: {DirectoryServers.key: '{"servers":["closed.org"]}'},
      );
      await tester.tap(find.byKey(const Key('explore_server_closed.org')));
      await tester.pumpAndSettle();
      expect(find.textContaining('does not share'), findsOneWidget);

      client.refuse.remove('publicRooms');
      await tester.tap(find.byKey(const Key('explore_server_own')));
      await tester.pumpAndSettle();
      expect(row('!lobby:example.org'), findsOneWidget);
    });

    testWidgets('a knock-only room is asked, not joined', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const Key('explore_join_!club:example.org')));
      await tester.pumpAndSettle();
      expect(client.calls.last, 'knock !club:example.org via=example.org');
      expect(find.text('Asked to join'), findsOneWidget);
    });

    testWidgets('a joined room opens instead', (tester) async {
      client.addRoom('!lobby:example.org', name: 'Lobby');
      await pump(tester);
      await tester.tap(
        find.byKey(const Key('explore_join_!lobby:example.org')),
      );
      await tester.pumpAndSettle();
      expect(client.calls.where((c) => c.startsWith('join')), isEmpty);
      expect(find.byKey(const Key('explore_card')), findsNothing);
    });

    testWidgets('an address can be joined directly', (tester) async {
      await pump(tester);
      await type(tester, '#secret:other.org');
      await tester.tap(find.byKey(const Key('explore_join_address')));
      await tester.pump();
      expect(client.calls.last, 'join #secret:other.org via=other.org');
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('explore_card')), findsNothing);
    });

    testWidgets('an address joined among spaces opens as a space', (
      tester,
    ) async {
      await pump(tester, kind: DirectoryKind.spaces);
      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const Key('explore_card'))),
      );
      await type(tester, '!far:other.org');
      await tester.tap(find.byKey(const Key('explore_join_address')));
      // Sync never brings it: the wait for it runs out.
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('explore_card')), findsNothing);
      expect(container.read(selectedSpaceIdProvider), '!far:other.org');
    });

    testWidgets('a late address opens as what the server says it is', (
      tester,
    ) async {
      client.unsyncedCreate['!chat:other.org'] = {};
      client.unsyncedCreate['!far:other.org'] = {'type': 'm.space'};
      Future<String> join(String id, DirectoryKind kind) async {
        await pump(tester, kind: kind);
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('explore_card'))),
        );
        await type(tester, id);
        await tester.tap(find.byKey(const Key('explore_join_address')));
        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('explore_card')), findsNothing);
        return container.read(selectedSpaceIdProvider);
      }

      expect(
        await join('!chat:other.org', DirectoryKind.spaces),
        isNot('!chat:other.org'),
      );
      expect(
        await join('!far:other.org', DirectoryKind.rooms),
        '!far:other.org',
      );
    });

    testWidgets('a refused join is explained on the row', (tester) async {
      client.refuse['join'] = FakeMatrixClient.forbidden();
      await pump(tester);
      await tester.tap(
        find.byKey(const Key('explore_join_!lobby:example.org')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('You cannot join this one'), findsOneWidget);
      expect(find.byKey(const Key('explore_card')), findsOneWidget);
    });
  });
}
