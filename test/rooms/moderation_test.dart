// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/people/person_cards.dart';
import 'package:hardline/features/rooms/space_moderation.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _kai = '@kai:example.org';
const _general = '!general:example.org';
const _news = '!news:example.org';
const _voice = '!voice:example.org';
const _studio = '!studio:example.org';
const _sub = '!sub:example.org';

void main() {
  late FakeMatrixClient client;

  setUp(() => client = FakeMatrixClient(me: _me));

  Room room(
    String id,
    String name, {
    int own = 100,
    int kai = 0,
    bool space = false,
    Map<String, int> events = const {},
    List<String> members = const [_kai],
  }) => client.addRoom(
    id,
    name: name,
    space: space,
    levels: {_me: own, if (kai != 0) _kai: kai},
    events: events,
    members: members,
  );

  Iterable<String> expelled() =>
      client.calls.where((c) => c.startsWith('kick') || c.startsWith('ban'));

  group('in a space', () {
    setUp(() {
      room(_studio, 'Studio', space: true);
      room(_general, 'general');
      room(_news, 'news');
      client.child(_studio, _general);
      client.child(_studio, _news);
    });

    test('the space comes before its rooms', () async {
      final result = await expelFromSpace(
        client.getRoomById(_studio)!,
        _kai,
        Expulsion.remove,
        reason: 'spam',
      );
      expect(expelled(), [
        'kick $_studio $_kai because spam',
        'kick $_general $_kai because spam',
        'kick $_news $_kai because spam',
      ]);
      expect(result.changed, 3);
      expect(result.leftOut, isEmpty);
      expect(result.notJoined, 0);
    });

    test('spaces inside each other are each done once', () async {
      room(_sub, 'Voice rooms', space: true);
      room(_voice, 'Lounge');
      client
        ..child(_studio, _sub)
        ..child(_sub, _voice)
        ..child(_sub, _studio);
      await expelFromSpace(client.getRoomById(_studio)!, _kai, Expulsion.ban);
      expect(expelled(), [
        for (final id in [_studio, _sub, _general, _news, _voice])
          'ban $id $_kai',
      ]);
    });

    test('a removal passes over rooms they left unnoticed', () async {
      client.memberAnswers['$_news $_kai'] = Membership.leave;
      final result = await expelFromSpace(
        client.getRoomById(_studio)!,
        _kai,
        Expulsion.remove,
      );
      expect(expelled(), hasLength(2));
      expect(result.leftOut, isEmpty);
    });

    test('a ban covers rooms they have left', () async {
      client.member(_news, _kai, membership: Membership.leave);
      await expelFromSpace(client.getRoomById(_studio)!, _kai, Expulsion.ban);
      expect(expelled(), contains('ban $_news $_kai'));
    });

    test('rooms without the power, refused or not joined are named', () async {
      room(_voice, 'Lounge', own: 0);
      client
        ..child(_studio, _voice)
        ..child(_studio, '!elsewhere:example.org')
        ..refuseLines['kick $_news $_kai'] = FakeMatrixClient.forbidden();
      final result = await expelFromSpace(
        client.getRoomById(_studio)!,
        _kai,
        Expulsion.remove,
      );
      expect(result.changed, 2);
      expect(result.leftOut, ['news', 'Lounge']);
      expect(result.notJoined, 1);
    });

    test('somebody not loaded is asked about, and never passed over', () async {
      final unloaded = {
        '!there:example.org': Membership.join,
        '!never:example.org': MatrixException.fromJson({
          'errcode': 'M_NOT_FOUND',
          'error': 'Event not found.',
        }),
        '!broken:example.org': MatrixException.fromJson({
          'errcode': 'M_UNKNOWN',
          'error': 'Internal server error',
        }),
      };
      for (final MapEntry(key: id, value: answer) in unloaded.entries) {
        room(id, id.substring(1, id.indexOf(':')), members: []);
        client
          ..child(_studio, id)
          ..memberAnswers['$id $_kai'] = answer;
      }
      final result = await expelFromSpace(
        client.getRoomById(_studio)!,
        _kai,
        Expulsion.remove,
      );
      expect(expelled(), contains('kick !there:example.org $_kai'));
      expect(expelled(), hasLength(4));
      expect(result.leftOut, ['broken']);
    });

    test('somebody who came back unnoticed is not passed over', () async {
      client
        ..member(_news, _kai, membership: Membership.leave)
        ..memberAnswers['$_news $_kai'] = Membership.join;
      await expelFromSpace(
        client.getRoomById(_studio)!,
        _kai,
        Expulsion.remove,
      );
      expect(expelled(), contains('kick $_news $_kai'));
    });

    test(
      'direct and group chats filed in the space stay as they are',
      () async {
        client.state(_news, kGroupChatType, kGroupChatContent);
        await expelFromSpace(client.getRoomById(_studio)!, _kai, Expulsion.ban);
        expect(expelled(), ['ban $_studio $_kai', 'ban $_general $_kai']);
      },
    );

    test('power lost in the space itself counts as failed there', () async {
      client.state(_studio, EventTypes.RoomPowerLevels, {
        'users': {_me: 50, _kai: 50},
        'ban': 50,
      });
      final result = await expelFromSpace(
        client.getRoomById(_studio)!,
        _kai,
        Expulsion.ban,
      );
      expect(result.spaceFailed, isTrue);
      expect(result.changed, 2);
      expect(result.leftOut, isEmpty);
    });

    test('is offered only with the power in the space itself', () {
      final general = client.getRoomById(_general)!;
      expect(spaceToExpelFrom(general, _kai, Expulsion.ban)?.id, _studio);
      client.state(_studio, EventTypes.RoomPowerLevels, {
        'users': {_me: 50, _kai: 50},
        'ban': 50,
        'kick': 50,
      });
      expect(spaceToExpelFrom(general, _kai, Expulsion.ban), isNull);
    });

    test('the space on screen wins over the one directly around', () {
      room(_sub, 'Voice rooms', space: true);
      final lounge = room(_voice, 'Lounge');
      client
        ..child(_studio, _sub)
        ..child(_sub, _voice);
      expect(spaceToExpelFrom(lounge, _kai, Expulsion.ban)?.id, _sub);
      expect(
        spaceToExpelFrom(lounge, _kai, Expulsion.ban, preferred: _studio)?.id,
        _studio,
      );
    });
  });

  group('the menu', () {
    late ProviderContainer container;

    Future<void> open(
      WidgetTester tester, {
      String? roomId = _general,
      String userId = _kai,
    }) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      // Without a card from an earlier call on top.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showPersonMenu(
                      context,
                      PersonRef(
                        userId: userId,
                        displayName: 'Kai',
                        roomId: roomId,
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    final rows = find.byKey(const Key('moderation_rows'));
    final remove = find.byKey(const Key('moderate_remove'));
    final ban = find.byKey(const Key('moderate_ban'));
    final role = find.byKey(const Key('moderate_role'));
    final confirm = find.byKey(const Key('expel_confirm'));

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    /// Lets the notice at the end time out.
    Future<void> settle(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    }

    testWidgets('has nothing to moderate for a plain member', (tester) async {
      room(_general, 'general', own: 0);
      await open(tester);
      expect(rows, findsNothing);
    });

    testWidgets('has nothing on an equal, on yourself, or without a room', (
      tester,
    ) async {
      room(_general, 'general', kai: 100);
      await open(tester);
      expect(rows, findsNothing);
      await open(tester, userId: _me);
      expect(rows, findsNothing);
      await open(tester, roomId: null);
      expect(rows, findsNothing);
    });

    testWidgets('lets a moderator remove and ban, not change roles', (
      tester,
    ) async {
      // As homeservers set up a room.
      room(
        _general,
        'general',
        own: 50,
        events: {EventTypes.RoomPowerLevels: 100},
      );
      await open(tester);
      expect(find.text('In #general'), findsOneWidget);
      expect(remove, findsOneWidget);
      expect(ban, findsOneWidget);
      expect(role, findsNothing);
    });

    testWidgets('has nothing in a direct chat', (tester) async {
      room(_general, 'general');
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          _kai: [_general],
        },
      );
      await open(tester);
      expect(rows, findsNothing);
    });

    testWidgets('names a group chat without a #', (tester) async {
      room(_general, 'Friends');
      client.state(_general, kGroupChatType, kGroupChatContent);
      await open(tester);
      expect(find.text('In Friends'), findsOneWidget);
    });

    testWidgets('removes with a reason', (tester) async {
      room(_general, 'general');
      await open(tester);
      await tap(tester, remove);
      expect(find.byKey(const Key('expel_scope')), findsNothing);
      await tester.enterText(find.byKey(const Key('expel_reason')), ' spam ');
      await tap(tester, confirm);
      expect(expelled(), ['kick $_general $_kai because spam']);
      expect(find.text('Kai was removed.'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('does nothing when cancelled', (tester) async {
      room(_general, 'general');
      await open(tester);
      await tap(tester, ban);
      await tap(tester, find.text('Cancel'));
      expect(expelled(), isEmpty);
    });

    testWidgets('bans from the room alone unless told otherwise', (
      tester,
    ) async {
      room(_studio, 'Studio', space: true);
      room(_general, 'general');
      client.child(_studio, _general);
      await open(tester);
      await tap(tester, ban);
      expect(find.text('Only #general'), findsOneWidget);
      await tap(tester, confirm);
      expect(expelled(), ['ban $_general $_kai']);
      await settle(tester);
    });

    testWidgets('bans from the whole space and names what is left out', (
      tester,
    ) async {
      room(_studio, 'Studio', space: true);
      room(_general, 'general');
      room(_news, 'news', own: 0);
      client
        ..child(_studio, _general)
        ..child(_studio, _news);
      await open(tester);
      container.read(selectedSpaceIdProvider.notifier).select(_studio);
      await tap(tester, ban);
      await tap(tester, find.text('All of Studio'));
      await tap(tester, confirm);
      expect(expelled(), ['ban $_studio $_kai', 'ban $_general $_kai']);
      expect(
        find.text('Kai was banned from Studio. Left out: news.'),
        findsOneWidget,
      );
      await settle(tester);
    });

    testWidgets('says why the server refused', (tester) async {
      room(_general, 'general');
      client.refuse['ban'] = FakeMatrixClient.forbidden();
      await open(tester);
      await tap(tester, ban);
      await tap(tester, confirm);
      expect(find.textContaining('homeserver refused'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('does not call it done when the space itself refused', (
      tester,
    ) async {
      room(_studio, 'Studio', space: true);
      room(_general, 'general');
      client
        ..child(_studio, _general)
        ..refuseLines['ban $_studio $_kai'] = FakeMatrixClient.forbidden();
      await open(tester);
      await tap(tester, ban);
      await tap(tester, find.text('All of Studio'));
      await tap(tester, confirm);
      expect(
        find.textContaining('Failed in Studio itself, done in 1 of its rooms.'),
        findsOneWidget,
      );
      expect(find.textContaining('was banned from'), findsNothing);
      await settle(tester);
    });

    testWidgets('does not call it done when nothing was', (tester) async {
      room(_studio, 'Studio', space: true, members: []);
      room(_general, 'general');
      client
        ..child(_studio, _general)
        ..memberAnswers['$_studio $_kai'] = Membership.leave
        ..refuse['kick'] = FakeMatrixClient.forbidden();
      await open(tester);
      await tap(tester, remove);
      await tap(tester, find.text('All of Studio'));
      await tap(tester, confirm);
      expect(find.textContaining('was removed from'), findsNothing);
      expect(find.textContaining('homeserver refused'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('lists many rooms left out in a dialog', (tester) async {
      room(_studio, 'Studio', space: true);
      room(_general, 'general');
      client.child(_studio, _general);
      for (var i = 1; i <= 5; i++) {
        room('!r$i:example.org', 'r$i', own: 0);
        client.child(_studio, '!r$i:example.org');
      }
      client.child(_studio, '!elsewhere:example.org');
      await open(tester);
      await tap(tester, ban);
      await tap(tester, find.text('All of Studio'));
      await tap(tester, confirm);
      expect(
        find.text(
          'Kai was banned from Studio. '
          'Left out: r1, r2, r3 and 2 more, 1 room you are not in.',
        ),
        findsOneWidget,
      );
      await tap(tester, find.text('Show all'));
      expect(find.text('r1\nr2\nr3\nr4\nr5'), findsOneWidget);
      await tap(tester, find.text('Close'));
      await settle(tester);
    });

    testWidgets('lifts a ban at once', (tester) async {
      room(_general, 'general');
      client.member(_general, _kai, membership: Membership.ban);
      await open(tester);
      expect(remove, findsNothing);
      expect(ban, findsNothing);
      expect(role, findsNothing);
      await tap(tester, find.byKey(const Key('moderate_unban')));
      expect(client.calls, contains('unban $_general $_kai'));
      await settle(tester);
    });

    testWidgets('changes a role beside the menu', (tester) async {
      final general = room(_general, 'general');
      await open(tester);
      await tap(tester, role);
      expect(rows, findsOneWidget);
      await tap(tester, find.byKey(const Key('moderate_role_moderator')));
      expect(rows, findsNothing);
      expect(general.getPowerLevelByUserId(_kai).level, 50);
      expect(find.text('Kai is now a moderator.'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('asks before making somebody an equal', (tester) async {
      final general = room(_general, 'general');
      await open(tester);
      await tap(tester, role);
      await tap(tester, find.byKey(const Key('moderate_role_admin')));
      expect(general.getPowerLevelByUserId(_kai).level, 0);
      await tap(tester, find.byKey(const Key('confirm_action')));
      expect(general.getPowerLevelByUserId(_kai).level, 100);
      await settle(tester);
    });

    testWidgets('keeps the menu when the roles are dismissed', (tester) async {
      room(_general, 'general');
      await open(tester);
      await tap(tester, role);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('moderate_roles')), findsNothing);
      expect(rows, findsOneWidget);
    });
  });
}
