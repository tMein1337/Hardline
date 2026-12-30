// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:matrix/matrix.dart' as mx show Visibility;

import '../../core/matrix/group_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../common/context_card.dart';
import '../common/notice.dart';
import '../notifications/push_routes.dart';
import '../rooms/directory/explore_rooms_card.dart';
import '../rooms/directory/room_directory.dart';
import '../rooms/room_members.dart';
import '../settings/widgets/settings_dialog.dart';
import '../spaces/space_summary.dart';
import '../spaces/widgets/create_room_dialog.dart';
import '../spaces/widgets/invite_people_dialog.dart';
import '../voice/matrix_rtc_membership.dart';
import 'people_picker.dart';
import 'person_actions.dart';
import 'plain_chat.dart';
import 'starting_groups.dart';

/// What the plus above the rooms of [spaceId] is called.
String newChatMenuLabel(String spaceId) =>
    spaceId == kHomeSpaceId ? l10n.newMessageOrRoom : l10n.createOrJoinRoom;

/// What the plus above the rooms of [spaceId] offers, under the button that
/// [context] belongs to: rooms only, spaces have the plus in the dock.
///
/// In a space, [spaceName], the new room goes into it.
Future<void> showNewChatMenu(
  BuildContext context, {
  required String spaceId,
  String? spaceName,
}) {
  // The button goes when a sync takes the right to add rooms while the menu is
  // open: what is picked opens from the navigator instead.
  final host = Navigator.of(context, rootNavigator: true).context;
  final box = context.findRenderObject() as RenderBox?;
  return showContextCard<void>(
    context,
    width: 252,
    at: box == null || !box.hasSize
        ? null
        : box.localToGlobal(box.size.bottomLeft(const Offset(0, 6))),
    builder: (_) => ContextMenuCard(
      actions: [
        if (spaceId == kHomeSpaceId)
          CardAction(
            key: const Key('new_chat_message'),
            label: l10n.newMessage,
            detail: l10n.onePersonOrGroup,
            icon: Icons.chat_bubble_outline,
            onTap: () => showNewMessage(host),
          ),
        CardAction(
          key: const Key('new_chat_room'),
          label: l10n.createRoom,
          detail: spaceName == null
              ? l10n.createRoomDetail
              : l10n.createRoomInSpace(spaceName),
          icon: Icons.tag,
          onTap: () => CreateRoomDialog.show(
            host,
            kind: CreateKind.room,
            parentSpaceId: spaceId.startsWith('@') ? null : spaceId,
          ),
        ),
        kContextDivider,
        CardAction(
          key: const Key('new_chat_join'),
          label: l10n.joinRoom,
          detail: l10n.joinRoomDetail,
          icon: Icons.travel_explore,
          onTap: () => showExploreRoomsCard(host, kind: DirectoryKind.rooms),
        ),
      ],
    ),
  );
}

/// Picks who to write to: one person opens the direct chat with them, more
/// make a group chat.
Future<void> showNewMessage(BuildContext context) {
  // What was picked is acted on once this has closed, and a refused invitation
  // is shown then too.
  final host = Navigator.of(context, rootNavigator: true).context;
  return showPeoplePicker(context, builder: (_) => NewMessage(host: host));
}

