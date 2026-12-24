// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/activity/activity_navigation.dart';
import 'package:hardline/core/matrix/group_chats.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/core/matrix/room_permissions.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/notifications/notification_rules.dart';
import 'package:hardline/features/settings/widgets/settings_dialog.dart';
import 'package:hardline/features/settings/widgets/settings_layout.dart';
import 'package:hardline/features/settings/widgets/settings_menu_button.dart';
import 'package:hardline/features/rooms/room_admin.dart';
import 'package:hardline/features/rooms/widgets/room_manage_dialog.dart';
import 'package:hardline/features/spaces/widgets/invite_people_dialog.dart';
import 'package:hardline/features/spaces/widgets/space_home.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' hide Visibility;

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _alice = '@alice:example.org';
const _bob = '@bob:example.org';
const _room = '!room:example.org';
const _space = '!space:example.org';

/// No call anywhere, which is all the chat header asks of the controller.
class _NoCall extends ChangeNotifier implements LiveKitCallController {
  @override
  bool isInCallFor(String roomId) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);

  late FakeMatrixClient client;

  setUp(() => client = FakeMatrixClient(me: _me));

  /// Mounts [child] over the fake homeserver, in a window with room for a
  /// dialog.
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Future<String?> Function()? pickImage,
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          clientProvider.overrideWithValue(client),
          callControllerProvider.overrideWithValue(_NoCall()),
          if (pickImage != null)
            roomAvatarPickerProvider.overrideWithValue(pickImage),
        ],
        child: MaterialApp(
          theme: theme,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> open(
    WidgetTester tester, {
    String roomId = _room,
    RoomManageSection section = RoomManageSection.general,
    Future<String?> Function()? pickImage,
    bool keepCalls = false,
  }) async {
    await pump(
      tester,
      RoomManageDialog(roomId: roomId, initialSection: section),
      pickImage: pickImage,
    );
    await settle(tester);
    // Opening the dialog asks the server two things — whether the room is in
    // the directory, and who is in it. The tests below are about what is
    // sent when something is *changed*.
    if (!keepCalls) client.calls.clear();
  }

  /// Turns to a page through the list on the left.
  Future<void> turnTo(WidgetTester tester, RoomManageSection section) async {
    await tester.tap(find.byKey(Key('room_manage_nav_${section.name}')));
    await settle(tester);
  }

  group('settings', () {
    // Somebody with no power sees their way out and nothing else. A control
    // that fails on the click reads as the app being broken.
    testWidgets('a member is shown what is set and offered none of it', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', members: [_alice]);
      client.state(_room, EventTypes.RoomTopic, {'topic': 'Say hello'});
      await open(tester);

      expect(find.byKey(const Key('room_manage_name')), findsNothing);
      expect(find.byKey(const Key('room_manage_save')), findsNothing);
      expect(find.byKey(const Key('room_manage_picture')), findsNothing);
      expect(find.text('Say hello'), findsOneWidget);
      // Told, not offered.
      expect(find.text('Leave chat'), findsOneWidget);
      expect(find.text('Delete chat'), findsNothing);
      await turnTo(tester, RoomManageSection.access);
      expect(find.text('Invited people'), findsOneWidget);
      expect(find.text('Anyone'), findsNothing);
      expect(find.byType(SettingsToggleRow), findsNothing);
      expect(find.text('No'), findsNWidgets(2));
    });

    testWidgets('renaming sends only what changed', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);
      // Nothing to save, so nothing that offers to.
      expect(find.byKey(const Key('room_manage_save')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('room_manage_name')),
        'Foyer',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await settle(tester);

      expect(client.calls, ['state $_room m.room.name']);
      expect(find.byKey(const Key('room_manage_save')), findsNothing);
      // The title follows, because the dialog reads the room and not the
      // field.
      expect(find.text('Foyer'), findsWidgets);
    });

    testWidgets('what was typed can be thrown away', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);
      final field = find.byKey(const Key('room_manage_name'));

      await tester.enterText(field, 'Foyer');
      await tester.pump();
      // It outlives a look at another page.
      await turnTo(tester, RoomManageSection.members);
      expect(find.byKey(const Key('room_manage_save')), findsNothing);
      await turnTo(tester, RoomManageSection.general);
      expect(tester.widget<TextField>(field).controller!.text, 'Foyer');

      await tester.tap(find.byKey(const Key('room_manage_discard')));
      await settle(tester);
      expect(tester.widget<TextField>(field).controller!.text, 'Lobby');
      expect(find.byKey(const Key('room_manage_save')), findsNothing);
      expect(client.calls.where((call) => call.startsWith('state')), isEmpty);
    });

    testWidgets('a rename from elsewhere reaches the field', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);

      client.state(_room, EventTypes.RoomName, {'name': 'Foyer'});
      client.synced();
      await settle(tester);

      expect(
        tester
            .widget<TextField>(find.byKey(const Key('room_manage_name')))
            .controller!
            .text,
        'Foyer',
      );
      expect(find.byKey(const Key('room_manage_save')), findsNothing);
    });

    testWidgets('a half refused save keeps what went through', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      // As another client may have left it.
      client.state(_room, EventTypes.RoomTopic, {'topic': 'Welcome\n'});
      await open(tester);
      final save = find.byKey(const Key('room_manage_save'));
      expect(save, findsNothing);

      await tester.enterText(
        find.byKey(const Key('room_manage_name')),
        'Foyer',
      );
      await tester.enterText(
        find.byKey(const Key('room_manage_topic')),
        'Hello',
      );
      await tester.pump();
      client.refuseLines['state $_room m.room.topic'] =
          FakeMatrixClient.forbidden();
      await tester.tap(save);
      await settle(tester);
      expect(find.byKey(const Key('room_manage_error')), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_manage_discard')));
      await settle(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('room_manage_name')))
            .controller!
            .text,
        'Foyer',
      );
      expect(save, findsNothing);
    });

    testWidgets('an empty name is refused before it is sent', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);

      await tester.enterText(find.byKey(const Key('room_manage_name')), '  ');
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await settle(tester);

      expect(client.calls, isEmpty);
      expect(find.text('A chat needs a name.'), findsOneWidget);
    });

    testWidgets('a group chat can go without a name', (tester) async {
      client.addRoom(_room, name: 'Raid', levels: {_me: 100});
      client.state(_room, kGroupChatType, {...kGroupChatContent});
      client.member(_room, '@alice:example.org', displayName: 'Alice');
      client.member(_room, '@bob:example.org', displayName: 'Bob');
      await open(tester);

      final field = find.byKey(const Key('room_manage_name'));
      await tester.enterText(field, '');
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await settle(tester);

      expect(client.getRoomById(_room)!.name, isEmpty);
      // Its members are shown for a name, not filled in as one.
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(
        tester.widget<TextField>(field).decoration!.hintText,
        'Alice, Bob',
      );
    });

    testWidgets('who can join is changed by choosing', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      client.state(_room, EventTypes.RoomJoinRules, {'join_rule': 'invite'});
      await open(tester, section: RoomManageSection.access);

      // No space to refer to, so that answer is not on offer.
      expect(find.text('Anyone in its space'), findsNothing);

      await tester.ensureVisible(find.text('Anyone'));
      await tester.tap(find.text('Anyone'));
      await settle(tester);

      expect(client.getRoomById(_room)!.joinRules, JoinRules.public);
    });

    // A space has no timeline to open, so nothing else loads its state.
    testWidgets('a space not opened yet shows and changes its settings', (
      tester,
    ) async {
      client.addRoom(_space, name: 'Test', space: true, levels: {_me: 100});
      client.storedState(_space, EventTypes.RoomJoinRules, {
        'join_rule': 'invite',
      });
      client.storedState(_space, EventTypes.RoomTopic, {'topic': 'Say hello'});
      await open(tester, roomId: _space);

      expect(find.text('Say hello'), findsOneWidget);
      await turnTo(tester, RoomManageSection.access);

      await tester.ensureVisible(find.text('Anyone'));
      await tester.tap(find.text('Anyone'));
      await settle(tester);

      expect(client.calls.last, 'state $_space m.room.join_rules');
      expect(client.getRoomById(_space)!.joinRules, JoinRules.public);
      expect(
        tester
            .widget<SettingsRadioList<RoomAccess>>(
              find.byType(SettingsRadioList<RoomAccess>),
            )
            .selected,
        RoomAccess.public,
      );
    });

    testWidgets('a store that cannot be read does not leave it empty', (
      tester,
    ) async {
      client.addRoom(_space, name: 'Test', space: true, levels: {_me: 100});
      client.storedState(_space, EventTypes.RoomTopic, {'topic': 'Say hello'});
      client.storeFailure = Exception('database is locked');
      await open(tester, roomId: _space);

      expect(find.text('Leave space'), findsOneWidget);
      expect(find.textContaining('Could not load'), findsOneWidget);
      // It may well be public, so nothing is claimed.
      await tester.tap(find.byKey(const Key('room_manage_nav_access')));
      await settle(tester);
      expect(find.text('Could not load who can join.'), findsOneWidget);
    });

    testWidgets('a long name can be edited without being cut short', (
      tester,
    ) async {
      final long = 'Lobby ' * 30;
      client.addRoom(_room, name: long.trim(), levels: {_me: 100});
      await open(tester);

      TextField field() =>
          tester.widget(find.byKey(const Key('room_manage_name')));
      expect(field().controller!.text, long.trim());

      client.state(_room, EventTypes.RoomName, {'name': '${long}2'});
      client.synced();
      await settle(tester);
      expect(field().controller!.text, '${long}2');
    });

    testWidgets('a name set back by somebody else shows in the field', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);
      final field = find.byKey(const Key('room_manage_name'));

      await tester.enterText(field, 'Foyer');
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      // Back again before the dialog has heard of the new one.
      await tester.pump();
      client.state(_room, EventTypes.RoomName, {'name': 'Lobby'});
      client.synced();
      await settle(tester);

      expect(tester.widget<TextField>(field).controller!.text, 'Lobby');
    });

    testWidgets('typing on after a save is not disturbed by its echo', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);
      final field = find.byKey(const Key('room_manage_name'));
      TextEditingController controller() =>
          tester.widget<TextField>(field).controller!;

      await tester.enterText(field, 'Foyer');
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await tester.pump();
      await tester.enterText(field, 'Foyer ');
      client.state(_room, EventTypes.RoomName, {'name': 'Foyer'});
      client.synced();
      await settle(tester);

      expect(controller().text, 'Foyer ');
      expect(controller().selection.extentOffset, 6);
    });

    testWidgets('what could not be saved stays in the field', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);
      final field = find.byKey(const Key('room_manage_name'));
      await tester.enterText(field, 'Foyer');
      await tester.pump();
      client.refuse['state'] = FakeMatrixClient.forbidden();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      client.state(_room, EventTypes.RoomName, {'name': 'Lounge'});
      client.synced();
      await settle(tester);

      expect(tester.widget<TextField>(field).controller!.text, 'Foyer');
    });

    testWidgets('a late echo does not bring back the name before', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester);
      final field = find.byKey(const Key('room_manage_name'));
      await tester.enterText(field, 'Lounge');
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      client.state(_room, EventTypes.RoomName, {'name': 'Foyer'});
      client.state(_room, EventTypes.RoomName, {'name': 'Lounge'});
      client.synced();
      await settle(tester);

      expect(tester.widget<TextField>(field).controller!.text, 'Lounge');
    });

    testWidgets('a room named with spaces only can be given a topic', (
      tester,
    ) async {
      client.addRoom(_room, name: '  ', levels: {_me: 100});
      await open(tester);
      await tester.enterText(
        find.byKey(const Key('room_manage_topic')),
        'Say hello',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await settle(tester);

      expect(client.calls, ['state $_room m.room.topic']);
    });

    testWidgets('renaming leaves a topic set meanwhile alone', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      client.state(_room, EventTypes.RoomTopic, {'topic': 'Old'});
      await open(tester);

      client.state(_room, EventTypes.RoomTopic, {'topic': 'New'});
      client.synced();
      await settle(tester);
      // And the field shows it, since nobody is typing there.
      expect(find.text('New'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('room_manage_name')),
        'Foyer',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await settle(tester);

      expect(client.calls, ['state $_room m.room.name']);
      expect(client.getRoomById(_room)!.topic, 'New');
    });

    // Which is what a homeserver makes of it.
    testWidgets('without a join rule, invited people is what is shown', (
      tester,
    ) async {
      client.addRoom(_space, name: 'Test', space: true, levels: {_me: 100});
      await open(tester, roomId: _space, section: RoomManageSection.access);

      expect(
        tester
            .widget<SettingsRadioList<RoomAccess>>(
              find.byType(SettingsRadioList<RoomAccess>),
            )
            .selected,
        RoomAccess.inviteOnly,
      );
    });

    testWidgets('a join rule this app does not set is still named', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      client.state(_room, EventTypes.RoomJoinRules, {
        'join_rule': 'knock_restricted',
      });
      await open(tester, section: RoomManageSection.access);

      expect(
        find.text('Members of its space can join; anybody else asks to'),
        findsOneWidget,
      );
    });

    testWidgets('what new members can read is changed by choosing', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester, section: RoomManageSection.access);

      await tester.tap(find.text('Everything'));
      await settle(tester);
      await tester.tap(find.text('Since they joined'));
      await settle(tester);

      expect(
        client.getRoomById(_room)!.historyVisibility,
        HistoryVisibility.joined,
      );
    });

    // About this account, not the room: offered to somebody with no power.
    testWidgets('a member chooses how the room notifies them', (tester) async {
      client.addRoom(_room, name: 'Lobby', members: [_alice]);
      await open(tester, section: RoomManageSection.personal);

      await tester.ensureVisible(find.text('Off'));
      await tester.tap(find.text('Off'));
      await settle(tester);

      expect(client.calls, ['pushrule set override $_room']);
      expect(
        tester
            .widget<SettingsRadioList<RoomNotifyLevel>>(
              find.byKey(const Key('room_manage_notify')),
            )
            .selected,
        RoomNotifyLevel.off,
      );
    });

    // Yours alone: offered to somebody with no power in the room at all.
    testWidgets('a member files the room as a favourite', (tester) async {
      client.addRoom(_room, name: 'Lobby', members: [_alice]);
      await open(tester, section: RoomManageSection.personal);

      expect(find.text('IN YOUR LIST'), findsOneWidget);
      await tester.tap(find.text('Favourite'));
      await settle(tester);
      expect(client.calls, ['tag $_room m.favourite']);
      expect(client.getRoomById(_room)!.isFavourite, isTrue);

      await tester.tap(find.text('Low priority'));
      await settle(tester);
      expect(client.getRoomById(_room)!.isFavourite, isFalse);
      expect(client.getRoomById(_room)!.isLowPriority, isTrue);
    });

    testWidgets('a room is marked unread and read again', (tester) async {
      client.addRoom(_room, name: 'Lobby', members: [_alice]);
      await open(tester, section: RoomManageSection.personal);

      await tester.tap(find.text('Mark as unread'));
      await settle(tester);
      expect(client.getRoomById(_room)!.markedUnread, isTrue);

      client.synced();
      await settle(tester);
      await tester.tap(find.text('Mark as read'));
      await settle(tester);
      expect(client.getRoomById(_room)!.markedUnread, isFalse);
    });

    // A space holds no conversation, so there is no history to show anybody.
    testWidgets('a space is not asked about history', (tester) async {
      client.addRoom(_space, name: 'Games', space: true, levels: {_me: 100});
      await open(tester, roomId: _space);

      expect(find.text('Only for you'), findsNothing);
      expect(find.text('Leave space'), findsOneWidget);
      await turnTo(tester, RoomManageSection.access);
      expect(find.byKey(const Key('room_manage_access')), findsOneWidget);
      expect(find.byKey(const Key('room_manage_history')), findsNothing);
    });

    testWidgets('the directory switch asks the server, then tells it', (
      tester,
    ) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester, section: RoomManageSection.access);

      final listed = find.byKey(const Key('room_manage_listed'));
      await tester.ensureVisible(listed);
      await tester.tap(listed);
      await settle(tester);

      expect(client.listed, contains(_room));
      expect(tester.widget<SettingsToggleRow>(listed).value, isTrue);
    });

    testWidgets('a picture is picked, uploaded and set', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      late File image;
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('hardline_avatar');
        addTearDown(() => dir.deleteSync(recursive: true));
        image = File('${dir.path}/cat.png')..writeAsBytesSync([1, 2, 3, 4]);
      });
      await open(tester, pickImage: () async => image.path);

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('room_manage_picture')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settle(tester);

      expect(client.calls, ['upload cat.png 4b', 'state $_room m.room.avatar']);
    });

    testWidgets('cancelling the picker sends nothing', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester, pickImage: () async => null);

      await tester.tap(find.byKey(const Key('room_manage_picture')));
      await settle(tester);

      expect(client.calls, isEmpty);
    });

    testWidgets('a refusal from the server is said in words', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      client.refuse['state'] = FakeMatrixClient.forbidden();
      await open(tester, section: RoomManageSection.access);

      await tester.ensureVisible(find.text('Anyone'));
      await tester.tap(find.text('Anyone'));
      await settle(tester);

      expect(
        find.text('The homeserver refused that — you may not have permission.'),
        findsOneWidget,
      );
    });

    testWidgets('an upgrade offers the versions and says what it does', (
      tester,
    ) async {
      client.addRoom(
        _space,
        name: 'Games',
        space: true,
        levels: {_me: 100},
        members: [_alice, _bob],
      );
      client.getRoomById(_space)!.summary.mJoinedMemberCount = 3;
      // What the server makes of it is not the question here.
      client.refuse['upgrade'] = FakeMatrixClient.forbidden();
      await open(tester, roomId: _space);

      await tester.tap(find.text('More'));
      await settle(tester);
      final upgrade = find.byKey(const Key('room_manage_upgrade'));
      await tester.ensureVisible(upgrade);
      await tester.tap(upgrade);
      await settle(tester);
      expect(find.text('Upgrade this space?'), findsOneWidget);
      expect(find.text('Invite the 2 members'), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_upgrade_version')));
      await settle(tester);
      expect(find.text('12 (recommended)'), findsOneWidget);
      await tester.tap(find.text('11'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('room_upgrade_confirm')));
      await settle(tester);

      expect(client.calls, ['upgrade $_space 11']);
    });

    testWidgets('a change under way keeps the dialog open', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      late BuildContext app;
      await pump(
        tester,
        Builder(
          builder: (context) {
            app = context;
            return const SizedBox();
          },
        ),
      );
      unawaited(RoomManageDialog.show(app, _room));
      await settle(tester);
      final dialog = find.byType(RoomManageDialog);
      final answer = client.stateGate = Completer<void>();
      await tester.enterText(
        find.byKey(const Key('room_manage_name')),
        'Foyer',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('room_manage_save')));
      await settle(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(dialog, findsOneWidget);

      answer.complete();
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(dialog, findsNothing);
    });

    testWidgets('deleting waits for the name', (tester) async {
      client.addRoom(_space, name: 'Games', space: true, levels: {_me: 100});
      await open(tester, roomId: _space);

      final delete = find.byKey(const Key('room_manage_delete'));
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await settle(tester);
      final confirm = find.byKey(const Key('confirm_delete'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('delete_typed_name')),
        'Games',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      expect(client.calls, isEmpty);
    });

    // A direct chat is a person before it is a room: two people, nothing to
    // configure.
    testWidgets('a direct chat keeps its one page', (tester) async {
      client.addRoom(_room, members: [_alice]);
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          _alice: [_room],
        },
      );
      await open(tester);

      expect(find.text('Members'), findsNothing);
      expect(find.text('Permissions'), findsNothing);
      expect(find.text('IN YOUR LIST'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('Leave chat'), findsOneWidget);
    });
  });

  group('taking a room out of a space', () {
    setUp(() {
      client.addRoom(_space, name: 'Games', space: true, levels: {_me: 50});
      client.addRoom(_room, name: 'Lobby', members: [_alice]);
      client.child(_space, _room);
    });

    testWidgets('from the room, with a question that says what it is not', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Part of Games'), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_manage_detach_$_space')));
      await settle(tester);
      expect(find.textContaining('Everybody stays in it'), findsOneWidget);
      expect(client.calls, isEmpty, reason: 'nothing before the answer');

      await tester.tap(find.text('Take out').last);
      await settle(tester);

      expect(client.calls.first, 'state $_space m.space.child $_room');
      expect(find.text('Part of Games'), findsNothing);
      expect(client.getRoomById(_room)!.membership, Membership.join);
    });

    testWidgets('is not offered without power in the space', (tester) async {
      client.state(_space, EventTypes.RoomPowerLevels, {
        'users': {_me: 0},
        'state_default': 50,
      });
      await open(tester);

      expect(find.text('Part of Games'), findsOneWidget);
      expect(find.byKey(const Key('room_manage_detach_$_space')), findsNothing);
    });

    testWidgets('from the space overview', (tester) async {
      client.hierarchyPages[_space] = [
        [FakeMatrixClient.summary(_room, name: 'Lobby', members: 2)],
      ];
      await pump(tester, const SpaceHome(spaceId: _space));
      await settle(tester);
      expect(find.text('Lobby'), findsOneWidget);
      expect(find.text('1 room in here.'), findsOneWidget);

      // The button shows under the pointer, on the row's hover.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Lobby')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('space_remove_$_room')));
      await settle(tester);
      // The overview is a fetch; once the room is gone the server stops
      // listing it.
      client.hierarchyPages[_space] = [[]];
      await tester.tap(find.text('Take out'));
      await settle(tester);

      expect(client.calls.where((call) => call.startsWith('state')), [
        'state $_space m.space.child $_room',
      ]);
      expect(find.text('Lobby'), findsNothing);
    });
  });

  group('a parent the room names', () {
    testWidgets('can be joined from the room', (tester) async {
      client.addRoom(_room, name: 'Lobby');
      client.state(_room, EventTypes.SpaceParent, {
        'via': ['other.org'],
      }, stateKey: '!elsewhere:other.org');
      await open(tester);

      expect(
        find.text('Says it is part of a space you are not in'),
        findsOneWidget,
      );
      await tester.tap(find.text('Join it'));
      await settle(tester);

      expect(client.calls, ['join !elsewhere:other.org via=other.org']);
    });
  });

  group('members', () {
    setUp(() {
      client.addRoom(
        _room,
        name: 'Lobby',
        levels: {_me: 100},
        members: [_alice, _bob],
      );
      client.member(_room, _alice, displayName: 'Alice');
      client.member(_room, _bob, displayName: 'Bob');
    });

    Finder row(String userId) => find.byKey(Key('room_member_$userId'));

    testWidgets('lists everybody, and says who this account is', (
      tester,
    ) async {
      await open(tester, section: RoomManageSection.members);

      expect(row(_alice), findsOneWidget);
      expect(row(_bob), findsOneWidget);
      expect(find.textContaining('(you)'), findsOneWidget);
      expect(find.text('3 members'), findsOneWidget);
      // The id as well as the name: this is the list people are removed from.
      expect(find.text(_alice), findsOneWidget);
    });

    testWidgets('fetches the people sync never delivered', (tester) async {
      client.unloadedMembers[_room] = [
        FakeMatrixClient.memberEvent(
          '@quiet:example.org',
          displayName: 'Quiet',
        ),
      ];
      await open(tester, section: RoomManageSection.members, keepCalls: true);

      expect(client.calls, ['members $_room']);
      expect(row('@quiet:example.org'), findsOneWidget);
    });

    testWidgets('removing asks first, then removes', (tester) async {
      await open(tester, section: RoomManageSection.members);
      client.calls.clear();

      await tester.tap(row(_alice));
      await settle(tester);
      await tester.tap(find.byKey(const Key('room_member_kick_$_alice')));
      await settle(tester);
      expect(find.text('Remove Alice?'), findsOneWidget);
      expect(client.calls, isEmpty);

      await tester.tap(find.text('Remove').last);
      await settle(tester);

      expect(client.calls, ['kick $_room $_alice']);
      expect(row(_alice), findsNothing);
      expect(find.text('Alice was removed.'), findsOneWidget);
    });

    testWidgets('cancelling the question sends nothing', (tester) async {
      await open(tester, section: RoomManageSection.members);
      client.calls.clear();

      await tester.tap(row(_alice));
      await settle(tester);
      await tester.tap(find.byKey(const Key('room_member_kick_$_alice')));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(client.calls, isEmpty);
      expect(row(_alice), findsOneWidget);
    });

    testWidgets('a ban moves them to their own group, and can be lifted', (
      tester,
    ) async {
      await open(tester, section: RoomManageSection.members);
      client.calls.clear();

      await tester.tap(row(_alice));
      await settle(tester);
      await tester.tap(find.byKey(const Key('room_member_ban_$_alice')));
      await settle(tester);
      await tester.tap(find.text('Ban').last);
      await settle(tester);

      expect(client.calls, ['ban $_room $_alice']);
      expect(find.text('BANNED · 1'), findsOneWidget);

      await tester.tap(find.byKey(const Key('room_member_unban_$_alice')));
      await settle(tester);

      expect(client.calls.last, 'unban $_room $_alice');
      expect(row(_alice), findsNothing);
    });

    testWidgets('a role is given by choosing it', (tester) async {
      await open(tester, section: RoomManageSection.members);
      client.calls.clear();

      await tester.tap(row(_alice));
      await settle(tester);
      await tester.tap(find.text('Moderator'));
      await settle(tester);

      expect(client.calls, ['state $_room m.room.power_levels']);
      expect(
        client.getRoomById(_room)!.getPowerLevelByUserId(_alice).level,
        50,
      );
      expect(find.text('Alice is now a moderator.'), findsOneWidget);
    });

    // Nobody can change the role of somebody at their own level, so making
    // somebody an admin is not something an admin can take back.
    testWidgets('raising somebody to your own role asks first', (tester) async {
      await open(tester, section: RoomManageSection.members);
      client.calls.clear();

      await tester.tap(row(_alice));
      await settle(tester);
      // The last of them: this account's own row says Admin as well.
      await tester.tap(find.text('Admin').last);
      await settle(tester);

      expect(find.text('Then you cannot take it back.'), findsOneWidget);
      expect(client.calls, isEmpty);

      await tester.tap(find.text('Make admin'));
      await settle(tester);
      expect(
        client.getRoomById(_room)!.getPowerLevelByUserId(_alice).level,
        100,
      );
    });

    testWidgets('stepping down asks first', (tester) async {
      await open(tester, section: RoomManageSection.members);
      client.calls.clear();

      await tester.tap(row(_me));
      await settle(tester);
      await tester.tap(find.text('Moderator'));
      await settle(tester);

      expect(find.text('Step down to Moderator?'), findsOneWidget);
      await tester.tap(find.text('Step down'));
      await settle(tester);
      expect(client.getRoomById(_room)!.ownPowerLevel.level, 50);
    });

    // For most people in most rooms the row is just a name, and it says why.
    testWidgets('a member can open a row and is told there is nothing', (
      tester,
    ) async {
      client.state(_room, EventTypes.RoomPowerLevels, {
        'users': {_bob: 100},
        'state_default': 50,
      });
      await open(tester, section: RoomManageSection.members);

      await tester.tap(row(_alice));
      await settle(tester);

      expect(find.byKey(const Key('room_member_kick_$_alice')), findsNothing);
      expect(find.byKey(const Key('room_member_ban_$_alice')), findsNothing);
      expect(find.textContaining('needs a role above theirs'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
    });

    testWidgets('search narrows the list', (tester) async {
      await open(tester, section: RoomManageSection.members);

      await tester.enterText(
        find.byKey(const Key('room_members_search')),
        'ali',
      );
      await settle(tester);

      expect(row(_alice), findsOneWidget);
      expect(row(_bob), findsNothing);
    });

    testWidgets('a refused removal leaves them where they were', (
      tester,
    ) async {
      await open(tester, section: RoomManageSection.members);
      client.refuse['kick'] = FakeMatrixClient.forbidden();

      await tester.tap(row(_alice));
      await settle(tester);
      await tester.tap(find.byKey(const Key('room_member_kick_$_alice')));
      await settle(tester);
      await tester.tap(find.text('Remove').last);
      await settle(tester);

      expect(row(_alice), findsOneWidget);
      expect(find.byKey(const Key('room_manage_error')), findsOneWidget);
    });
  });

  group('permissions', () {
    Finder choice(String permission, String role) => find.descendant(
      of: find.byKey(Key('room_permission_$permission')),
      matching: find.text(role),
    );

    Future<void> openMenu(WidgetTester tester, String permission) async {
      final button = find.descendant(
        of: find.byKey(Key('room_permission_$permission')),
        matching: find.byType(SettingsMenuButton<RoomRole?>),
      );
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
    }

    Finder option(String role) => find.descendant(
      of: find.byType(ContextMenuCard),
      matching: find.text(role),
    );

    Future<void> pick(
      WidgetTester tester,
      String permission,
      String role,
    ) async {
      await openMenu(tester, permission);
      await tester.tap(option(role));
      await settle(tester);
    }

    // Readable by everybody: "why can I not rename this" has an answer, and
    // this is where it is.
    testWidgets('a member reads them and can change none', (tester) async {
      client.addRoom(_room, name: 'Lobby');
      await open(tester, section: RoomManageSection.permissions);

      expect(find.textContaining('You are Member.'), findsOneWidget);
      expect(choice('kick', 'Moderator'), findsOneWidget);
      // Words, not controls: nothing else in the row to click.
      expect(find.byType(SettingsMenuButton<RoomRole?>), findsNothing);
    });

    testWidgets('an admin changes one by choosing', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester, section: RoomManageSection.permissions);

      await pick(tester, 'invite', 'Moderator');

      expect(client.calls, ['state $_room m.room.power_levels']);
      final content = client
          .getRoomById(_room)!
          .getState(EventTypes.RoomPowerLevels)!
          .content;
      expect(content['invite'], 50);
      expect(content['kick'], 50);
    });

    // Being allowed to edit permissions is not being allowed to edit all of
    // them, or to set one above your own role.
    testWidgets('a moderator sees only what is within reach', (tester) async {
      client.addRoom(
        _room,
        name: 'Lobby',
        levels: {_me: 50},
        events: {'m.room.power_levels': 50},
        powerLevels: {'ban': 100},
      );
      await open(tester, section: RoomManageSection.permissions);

      // Already above them: text only.
      expect(choice('ban', 'Admin'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('room_permission_ban')),
          matching: find.byType(SettingsMenuButton<RoomRole?>),
        ),
        findsNothing,
      );
      await openMenu(tester, 'kick');
      expect(option('Member'), findsOneWidget);
      expect(option('Moderator'), findsOneWidget);
      expect(option('Admin'), findsNothing);
    });

    testWidgets('handing the page to everybody asks first', (tester) async {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      await open(tester, section: RoomManageSection.permissions);

      await pick(tester, 'permissions', 'Member');

      expect(find.text('Let every member change permissions?'), findsOneWidget);
      expect(client.calls, isEmpty);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(client.calls, isEmpty);
    });

    testWidgets('a space is asked about its rooms and not about calls', (
      tester,
    ) async {
      client.addRoom(_space, name: 'Games', space: true, levels: {_me: 100});
      await open(
        tester,
        roomId: _space,
        section: RoomManageSection.permissions,
      );

      expect(find.text('Add and remove rooms'), findsOneWidget);
      expect(find.text('Join and start calls'), findsNothing);
    });
  });

  group('inviting', () {
    setUp(() {
      client.addRoom(_room, name: 'Lobby', levels: {_me: 100});
      client.addRoom('!other:x', members: [_alice, _bob]);
      client.member('!other:x', _alice, displayName: 'Alice');
      client.member('!other:x', _bob, displayName: 'Bob');
    });

    Future<void> openInvite(WidgetTester tester) => pump(
      tester,
      const InvitePeopleDialog(
        roomId: _room,
        roomName: 'Lobby',
        isSpace: false,
      ),
    );

    // Nearly everybody somebody wants to invite is already in a room with
    // them, and their id is sitting in local state.
    testWidgets('offers people from other rooms as a name is typed', (
      tester,
    ) async {
      await openInvite(tester);
      expect(find.byKey(const Key('invite_suggestion_$_alice')), findsNothing);

      await tester.enterText(find.byType(TextField), 'ali');
      await settle(tester);
      expect(
        find.byKey(const Key('invite_suggestion_$_alice')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('invite_suggestion_$_bob')), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('invite_suggestion_$_alice')),
          matching: find.text('Invite'),
        ),
      );
      await settle(tester);

      expect(client.calls, ['invite $_room $_alice']);
      expect(find.byKey(const Key('invite_result_$_alice')), findsOneWidget);
      expect(find.text('Invited'), findsOneWidget);
      // And no longer offered: they have an invitation now.
      await tester.enterText(find.byType(TextField), 'ali');
      await settle(tester);
      expect(find.byKey(const Key('invite_suggestion_$_alice')), findsNothing);
    });

    testWidgets('Enter on a name that can only mean one person invites them', (
      tester,
    ) async {
      await openInvite(tester);

      await tester.enterText(find.byType(TextField), 'bob');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      expect(client.calls, ['invite $_room $_bob']);
    });

    testWidgets('the field still takes any id', (tester) async {
      await openInvite(tester);

      await tester.enterText(find.byType(TextField), '@stranger:far.away');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      expect(client.calls, ['invite $_room @stranger:far.away']);
    });

    testWidgets('a refused invitation says why and can be tried again', (
      tester,
    ) async {
      await openInvite(tester);
      client.refuse['invite'] = FakeMatrixClient.forbidden();

      await tester.enterText(find.byType(TextField), '@stranger:far.away');
      await tester.pump();
      await tester.tap(find.text('Invite'));
      await settle(tester);
      expect(find.text('You may not invite people here.'), findsOneWidget);

      client.refuse.clear();
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Invited'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('trying again leaves the next one in the field', (
      tester,
    ) async {
      await openInvite(tester);
      client.refuse['invite'] = FakeMatrixClient.forbidden();
      await tester.enterText(find.byType(TextField), '@stranger:far.away');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      client.refuse.clear();
      await tester.enterText(find.byType(TextField), '@other:far.away');
      await tester.pump();
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Invited'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '@other:far.away',
      );

      // Once more is not a second invitation.
      client.calls.clear();
      await tester.enterText(find.byType(TextField), '@stranger:far.away');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(client.calls, isEmpty);
      expect(find.text('Invited'), findsOneWidget);
    });

    testWidgets('somebody already here is not blamed on permissions', (
      tester,
    ) async {
      await openInvite(tester);
      client.refuse['invite'] = FakeMatrixClient.forbidden(
        '@stranger:far.away is already in the room.',
      );
      await tester.enterText(find.byType(TextField), '@stranger:far.away');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(find.text('Already here or invited.'), findsOneWidget);
    });

    testWidgets('Enter does not take the one left over for the one meant', (
      tester,
    ) async {
      client.addRoom('!third:x', members: ['@alina:example.org']);
      client.member('!third:x', '@alina:example.org', displayName: 'Alina');
      await openInvite(tester);
      client.refuse['invite'] = FakeMatrixClient.forbidden();
      await tester.enterText(find.byType(TextField), 'alice');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(client.calls, ['invite $_room $_alice']);

      client.refuse.clear();
      client.calls.clear();
      await tester.enterText(find.byType(TextField), 'ali');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(client.calls, isEmpty);
    });

    testWidgets('something that is neither is still explained', (tester) async {
      await openInvite(tester);

      await tester.enterText(find.byType(TextField), 'nobody at all');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);

      expect(client.calls, isEmpty);
      expect(find.textContaining('A user ID starts with @'), findsOneWidget);
    });
  });

  // No room for the pages beside the list of them.
  testWidgets('on a phone the pages are opened from a list', (tester) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    client.addRoom(_space, name: 'Games', space: true, levels: {_me: 100});
    await pump(tester, const RoomManageDialog(roomId: _space));
    tester.view.physicalSize = const Size(360, 660);
    await settle(tester);

    expect(find.text('Space settings'), findsOneWidget);
    expect(find.text('Leave space…'), findsOneWidget);
    for (final section in [
      RoomManageSection.general,
      RoomManageSection.access,
      RoomManageSection.members,
      RoomManageSection.permissions,
    ]) {
      await turnTo(tester, section);
      expect(find.text(section.label), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('room_manage_back')));
      await settle(tester);
    }
    expect(find.text('Space settings'), findsOneWidget);
  });

  testWidgets('the mute buttons fit a small phone with large text', (
    tester,
  ) async {
    debugPhoneLayoutEverywhere = true;
    addTearDown(() => debugPhoneLayoutEverywhere = false);
    client.addRoom(_room, members: [_alice]);
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        _alice: [_room],
      },
    );
    await pump(
      tester,
      const MediaQuery(
        data: MediaQueryData(
          size: Size(320, 640),
          textScaler: TextScaler.linear(1.5),
        ),
        child: RoomManageDialog(roomId: _room),
      ),
    );
    tester.view.physicalSize = const Size(320, 640);
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Mute for')).width, greaterThan(40));
  });

  // The page covers the app, and with it a notice shown there.
  testWidgets('on a phone going to another chat closes it', (tester) async {
    client.addRoom(_space, name: 'Games', space: true, levels: {_me: 100});
    client.addRoom(_room, name: 'Lobby');
    late BuildContext app;
    await pump(
      tester,
      Builder(
        builder: (context) {
          app = context;
          return const SizedBox();
        },
      ),
    );
    tester.view.physicalSize = const Size(400, 800);
    unawaited(RoomManageDialog.show(app, _space));
    await settle(tester);
    expect(find.byKey(const Key('room_manage_title')), findsOneWidget);

    openRoomIn(ProviderScope.containerOf(app), _room);
    await settle(tester);
    expect(find.byKey(const Key('room_manage_title')), findsNothing);

    // The same one again, which changes no selection, and with a question
    // still open.
    unawaited(RoomManageDialog.show(app, _space));
    await settle(tester);
    final leave = find.byKey(const Key('room_manage_leave'));
    await tester.ensureVisible(leave);
    await tester.tap(leave);
    await settle(tester);
    expect(find.byKey(const Key('confirm_action')), findsOneWidget);
    openRoomIn(ProviderScope.containerOf(app), _room);
    await settle(tester);
    expect(find.byKey(const Key('confirm_action')), findsNothing);
    expect(find.byKey(const Key('room_manage_title')), findsNothing);

    // Not with something typed, which would be lost.
    unawaited(RoomManageDialog.show(app, _space));
    await settle(tester);
    await turnTo(tester, RoomManageSection.general);
    await tester.enterText(find.byKey(const Key('room_manage_name')), 'Play');
    await tester.pump();
    await tester.tap(find.byKey(const Key('room_manage_back')));
    await settle(tester);
    openRoomIn(ProviderScope.containerOf(app), _room);
    await settle(tester);
    expect(find.text('Play'), findsOneWidget);
    expect(find.textContaining('open behind this page'), findsOneWidget);
    await tester.tap(find.byKey(const Key('room_manage_discard')));
    await settle(tester);
    expect(find.byKey(const Key('room_manage_title')), findsNothing);
  });

  for (final phone in [true, false]) {
    testWidgets('a refused upgrade is said in the dialog, phone: $phone', (
      tester,
    ) async {
      debugPhoneLayoutEverywhere = phone;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      client.addRoom(_space, name: 'Games', space: true, levels: {_me: 100});
      client.refuse['upgrade'] = FakeMatrixClient.forbidden();
      await pump(tester, const RoomManageDialog(roomId: _space));
      if (phone) tester.view.physicalSize = const Size(360, 660);
      await settle(tester);
      await turnTo(tester, RoomManageSection.general);
      await tester.tap(find.text('More'));
      await settle(tester);
      final upgrade = find.byKey(const Key('room_manage_upgrade'));
      await tester.ensureVisible(upgrade);
      await tester.tap(upgrade);
      await settle(tester);
      await tester.tap(find.byKey(const Key('room_upgrade_confirm')));
      await settle(tester);

      expect(
        find.descendant(
          of: find.byType(RoomManageDialog),
          matching: find.textContaining('Could not upgrade'),
        ),
        findsOneWidget,
      );
    });
  }
}

/// Lets the sync tick's debounce, the member fetch and any dialog animation
/// run out.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}
