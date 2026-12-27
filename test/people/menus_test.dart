// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/activity/activity_prefs_controller.dart';
import 'package:hardline/features/activity/widgets/user_context_menu.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/people/own_status.dart';
import 'package:hardline/features/people/person_cards.dart';
import 'package:hardline/features/notifications/notification_rules.dart';
import 'package:hardline/features/notifications/timed_mute.dart';
import 'package:hardline/features/rooms/room_admin.dart';
import 'package:hardline/features/rooms/widgets/room_menu.dart';
import 'package:hardline/features/spaces/widgets/invite_people_dialog.dart';
import 'package:hardline/features/shell/floating/user_card.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _room = '!room:example.org';
const _alice = '@alice:example.org';

void main() {
  late FakeMatrixClient client;
  late ProviderContainer container;

  setUp(() {
    client = FakeMatrixClient();
    client.addRoom(_room, name: 'Lobby', members: [_alice]);
  });

  Future<void> pump(
    WidgetTester tester,
    Widget Function(BuildContext) child, {
    List<Override> overrides = const [],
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
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: Builder(builder: child)),
        ),
      ),
    );
  }

  Widget opener(void Function(BuildContext) open) => Builder(
    builder: (context) => Center(
      child: TextButton(
        key: const Key('open'),
        onPressed: () => open(context),
        child: const Text('open'),
      ),
    ),
  );

  testWidgets('a person menu opens as a card at the pointer', (tester) async {
    await pump(
      tester,
      (_) => opener(
        (context) =>
            UserContextMenu.show(context, userId: _alice, displayName: 'Alice'),
      ),
    );
    final at = tester.getCenter(find.byKey(const Key('open')));
    await tester.tapAt(at);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(ContextMenuCard), findsOneWidget);
    final card = tester.getTopLeft(find.byType(ContextMenuCard));
    expect((card - at).distance, lessThan(2));
    expect(find.byKey(const Key('person_menu_ignore')), findsOneWidget);

    await tester.tap(find.byKey(const Key('person_menu_follow')));
    await tester.pumpAndSettle();
    expect(container.read(activityPrefsProvider).isFollowing(_alice), isTrue);
    expect(find.byType(ContextMenuCard), findsNothing);
  });

  testWidgets('a card near the corner opens towards the window', (
    tester,
  ) async {
    await pump(
      tester,
      (_) => opener(
        (context) => showProfileCard(
          context,
          const PersonRef(userId: _alice, displayName: 'Alice'),
        ),
      ),
    );
    await tester.tapAt(const Offset(1190, 890));
    // Nothing there to press; open it as if the press had landed.
    final context = tester.element(find.byKey(const Key('open')));
    showContextCard(
      context,
      at: const Offset(1190, 890),
      builder: (_) => const SizedBox(height: 300),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(SizedBox).last);
    expect(rect.right, lessThanOrEqualTo(1200));
    expect(rect.bottom, lessThanOrEqualTo(900));
  });

  testWidgets('the profile card offers the common actions', (tester) async {
    await pump(
      tester,
      (_) => opener(
        (context) => showProfileCard(
          context,
          const PersonRef(userId: _alice, displayName: 'Alice'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile_card')), findsOneWidget);
    expect(find.byKey(const Key('profile_message')), findsOneWidget);
    expect(find.byKey(const Key('profile_call')), findsOneWidget);
    expect(find.byKey(const Key('profile_more')), findsOneWidget);
  });

  testWidgets('a room menu offers settings and leaving', (tester) async {
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('room_menu_settings')), findsOneWidget);
    expect(find.byKey(const Key('room_menu_leave')), findsOneWidget);
  });

  testWidgets('a room menu invites people', (tester) async {
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('room_menu_invite')));
    await tester.pumpAndSettle();
    expect(find.byType(InvitePeopleDialog), findsOneWidget);
  });

  testWidgets('a room menu does not offer an invitation that is refused', (
    tester,
  ) async {
    client.addRoom(_room, name: 'Lobby', powerLevels: {'invite': 100});
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('room_menu_settings')), findsOneWidget);
    expect(find.byKey(const Key('room_menu_invite')), findsNothing);
  });

  // The card closes before the confirmation opens, so the leave has to run
  // on without the card's ref (it used to fail with "Using ref when a widget
  // is about to or has been unmounted is unsafe").
  testWidgets('a room menu leaves the room after asking', (tester) async {
    final admin = _RecordingAdmin(client);
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
      overrides: [roomAdminProvider.overrideWithValue(admin)],
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('room_menu_leave')));
    await tester.pumpAndSettle();
    expect(find.byType(ContextMenuCard), findsNothing);

    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(admin.left, [_room]);
    expect(find.textContaining('Could not leave'), findsNothing);
  });

  testWidgets('a room menu says when the server cannot process a leave', (
    tester,
  ) async {
    client.refuse['leave'] = MatrixException.fromJson({
      'errcode': 'M_FORBIDDEN',
      'error':
          r"Event $a has duplicate auth_events for ('m.room.member', "
          r"'@me:example.org'): $b and $c",
    });
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('room_menu_leave')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('contradict each other'), findsOneWidget);
    expect(find.textContaining('auth_events'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('a room menu files the room and marks it unread', (tester) async {
    Future<void> open() async {
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await open();
    expect(find.text('Add to favourites'), findsOneWidget);
    await tester.tap(find.byKey(const Key('room_menu_favourite')));
    await tester.pumpAndSettle();
    expect(client.getRoomById(_room)!.isFavourite, isTrue);

    // Opened again, it offers the way back, and low priority replaces it.
    await open();
    expect(find.text('Remove from favourites'), findsOneWidget);
    await tester.tap(find.byKey(const Key('room_menu_low_priority')));
    await tester.pumpAndSettle();
    expect(client.getRoomById(_room)!.isFavourite, isFalse);
    expect(client.getRoomById(_room)!.isLowPriority, isTrue);

    await open();
    await tester.tap(find.byKey(const Key('room_menu_unread')));
    await tester.pumpAndSettle();
    expect(client.getRoomById(_room)!.markedUnread, isTrue);

    await open();
    await tester.tap(find.byKey(const Key('room_menu_read')));
    await tester.pumpAndSettle();
    expect(client.getRoomById(_room)!.markedUnread, isFalse);
  });

  testWidgets('marking unread comes first in the menu of a room', (
    tester,
  ) async {
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    final first = tester.widget<ContextMenuRow>(
      find.byType(ContextMenuRow).first,
    );
    expect(first.action.key, const Key('room_menu_unread'));
    expect(
      tester.getTopLeft(find.byKey(const Key('room_menu_unread'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('room_menu_notify'))).dy),
    );
  });

  testWidgets('marking unread comes first in the menu of a direct chat', (
    tester,
  ) async {
    Future<void> open() async {
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
    }

    Key? first() => tester
        .widget<ContextMenuRow>(find.byType(ContextMenuRow).first)
        .action
        .key;

    await pump(
      tester,
      (_) => opener(
        (context) => UserContextMenu.show(
          context,
          userId: _alice,
          displayName: 'Alice',
          roomId: _room,
        ),
      ),
    );
    await open();
    expect(first(), const Key('room_menu_unread'));
    await tester.tap(find.byKey(const Key('room_menu_unread')));
    await tester.pumpAndSettle();
    expect(client.getRoomById(_room)!.markedUnread, isTrue);

    await open();
    expect(first(), const Key('room_menu_read'));
    expect(find.byKey(const Key('room_menu_unread')), findsNothing);
  });

  testWidgets('a room menu sets the notification level in place', (
    tester,
  ) async {
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mentions'));
    await tester.pumpAndSettle();
    expect(client.calls, ['pushrule set room $_room']);
    // The card stays open, so the choice can be seen to have taken.
    expect(find.byType(ContextMenuCard), findsOneWidget);
    expect(
      container.read(roomNotifyLevelProvider(_room)),
      RoomNotifyLevel.mentions,
    );
  });

  testWidgets('a room menu mutes for a while and unmutes again', (
    tester,
  ) async {
    await pump(
      tester,
      (_) => opener((context) => openRoomMenu(context, _room)),
      overrides: [
        clockProvider.overrideWithValue(() => DateTime(2026, 12, 16, 14)),
      ],
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('timed_mute_oneHour')));
    await tester.pumpAndSettle();
    expect(container.read(roomNotifyLevelProvider(_room)), RoomNotifyLevel.off);
    expect(find.text('Muted until 15:00'), findsOneWidget);

    await tester.tap(find.byKey(const Key('timed_mute_end')));
    await tester.pumpAndSettle();
    expect(container.read(roomNotifyLevelProvider(_room)), RoomNotifyLevel.all);
    expect(find.text('Mute for'), findsOneWidget);
  });

  group('own status', () {
    test('round-trips and maps to presence', () {
      const status = OwnStatus(
        kind: StatusKind.doNotDisturb,
        message: 'Deep in a build',
      );
      expect(OwnStatus.fromJson(status.toJson()), status);
      expect(StatusKind.doNotDisturb.presence, PresenceType.unavailable);
      expect(StatusKind.invisible.presence, PresenceType.offline);
      expect(OwnStatus.fromJson({'kind': 'nonsense'}).kind, StatusKind.online);
    });

    testWidgets('picking a status from the user card applies it', (
      tester,
    ) async {
      await pump(tester, (_) => const Center(child: UserCard()));
      await tester.tap(find.byKey(const Key('own_status')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('status_away')));
      await tester.pumpAndSettle();

      expect(container.read(ownStatusProvider).kind, StatusKind.away);
      expect(client.syncPresence, PresenceType.unavailable);
      expect(find.text('Away'), findsOneWidget);
    });

    testWidgets('a status message saves after the card has closed', (
      tester,
    ) async {
      await pump(tester, (_) => const Center(child: UserCard()));
      await tester.tap(find.byKey(const Key('own_status')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('status_message')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('status_message_field')),
        'Lunch',
      );
      await tester.tap(find.byKey(const Key('status_message_save')));
      await tester.pumpAndSettle();

      expect(container.read(ownStatusProvider).message, 'Lunch');
    });
  });
}

class _RecordingAdmin extends RoomAdmin {
  _RecordingAdmin(super.client);

  final left = <String>[];

  @override
  Future<void> leave(String roomId) async => left.add(roomId);
}