/// Makes a group chat and invites [people] to it.
///
/// Always private, and encrypted unless the homeserver refuses that: whether it
/// is comes back too. Everybody in it may invite others and change its name and
/// picture; removing somebody takes the person who made it.
///
/// The invitations are sent one by one, after the room is there: a homeserver
/// refuses the whole room when one of the ids it is created with is wrong.
/// Those that failed come back with the reason.
///
/// Until it is known here to be encrypted, nobody can write in it.
Future<({String roomId, bool encrypted, Map<KnownPerson, Object> failed})>
createGroupChat(
  ProviderContainer providers, {
  required String name,
  required List<KnownPerson> people,
}) async {
  final client = providers.read(clientProvider);
  // Now: signed out meanwhile, the client has none.
  final account = client.userID;
  final starting = providers.read(startingGroupsProvider.notifier);
  final asked = starting.ask(client);
  Future<String> create({required bool encrypted}) => client.createRoom(
    name: name.isEmpty ? null : name,
    visibility: mx.Visibility.private,
    preset: CreateRoomPreset.privateChat,
    initialState: [
      if (encrypted)
        StateEvent(type: EventTypes.Encryption, content: _encryption),
      StateEvent(
        type: kGroupChatType,
        content: {...kGroupChatContent, kGroupRequestKey: asked.request},
      ),
    ],
    powerLevelContentOverride: {
      'invite': 0,
      // Whoever starts a call rings the others, which mentions the room.
      'notifications': {'room': 0},
      'events': {
        ...kNewRoomEventLevels,
        EventTypes.RoomName: 0,
        // Name and topic are edited together, see RoomCapabilities.
        EventTypes.RoomTopic: 0,
        EventTypes.RoomAvatar: 0,
        kGroupChatType: 100,
      },
    },
  );
  // Unencrypted, the group can be written in once it says so.
  Future<bool> encrypt(String roomId) async {
    final encrypted = await _encrypt(client, roomId);
    if (!encrypted) {
      providers.read(plainChatsProvider.notifier).add((
        account: account,
        roomId: roomId,
      ), PlainChatReason.homeserver);
      starting.plain(roomId);
    }
    return encrypted;
  }

  final String roomId;
  try {
    // Refused with the encryption, it may be made without: whether it can have
    // that is asked below.
    roomId = await create(encrypted: true).onError<MatrixException>(
      (_, _) => create(encrypted: false),
      test: _isRefusal,
    );
  } catch (error) {
    if (error is MatrixException &&
        (_isRefusal(error) || error.error != MatrixError.M_UNKNOWN)) {
      // It says that there is no room.
      starting.refused(asked);
    } else {
      // The room may be there all the same. This try has failed by then.
      unawaited(
        starting.lost(client, asked).then((roomId) async {
          if (roomId != null) await _giveUp(client, roomId, encrypt);
        }),
      );
    }
    rethrow;
  }
  starting.made(asked, roomId);
  final bool encrypted;
  try {
    encrypted = await encrypt(roomId);
  } catch (_) {
    // Whether it is encrypted is not known. Nobody is in it yet, and the next
    // try makes another.
    unawaited(_giveUp(client, roomId, encrypt));
    rethrow;
  }
  final failed = <KnownPerson, Object>{};
  for (final person in people) {
    try {
      await inviteWhenAllowed(client, roomId, person.userId);
    } catch (error) {
      failed[person] = error;
    }
  }
  return (roomId: roomId, encrypted: encrypted, failed: failed);
}

/// Leaves the empty [roomId]. If that fails too, again once the homeserver is
/// back, but not for ever when it says no.
///
/// One that is used by then is kept, and [encrypt] is what is tried again.
Future<void> _giveUp(
  Client client,
  String roomId,
  Future<bool> Function(String roomId) encrypt,
) async {
  bool used() {
    final room = client.getRoomById(roomId);
    if (room == null) return false;
    final people =
        (room.summary.mJoinedMemberCount ?? 0) +
        (room.summary.mInvitedMemberCount ?? 0);
    return people > 1 ||
        const {
          EventTypes.Message,
          EventTypes.Encrypted,
          EventTypes.Sticker,
          EventTypes.CallInvite,
          PollEventContent.startType,
        }.contains(room.lastEvent?.type) ||
        // Somebody is in a call there.
        (room.states[kCallMemberEventType]?.values.any(
              (member) => member.content.isNotEmpty,
            ) ??
            false);
  }

  var left = false;
  var refusals = 0;
  for (var tries = 1; refusals < 10; tries++) {
    try {
      if (!left && used()) {
        await encrypt(roomId);
        return;
      }
      if (!left) await _answer(() => client.leaveRoom(roomId));
      left = true;
      await _answer(() => client.forgetRoom(roomId));
      return;
    } catch (error) {
      debugPrint('Giving up the group chat $roomId failed: $error');
      if (error is MatrixException && _isRefusal(error)) refusals++;
    }
    await Future<void>.delayed(Duration(seconds: 15 * min(tries, 10)));
    try {
      await client.onSync.stream.first;
    } catch (_) {
      return;
    }
  }
}

/// Whether the homeserver said no, rather than that something went wrong. It
/// may have a code of its own for it.
bool _isRefusal(MatrixException error) => switch (error.error) {
  MatrixError.M_LIMIT_EXCEEDED || MatrixError.M_UNKNOWN_TOKEN => false,
  MatrixError.M_UNKNOWN =>
    error.raw['errcode'] is String &&
        !const {'M_UNKNOWN', 'M_MISSING_TOKEN'}.contains(error.raw['errcode']),
  _ => true,
};

