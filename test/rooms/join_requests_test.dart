// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/home/home_prefs.dart';
import 'package:hardline/features/home/home_view.dart';
import 'package:hardline/features/rooms/join_requests.dart';
import 'package:hardline/features/rooms/widgets/join_request_list.dart';
import 'package:hardline/features/rooms/widgets/room_manage_dialog.dart';
import 'package:hardline/features/rooms/widgets/room_members_section.dart';
import 'package:hardline/features/shell/selection_providers.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _kai = '@kai:example.org';
const _mara = '@mara:example.org';
const _space = '!studio:example.org';

void main() {
  late FakeMatrixClient client;
  late Room space;

  setUp(() {
    client = FakeMatrixClient(me: _me);
    space = client.addRoom(
      _space,
      name: 'Studio',
      space: true,
      levels: {_me: 100},
    );
    client.state(_space, EventTypes.RoomJoinRules, {'join_rule': 'knock'});
  });

  MatrixEvent member(
    String userId,
    Membership membership, {
    String? name,
    String? reason,
    int minute = 0,
    Membership? before,
  }) => MatrixEvent(
    type: EventTypes.RoomMember,
    content: {
      'membership': membership.name,
      'displayname': ?name,
      'reason': ?reason,
    },
    senderId: userId,
    stateKey: userId,
    eventId: '\$${membership.name}$userId$minute',
    originServerTs: DateTime(2026, 12, 1, 12, minute),
    unsigned: {
      if (before != null) 'prev_content': {'membership': before.name},
    },
  );

  void waiting(List<MatrixEvent> events) =>
      client.unloadedMembers[_space] = events;

  group('the log', () {
    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [clientProvider.overrideWithValue(client)],
      );
      addTearDown(c.dispose);
      c.listen(joinRequestsProvider, (_, _) {});
      return c;
    }

    List<String> asking(ProviderContainer c) => [
      for (final request in c.read(joinRequestsProvider).items)
        request.knock.userId,
    ];

    Iterable<String> asked() =>
        client.calls.where((call) => call.startsWith('members'));

    test('asks for those already waiting, longest waiting first', () async {
      waiting([
        member(_kai, Membership.knock, name: 'Kai', reason: ' Hi '),
        member(_mara, Membership.knock, minute: 5),
        member('@joined:example.org', Membership.join),
      ]);
      final c = container();
      await pumpEventQueue();

      expect(asking(c), [_kai, _mara]);
      final kai = c.read(joinRequestsProvider).items.first;
      expect((kai.roomName, kai.knock.name), ('Studio', 'Kai'));
      expect(kai.knock.reason, 'Hi');
      expect(c.read(joinRequestCountProvider(_space)), 2);
    });

    test('asks only where people can ask and be let in', () async {
      client.addRoom('!invited:example.org', levels: {_me: 100});
      client.addRoom('!member:example.org', powerLevels: {'invite': 50});
      client.state('!member:example.org', EventTypes.RoomJoinRules, {
        'join_rule': 'knock',
      });
      container();
      await pumpEventQueue();

      expect(asked(), ['members $_space']);
    });

    test('finds a join rule that is only in the store', () async {
      const other = '!old:example.org';
      client.addRoom(other, levels: {_me: 100});
      client.storedState(other, EventTypes.RoomJoinRules, {
        'join_rule': 'knock_restricted',
      });
      container();
      await pumpEventQueue();

      expect(asked(), contains('members $other'));
    });

    test('follows sync, and announces only what is new', () async {
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();

      // The first sync of a room is history.
      const joined = '!joined:example.org';
      final other = client.addRoom(joined, name: 'Other');
      client.stateEvent(other, member(_mara, Membership.knock));
      await pumpEventQueue();
      expect(asking(c), [_mara]);
      expect(arrived, isEmpty);

      client.stateEvent(space, member(_kai, Membership.knock, minute: 1));
      // The same person with another name is no second request.
      client.stateEvent(
        space,
        member(_kai, Membership.knock, name: 'Kai', minute: 2),
      );
      await pumpEventQueue();
      expect(arrived, [_kai]);

      client.stateEvent(space, member(_kai, Membership.invite));
      client.stateEvent(other, member(_mara, Membership.leave));
      await pumpEventQueue();
      expect(asking(c), isEmpty);
    });

    test('signing out starts over', () async {
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(asking(c), [_kai]);

      client.rooms.clear();
      client.onLoginStateChanged.add(LoginState.loggedOut);
      await pumpEventQueue();
      expect(c.read(joinRequestLogProvider), isEmpty);
    });

    test('an answer older than sync does not bring a request back', () async {
      waiting([member(_kai, Membership.knock)]);
      final gate = client.membersGate = Completer();
      final c = container();
      await pumpEventQueue();
      client.stateEvent(space, member(_kai, Membership.leave));
      client.stateEvent(space, member(_mara, Membership.knock));
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();

      expect(asking(c), [_mara]);
    });

    test('one that is loaded before its sync is still announced', () async {
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();
      expect(asking(c), [_kai]);
      expect(arrived, isEmpty);

      client.stateEvent(space, member(_kai, Membership.knock));
      client.stateEvent(space, member(_kai, Membership.knock));
      await pumpEventQueue();
      expect(arrived, [_kai]);

      // Left out of a gap in the timeline.
      waiting([
        member(_kai, Membership.knock),
        member(_mara, Membership.knock),
      ]);
      client.stateEvent(
        space,
        member('@other:example.org', Membership.join),
        limited: true,
      );
      await pumpEventQueue();
      expect(arrived, [_kai, _mara]);
    });

    test('a page of history changes nothing', () async {
      final c = container();
      await pumpEventQueue();
      client.onSync.add(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(
            join: {
              _space: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [member(_kai, Membership.knock)],
                ),
              ),
            },
          ),
        ),
      );
      await pumpEventQueue();
      expect(asking(c), isEmpty);
    });

    test('announces what a gap left out, and who asks again', () async {
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();

      // The end of Kai's first request was not seen here.
      final again = member(
        _kai,
        Membership.knock,
        minute: 5,
        before: Membership.leave,
      );
      final mara = member(_mara, Membership.knock, minute: 6);
      waiting([again, mara]);
      client.onSync.add(
        SyncUpdate(
          nextBatch: 's2',
          rooms: RoomsUpdate(
            join: {
              _space: JoinedRoomUpdate(
                state: [mara],
                timeline: TimelineUpdate(events: [], limited: true),
              ),
            },
          ),
        ),
      );
      await pumpEventQueue();
      expect(arrived, [_mara, _kai]);

      client.stateEvent(
        space,
        member(
          _kai,
          Membership.knock,
          name: 'Kai',
          minute: 7,
          before: Membership.knock,
        ),
      );
      await pumpEventQueue();
      expect(arrived, [_mara, _kai]);
    });

    test('a gap over a start announces only what is newer', () async {
      space.lastEvent = Event(
        content: {},
        type: EventTypes.Message,
        eventId: r'$last',
        senderId: _me,
        originServerTs: DateTime(2026, 12, 1, 12, 5),
        room: space,
      );
      waiting([
        member(_kai, Membership.knock),
        member(_mara, Membership.knock, minute: 9),
      ]);
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();
      expect(arrived, isEmpty);

      client.stateEvent(
        space,
        member('@other:example.org', Membership.join),
        limited: true,
      );
      await pumpEventQueue();
      expect(arrived, [_mara]);
    });

    test('a later gap before the first answer announces too', () async {
      client.state(_space, EventTypes.RoomJoinRules, {'join_rule': 'invite'});
      final c = container();
      final log = c.read(joinRequestLogProvider.notifier);
      final arrived = <String>[];
      log.arrivals.listen((a) => arrived.add(a.$2.userId));
      log.now = () => DateTime(2026, 12, 1, 12);
      await pumpEventQueue();
      client.stateEvent(space, member(_mara, Membership.join));
      await pumpEventQueue();

      client.state(_space, EventTypes.RoomJoinRules, {'join_rule': 'knock'});
      waiting([member(_kai, Membership.knock, minute: 5)]);
      client.stateEvent(space, member(_mara, Membership.join), limited: true);
      await pumpEventQueue();
      expect(arrived, [_kai]);
    });

    test('a gap does not announce who has had an answer', () async {
      space.lastEvent = Event(
        content: {},
        type: EventTypes.Message,
        eventId: r'$last',
        senderId: _me,
        originServerTs: DateTime(2026),
        room: space,
      );
      waiting([member(_mara, Membership.knock)]);
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();
      expect(asking(c), [_mara]);

      waiting([]);
      client.stateEvent(space, member(_kai, Membership.join), limited: true);
      await pumpEventQueue();
      expect(asking(c), isEmpty);
      expect(arrived, isEmpty);
    });

    test('a failing homeserver is asked again', () async {
      waiting([member(_kai, Membership.knock)]);
      final gate = client.membersGate = Completer();
      final c = container();
      await pumpEventQueue();
      client.membersGate = null;
      gate.completeError(
        MatrixException.fromJson({'errcode': 'M_UNKNOWN', 'error': 'Busy'}),
      );
      await pumpEventQueue();
      expect(asking(c), isEmpty);

      // Not with every sync.
      client.synced();
      await pumpEventQueue();
      expect(asked(), hasLength(1));

      c.read(joinRequestLogProvider.notifier).now = () =>
          DateTime.now().add(const Duration(minutes: 1));
      client.synced();
      await pumpEventQueue();
      expect(asking(c), [_kai]);
    });

    test('a changed join rule does not keep who is gone', () async {
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(asking(c), [_kai]);

      waiting([]);
      client.state(_space, EventTypes.RoomJoinRules, {'join_rule': 'invite'});
      client.stateEvent(space, member(_mara, Membership.join), limited: true);
      await pumpEventQueue();
      expect(asking(c), isEmpty);
    });

    test('a space stands for the folded ones inside it', () async {
      const outer = '!outer:example.org';
      client.addRoom(outer, name: 'Outer', space: true);
      client.child(outer, _space);
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(c.read(spaceRequestCountProvider(outer)), 1);

      // Shown on its own while its branch is open.
      c.read(selectedSpaceIdProvider.notifier).select(outer);
      await pumpEventQueue();
      expect(c.read(spaceRequestCountProvider(outer)), 0);
      expect(c.read(spaceRequestCountProvider(_space)), 1);
    });

    test('what a stranger wrote is safe to draw', () {
      final knock = Knock.of(
        member(_kai, Membership.knock, reason: '\u202Eevil\n\n\nlines'),
      );
      expect(knock!.reason, 'evil lines');
    });

    test('nor is one renamed while closed, and loaded first', () async {
      final renamed = member(
        _kai,
        Membership.knock,
        name: 'Zoe',
        before: Membership.knock,
      );
      waiting([renamed]);
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();
      client.stateEvent(space, renamed);
      await pumpEventQueue();
      expect(asking(c), [_kai]);
      expect(arrived, isEmpty);
    });

    test('a renamed request that was waiting already is not new', () async {
      final gate = client.membersGate = Completer();
      final c = container();
      final arrived = <String>[];
      c
          .read(joinRequestLogProvider.notifier)
          .arrivals
          .listen((a) => arrived.add(a.$2.userId));
      await pumpEventQueue();
      client.stateEvent(
        space,
        member(_kai, Membership.knock, before: Membership.knock),
      );
      await pumpEventQueue();
      expect(asking(c), [_kai]);
      expect(arrived, isEmpty);
      gate.complete();
    });

    test(
      'one asking anew is noticed without word of what was before',
      () async {
        waiting([member(_kai, Membership.knock)]);
        final c = container();
        final arrived = <String>[];
        c
            .read(joinRequestLogProvider.notifier)
            .arrivals
            .listen((a) => arrived.add(a.$2.userId));
        await pumpEventQueue();
        waiting([member(_kai, Membership.knock, minute: 9)]);
        client.stateEvent(space, member(_mara, Membership.join), limited: true);
        await pumpEventQueue();
        expect(arrived, [_kai]);
      },
    );

    test('who asked before the rule changed is found after a start', () async {
      space.setState(
        Event.fromMatrixEvent(
          MatrixEvent(
            type: EventTypes.RoomJoinRules,
            content: {'join_rule': 'invite'},
            senderId: _me,
            stateKey: '',
            eventId: r'$rule',
            originServerTs: DateTime(2026),
            unsigned: {
              'prev_content': {'join_rule': 'knock'},
            },
          ),
          space,
        ),
      );
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(asking(c), [_kai]);
    });

    test('nobody is let into a room that was upgraded', () async {
      client.state(_space, EventTypes.RoomTombstone, {
        'body': '',
        'replacement_room': '!new:example.org',
      });
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(asking(c), isEmpty);
    });

    test('somebody ignored asks in vain', () async {
      client.accountData['m.ignored_user_list'] = BasicEvent(
        type: 'm.ignored_user_list',
        content: {
          'ignored_users': {_kai: <String, Object?>{}},
        },
      );
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(asking(c), isEmpty);
    });

    test('losing the right to invite hides them', () async {
      waiting([member(_kai, Membership.knock)]);
      final c = container();
      await pumpEventQueue();
      expect(asking(c), [_kai]);

      client.stateEvent(
        space,
        MatrixEvent(
          type: EventTypes.RoomPowerLevels,
          content: {
            'users': {_me: 0},
            'invite': 50,
          },
          senderId: _me,
          stateKey: '',
          eventId: r'$levels',
          originServerTs: DateTime(2026),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(asking(c), isEmpty);
    });
  });

  group('on screen', () {
    setUp(() => JoinRequestButtons.pause = Duration.zero);
    tearDown(
      () => JoinRequestButtons.pause = const Duration(milliseconds: 400),
    );

    Future<void> pump(
      WidgetTester tester,
      Widget child, {
      Size size = const Size(1100, 1000),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Scaffold(body: child),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final card = find.byKey(const Key('home_card_requests'));

    testWidgets('Home names the room, one each until asked for the rest', (
      tester,
    ) async {
      waiting([
        member(_kai, Membership.knock, name: 'Kai', minute: 1),
        member(_mara, Membership.knock, name: 'Mara', reason: 'Hi'),
      ]);
      await pump(tester, const HomeView());

      expect(card, findsOneWidget);
      expect(find.textContaining('Mara wants to join Studio'), findsOneWidget);
      // The id is on the row itself, before what the person wrote.
      expect(find.text('$_mara  “Hi”'), findsOneWidget);
      expect(find.textContaining('Kai wants'), findsNothing);

      await tester.tap(find.text('1 more in Studio'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Kai wants to join Studio'), findsOneWidget);
    });

    testWidgets('the overview answers them, and the card goes', (tester) async {
      waiting([
        member(_kai, Membership.knock, name: 'Kai'),
        member(_mara, Membership.knock, name: 'Mara'),
      ]);
      await pump(tester, const HomeView(spaceId: _space));
      expect(find.textContaining(_kai), findsOneWidget);

      final admit = find.byKey(const Key('join_request_admit_$_kai'));
      await tester.tap(admit);
      await tester.pump();
      // A second click does not open who it is about.
      await tester.tap(admit, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(client.calls, contains('invite $_space $_kai'));
      expect(find.byKey(const Key('profile_card')), findsNothing);

      await tester.tap(find.byKey(const Key('join_request_decline_$_mara')));
      await tester.pumpAndSettle();
      expect(client.calls.any((c) => c.startsWith('kick $_space')), isTrue);
    });

    testWidgets('who asks again after an answer can be answered', (
      tester,
    ) async {
      waiting([member(_kai, Membership.knock)]);
      await pump(tester, const HomeView(spaceId: _space));
      final admit = find.byKey(const Key('join_request_admit_$_kai'));
      await tester.tap(admit);
      await tester.pumpAndSettle();

      client.stateEvent(space, member(_kai, Membership.leave));
      client.stateEvent(space, member(_kai, Membership.knock, minute: 9));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(admit).onPressed, isNotNull);
    });

    testWidgets('a click does not hit who moves up', (tester) async {
      JoinRequestButtons.pause = const Duration(milliseconds: 400);
      waiting([
        member(_kai, Membership.knock),
        member(_mara, Membership.knock, minute: 1),
      ]);
      await pump(tester, const HomeView());
      client.stateEvent(space, member(_kai, Membership.invite));
      await tester.pumpAndSettle();
      final mara = find.byKey(const Key('join_request_admit_$_mara'));
      await tester.tap(mara);
      await tester.pumpAndSettle();
      expect(client.calls, isNot(contains('invite $_space $_mara')));

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 700)),
      );
      await tester.tap(mara);
      await tester.pumpAndSettle();
      expect(client.calls, contains('invite $_space $_mara'));
    });

    testWidgets('another name keeps the place in the list', (tester) async {
      waiting([
        member(_kai, Membership.knock),
        member(_mara, Membership.knock, minute: 1),
      ]);
      await pump(tester, const HomeView(spaceId: _space));
      client.stateEvent(
        space,
        member(
          _kai,
          Membership.knock,
          name: 'Zoe',
          minute: 8,
          before: Membership.knock,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.textContaining('Zoe')).dy,
        lessThan(tester.getTopLeft(find.textContaining(_mara)).dy),
      );
    });

    testWidgets('Members fits on a phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      client.stateEvent(space, member(_kai, Membership.knock, name: 'Kai'));
      waiting([member(_kai, Membership.knock, name: 'Kai')]);
      await pump(
        tester,
        RoomMembersSection(
          roomId: _space,
          isSpace: true,
          busy: false,
          run: (_, {done}) async => true,
          side: 16,
          onInvite: null,
        ),
        size: const Size(360, 780),
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('join_request_admit_$_kai')), findsOneWidget);
    });

    testWidgets('a row fits on a phone', (tester) async {
      waiting([
        member(
          _kai,
          Membership.knock,
          name: 'Somebody with quite a long name indeed',
          reason: 'A long reason that needs more than the one line it gets',
        ),
      ]);
      await pump(
        tester,
        const HomeView(spaceId: _space),
        size: const Size(400, 780),
      );
      expect(card, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a hidden card shows for a request that was opened', (
      tester,
    ) async {
      waiting([member(_kai, Membership.knock)]);
      await pump(tester, const HomeView());
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeView)),
      );
      container.read(homeLayoutProvider.notifier).hide(HomeCard.requests);
      await tester.pumpAndSettle();
      expect(card, findsNothing);

      container.read(openedJoinRequestProvider.notifier).open(_space);
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);

      client.stateEvent(space, member(_kai, Membership.leave));
      await tester.pumpAndSettle();
      expect(container.read(openedJoinRequestProvider), isNull);
      expect(card, findsNothing);
    });

    testWidgets('no card while nobody asks', (tester) async {
      await pump(tester, const HomeView());
      expect(card, findsNothing);
    });

    testWidgets('no way to decline without the right to', (tester) async {
      client.state(_space, EventTypes.RoomPowerLevels, {
        'users': {_me: 10},
        'invite': 0,
        'kick': 50,
      });
      waiting([member(_kai, Membership.knock)]);
      await pump(tester, const HomeView(spaceId: _space));
      expect(find.byKey(const Key('join_request_admit_$_kai')), findsOneWidget);
      expect(find.byKey(const Key('join_request_decline_$_kai')), findsNothing);
    });

    testWidgets('the mark is there only while somebody asks', (tester) async {
      waiting([member(_kai, Membership.knock)]);
      await pump(
        tester,
        const JoinRequestMark(spaceId: _space, surface: Colors.black),
      );
      expect(find.byIcon(Icons.person_add_alt_1), findsOneWidget);

      client.stateEvent(space, member(_kai, Membership.leave));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.person_add_alt_1), findsNothing);
    });

    testWidgets('Members lists them first, answered in the row', (
      tester,
    ) async {
      client.stateEvent(space, member(_kai, Membership.knock, name: 'Kai'));
      waiting([member(_kai, Membership.knock, name: 'Kai')]);
      await pump(
        tester,
        const RoomManageDialog(
          roomId: _space,
          initialSection: RoomManageSection.members,
        ),
      );
      expect(find.byKey(const Key('room_manage_requests')), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Kai')).dy,
        lessThan(tester.getTopLeft(find.text(_me)).dy),
      );

      // No question first.
      await tester.tap(find.byKey(const Key('join_request_decline_$_kai')));
      await tester.pumpAndSettle();
      expect(client.calls.any((c) => c.startsWith('kick $_space')), isTrue);
      // Not a second time while sync has not brought it.
      if (find
          .byKey(const Key('join_request_decline_$_kai'))
          .evaluate()
          .isNotEmpty) {
        await tester.tap(find.byKey(const Key('join_request_decline_$_kai')));
        await tester.pumpAndSettle();
      }
      expect(
        client.calls.where((c) => c.startsWith('kick $_space')),
        hasLength(1),
      );
    });
  });
}