/// What the homeserver says to [request], which may take it a while each time.
Future<T> _answer<T>(Future<T> Function() request) =>
    waitingOutLimits(() => request().timeout(const Duration(seconds: 20)));

Map<String, Object?> get _encryption => {
  'algorithm': Client.supportedGroupEncryptionAlgorithms.first,
};

/// Makes sure that the homeserver has the room just made encrypted: it may
/// have left that out without a word, and is then asked for it once more.
///
/// False when it refuses, or says yes and still has it unencrypted. Throws when
/// it does not say.
Future<bool> _encrypt(Client client, String roomId) async {
  for (var tries = 1; ; tries++) {
    try {
      if (await _isEncrypted(client, roomId)) return true;
      if (!await _setEncrypted(client, roomId, last: tries == 3)) {
        // It may refuse because it is about to do that by itself.
        await Future<void>.delayed(const Duration(seconds: 2));
        return await _isEncrypted(client, roomId);
      }
      if (await _isEncrypted(client, roomId)) return true;
      if (tries == 3) return false;
    } catch (_) {
      if (tries == 3) rethrow;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  }
}

/// False when the homeserver refuses. Other codes may also stand for something
/// passing, and only counts the [last] time.
Future<bool> _setEncrypted(
  Client client,
  String roomId, {
  required bool last,
}) async {
  try {
    await _answer(
      () => client.setRoomStateWithKey(
        roomId,
        EventTypes.Encryption,
        '',
        _encryption,
      ),
    );
    return true;
  } on MatrixException catch (error) {
    if (error.error == MatrixError.M_FORBIDDEN || last && _isRefusal(error)) {
      return false;
    }
    rethrow;
  }
}

Future<bool> _isEncrypted(Client client, String roomId) async {
  if (client.getRoomById(roomId)?.encrypted ?? false) return true;
  try {
    final content = await _answer(
      () => client.getRoomStateWithKey(roomId, EventTypes.Encryption, ''),
    );
    return content['algorithm'] is String;
  } on MatrixException catch (error) {
    if (error.error == MatrixError.M_NOT_FOUND) return false;
    rethrow;
  }
}

class NewMessage extends ConsumerStatefulWidget {
  const NewMessage({super.key, required this.host});

  /// Outlives this dialog, for what comes after it.
  final BuildContext host;

  @override
  ConsumerState<NewMessage> createState() => _NewMessageState();
}

class _NewMessageState extends ConsumerState<NewMessage> with PeoplePicking {
  final _name = TextEditingController();

  /// As of when this opened: too much to go through with every sync.
  late final _known = peopleToMessage(ref.read(clientProvider));

  bool _busy = false;
  String? _error;

  bool get _isGroup => picked.length > 1;

  @override
  bool get locked => _busy;

  @override
  void onPicking() => _error = null;

  @override
  void onEnter() => unawaited(_go());

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Somebody not known here whose whole id was typed.
  KnownPerson? _stranger(List<KnownPerson> people) {
    final typed = query.text.trim();
    if (InvitePeopleDialog.validateUserId(typed) != null ||
        typed == ref.read(clientProvider).userID ||
        people.any((person) => person.userId == typed)) {
      return null;
    }
    return KnownPerson(userId: typed, name: typed, avatarMxc: null);
  }

  Future<void> _go() async {
    if (!canGo) return;
    final host = widget.host;
    if (!_isGroup) {
      Navigator.of(context).pop();
      final person = picked.values.single;
      if (host.mounted) {
        await messagePerson(
          host,
          person.userId,
          name: person.name,
          avatarMxc: person.avatarMxc,
        );
      }
      return;
    }
    // A group is made with encryption, and this client could not read or write
    // in it.
    if (!ref.read(clientProvider).encryptionEnabled) {
      setState(() => _error = l10n.encryptionUnavailableBuild);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final providers = ProviderScope.containerOf(context, listen: false);
    // While the homeserver takes its time this can be dismissed, or something
    // else can open on top of it.
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final client = providers.read(clientProvider);
    try {
      final (:roomId, :encrypted, :failed) = await createGroupChat(
        providers,
        name: _name.text.trim(),
        people: picked.values.toList(),
      );
      await _arrived(client, roomId, encrypted: encrypted);
      // Another account was switched to meanwhile: the group is in the list of
      // the one that made it.
      bool sameAccount() => identical(providers.read(clientProvider), client);
      Future<void> show() async {
        if (!sameAccount()) return;
        openRoomIn(providers, roomId, spaceId: kHomeSpaceId);
        if (failed.isEmpty || !host.mounted) return;
        final room = client.getRoomById(roomId);
        await InvitePeopleDialog.show(
          host,
          roomId: roomId,
          roomName: room?.shownName() ?? l10n.groupChat,
          isSpace: false,
          failed: failed,
        );
      }

      if (route != null && route.isActive) {
        route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
        if (host.mounted) await show();
      } else if (host.mounted && sameAccount()) {
        // Dismissed: whatever is being done by now is not interrupted.
        Notices.maybeOf(host)?.done(
          failed.isEmpty ? l10n.groupCreated : l10n.groupCreatedNotAll,
          action: NoticeAction(label: l10n.open, onPressed: show),
        );
      }
    } catch (error) {
      final problem = l10n.couldNotStartChat(error);
      if (!mounted || !(route?.isActive ?? false)) {
        if (host.mounted) Notices.maybeOf(host)?.failed(problem);
        return;
      }
      setState(() {
        _busy = false;
        _error = problem;
      });
    }
  }

  @override
  Widget build(BuildContext context) =>
      UnsavedInput(unsaved: () => _busy || hasInput, child: _content(context));

  Widget _content(BuildContext context) {
    final people = peopleMatching(_known, query.text);
    final offered = [...people, ?_stranger(people)];
    final list = offered.isEmpty
        ? Align(
            alignment: Alignment.topLeft,
            child: Text(
              l10n.nobodyByThatName,
              key: const Key('new_message_nobody'),
              style: settingsNoteStyle(context),
            ),
          )
        : ListView.builder(
            key: const Key('new_message_people'),
            padding: EdgeInsets.zero,
            itemCount: offered.length,
            itemBuilder: (context, index) => PersonPickRow(
              key: Key('new_message_person_${offered[index].userId}'),
              person: offered[index],
              picked: picked.containsKey(offered[index].userId),
              onTap: () => toggle(offered[index]),
            ),
          );
    final name = SettingsField(
      fieldKey: const Key('new_message_name'),
      label: l10n.groupNameOptional,
      hint: [for (final person in picked.values) person.name].join(', '),
      controller: _name,
      enabled: !_busy,
      onSubmitted: (_) => _go(),
    );
    final error = switch (_error) {
      null => null,
      final message => Text(
        message,
        key: const Key('new_message_error'),
        style: settingsNoteStyle(
          context,
        ).copyWith(color: context.colors.danger),
      ),
    };

    return PeoplePickerFrame(
      title: _isGroup ? l10n.newGroup : l10n.newMessage,
      field: (maxHeight) => peopleField(
        context,
        name: 'new_message',
        hint: l10n.nameUserID,
        onSubmitted: () => submitQuery(offered),
        maxHeight: maxHeight,
      ),
      list: list,
      listHeight: _isGroup ? 196 : 276,
      extra: _isGroup ? name : null,
      typing: queryFocus.hasFocus,
      error: error,
      onCancel: _busy ? null : () => Navigator.of(context).pop(),
      go: PickerGoButton(
        key: const Key('new_message_go'),
        label: _isGroup ? l10n.createGroup : l10n.openChat,
        busy: _busy,
        onPressed: canGo ? _go : null,
      ),
    );
  }
}

/// Waits until sync has brought the room just made, so that it opens as the
/// group chat it is, and [encrypted] if it is. Not for ever: it opens either
/// way.
Future<void> _arrived(
  Client client,
  String roomId, {
  required bool encrypted,
}) async {
  bool here() {
    final room = client.getRoomById(roomId);
    return room != null && isGroupChat(room) && (room.encrypted || !encrypted);
  }

  if (here()) return;
  try {
    await client.onSync.stream
        .firstWhere((_) => here())
        .timeout(const Duration(seconds: 10));
  } catch (error) {
    // The group is made: whatever went wrong here must not read as if it
    // were not, or it would be made a second time.
    debugPrint('Waiting for the group chat $roomId failed: $error');
  }
}
