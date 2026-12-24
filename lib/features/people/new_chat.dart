// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:matrix/matrix.dart' as mx show Visibility;

import '../../core/matrix/group_chats.dart';
import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../common/context_card.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../common/notice.dart';
import '../notifications/push_routes.dart';
import '../phone/phone_layout.dart';
import '../phone/phone_sheet.dart';
import '../rooms/room_members.dart';
import '../settings/settings_screen.dart';
import '../settings/widgets/settings_dialog.dart';
import '../spaces/space_summary.dart';
import '../spaces/widgets/create_room_dialog.dart';
import '../spaces/widgets/invite_people_dialog.dart';
import 'person_actions.dart';

/// What the plus in Home offers, under the button that [context] belongs to.
Future<void> showNewChatMenu(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  return showContextCard<void>(
    context,
    width: 252,
    at: box == null || !box.hasSize
        ? null
        : box.localToGlobal(box.size.bottomLeft(const Offset(0, 6))),
    builder: (_) => ContextMenuCard(
      actions: [
        CardAction(
          key: const Key('new_chat_message'),
          label: l10n.newMessage,
          detail: l10n.onePersonOrGroup,
          icon: Icons.chat_bubble_outline,
          onTap: () => showNewMessage(context),
        ),
        CardAction(
          key: const Key('new_chat_room'),
          label: l10n.createRoom,
          detail: l10n.createRoomDetail,
          icon: Icons.tag,
          onTap: () => CreateRoomDialog.show(context, kind: CreateKind.room),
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
  if (isPhoneLayout(context)) {
    return showPhoneSheet<void>(
      context,
      tall: true,
      builder: (_) => FloatingSettingsTheme(child: NewMessage(host: host)),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => NewMessage(host: host),
  );
}

/// Makes a group chat and invites [people] to it.
///
/// Always private and encrypted. Everybody in it may invite others and change
/// its name and picture; removing somebody takes the person who made it.
///
/// The invitations are sent one by one, after the room is there: a homeserver
/// refuses the whole room when one of the ids it is created with is wrong.
/// Those that failed come back with the reason.
Future<({String roomId, Map<KnownPerson, Object> failed})> createGroupChat(
  Client client, {
  required String name,
  required List<KnownPerson> people,
}) async {
  final roomId = await client.createRoom(
    name: name.isEmpty ? null : name,
    visibility: mx.Visibility.private,
    preset: CreateRoomPreset.privateChat,
    initialState: [
      StateEvent(
        type: EventTypes.Encryption,
        content: {'algorithm': Client.supportedGroupEncryptionAlgorithms.first},
      ),
      StateEvent(type: kGroupChatType, content: {...kGroupChatContent}),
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
  final failed = <KnownPerson, Object>{};
  for (final person in people) {
    try {
      await _invite(client, roomId, person.userId);
    } catch (error) {
      failed[person] = error;
    }
  }
  return (roomId: roomId, failed: failed);
}

/// Invites [userId], waiting when the homeserver says that these are too many
/// at once: a larger group runs into that.
Future<void> _invite(Client client, String roomId, String userId) async {
  for (var tries = 1; ; tries++) {
    try {
      return await client.inviteUser(roomId, userId);
    } on MatrixException catch (error) {
      final wait = error.retryAfterMs;
      if (wait == null || wait > 30000 || tries == 5) rethrow;
      await Future<void>.delayed(Duration(milliseconds: wait));
    }
  }
}

class NewMessage extends ConsumerStatefulWidget {
  const NewMessage({super.key, required this.host});

  /// Outlives this dialog, for what comes after it.
  final BuildContext host;

  @override
  ConsumerState<NewMessage> createState() => _NewMessageState();
}

class _NewMessageState extends ConsumerState<NewMessage> {
  final _query = TextEditingController();
  final _name = TextEditingController();
  late final _queryFocus = FocusNode(onKeyEvent: _onKey)
    ..addListener(_focusChanged);

  /// As of when this opened: too much to go through with every sync.
  late final _known = peopleToMessage(ref.read(clientProvider));

  /// In the order they were picked, by user id.
  final _picked = <String, KnownPerson>{};

  bool _busy = false;
  String? _error;

  bool get _isGroup => _picked.length > 1;

  /// Not with a name still in the search field: that person would be left out
  /// without a word.
  bool get _canGo => !_busy && _picked.isNotEmpty && _query.text.trim().isEmpty;

  @override
  void dispose() {
    _query.dispose();
    _name.dispose();
    _queryFocus
      ..removeListener(_focusChanged)
      ..dispose();
    super.dispose();
  }

  void _focusChanged() => setState(() {});

  /// Backspace in the empty field takes the last person out again.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.backspace ||
        _query.text.isNotEmpty ||
        _picked.isEmpty ||
        _busy) {
      return KeyEventResult.ignored;
    }
    setState(() => _picked.remove(_picked.keys.last));
    return KeyEventResult.handled;
  }

  void _toggle(KnownPerson person) {
    if (_busy) return;
    setState(() {
      if (_picked.remove(person.userId) == null) {
        _picked[person.userId] = person;
      }
      _query.clear();
      _error = null;
    });
  }

  /// Somebody not known here whose whole id was typed.
  KnownPerson? _stranger(List<KnownPerson> people) {
    final typed = _query.text.trim();
    if (InvitePeopleDialog.validateUserId(typed) != null ||
        typed == ref.read(clientProvider).userID ||
        people.any((person) => person.userId == typed)) {
      return null;
    }
    return KnownPerson(userId: typed, name: typed, avatarMxc: null);
  }

  /// Enter in the search field: takes the only match, or goes on once
  /// somebody is picked and nothing is typed.
  void _submit(List<KnownPerson> offered) {
    if (_query.text.trim().isEmpty) {
      unawaited(_go());
      return;
    }
    // Counting those already picked: the other of two matches is not who was
    // meant.
    final typed = _query.text.trim();
    final meant =
        offered.where((person) => person.userId == typed).firstOrNull ??
        (offered.length == 1 ? offered.single : null);
    if (meant != null && !_picked.containsKey(meant.userId)) _toggle(meant);
    _queryFocus.requestFocus();
  }

  Future<void> _go() async {
    if (!_canGo) return;
    final host = widget.host;
    if (!_isGroup) {
      Navigator.of(context).pop();
      if (host.mounted) await messagePerson(host, _picked.keys.single);
      return;
    }
    // A group is never made without encryption, and this client could not read
    // or write in one with it.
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
      final (:roomId, :failed) = await createGroupChat(
        client,
        name: _name.text.trim(),
        people: _picked.values.toList(),
      );
      await _arrived(client, roomId);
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
  Widget build(BuildContext context) => UnsavedInput(
    unsaved: () => _busy || _picked.isNotEmpty,
    child: _content(context),
  );

  Widget _content(BuildContext context) {
    final phone = isPhoneLayout(context);
    final people = peopleMatching(_known, _query.text);
    final offered = [...people, ?_stranger(people)];
    final title = _isGroup ? l10n.newGroup : l10n.newMessage;
    final go = FilledButton(
      key: const Key('new_message_go'),
      onPressed: _canGo ? _go : null,
      style: phone
          ? FilledButton.styleFrom(minimumSize: const Size.fromHeight(48))
          : null,
      child: _busy
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(_isGroup ? l10n.createGroup : l10n.openChat),
    );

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
            itemBuilder: (context, index) => _PersonRow(
              person: offered[index],
              picked: _picked.containsKey(offered[index].userId),
              onTap: () => _toggle(offered[index]),
            ),
          );
    final name = SettingsField(
      fieldKey: const Key('new_message_name'),
      label: l10n.groupNameOptional,
      hint: [for (final person in _picked.values) person.name].join(', '),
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

    if (phone) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The keyboard leaves a small phone little more than the list
            // of people needs.
            final tight = constraints.maxHeight < context.text.sized(420);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                if (!tight)
                  Text(
                    title,
                    style: context.text.title.copyWith(
                      fontSize: context.text.sized(18),
                      fontWeight: FontWeight.w700,
                      color: context.colors.textHeader,
                    ),
                  ),
                _field(context, offered, maxHeight: tight ? 62 : 96),
                Expanded(child: list),
                if (_isGroup && !(tight && _queryFocus.hasFocus)) name,
                ?error,
                go,
              ],
            );
          },
        ),
      );
    }
    return SettingsDialog(
      width: 440,
      title: title,
      scrolls: false,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        go,
      ],
      children: [
        _field(context, offered),
        Flexible(
          child: SizedBox(height: _isGroup ? 196 : 276, child: list),
        ),
        if (_isGroup) name,
        ?error,
      ],
    );
  }

  /// Who is picked, and the text field to find more people with.
  Widget _field(
    BuildContext context,
    List<KnownPerson> offered, {
    double maxHeight = 96,
  }) => GestureDetector(
    onTap: _queryFocus.requestFocus,
    child: InputDecorator(
      isFocused: _queryFocus.hasFocus,
      decoration: settingsFieldDecoration(context),
      child: ConstrainedBox(
        // Many people scroll here instead of pushing the list away.
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          reverse: true,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final person in _picked.values)
                _PickedChip(person: person, onTap: () => _toggle(person)),
              SizedBox(
                width: 150,
                child: TextField(
                  key: const Key('new_message_query'),
                  controller: _query,
                  focusNode: _queryFocus,
                  autofocus: true,
                  enabled: !_busy,
                  style: context.text.inputText,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    contentPadding: EdgeInsets.zero,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    hintText: l10n.nameUserID,
                    hintStyle: context.text.inputText.copyWith(
                      color: context.colors.textMuted,
                    ),
                  ),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _submit(offered),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Waits until sync has brought the room just made, so that it opens as the
/// group chat it is. Not for ever: it opens either way.
Future<void> _arrived(Client client, String roomId) async {
  bool here() {
    final room = client.getRoomById(roomId);
    return room != null && isGroupChat(room);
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

class _PickedChip extends StatelessWidget {
  const _PickedChip({required this.person, required this.onTap});

  final KnownPerson person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: l10n.removePersonName(person.name),
      excludeSemantics: true,
      child: Hoverable(
        key: Key('new_message_picked_${person.userId}'),
        onTap: onTap,
        builder: (context, hovered) => Container(
          height: 28,
          padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: hovered ? 0.2 : 0.12),
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              MxAvatar(
                name: person.name,
                seed: person.userId,
                mxcUri: person.avatarMxc,
                size: 20,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  person.name,
                  style: context.text.messageBody.copyWith(
                    fontSize: context.text.sized(13),
                    fontWeight: FontWeight.w500,
                    color: colors.textHeader,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(Icons.close, size: 13, color: colors.textHeader),
            ],
          ),
        ),
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.person,
    required this.picked,
    required this.onTap,
  });

  final KnownPerson person;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: picked,
      child: Hoverable(
        key: Key('new_message_person_${person.userId}'),
        onTap: onTap,
        focusable: true,
        builder: (context, hovered) => Container(
          height: (isPhoneLayout(context) ? 14 : 8) + context.text.sized(38),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: ShapeDecoration(
            color: hovered ? colors.listItemHover : null,
            shape: context.shapes.row(),
          ),
          child: Row(
            spacing: 12,
            children: [
              MxAvatar(
                name: person.name,
                seed: person.userId,
                mxcUri: person.avatarMxc,
                size: 32,
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      person.name,
                      style: context.text.messageBody.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.textHeader,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // Two people can share a name.
                    if (person.userId != person.name)
                      Text(
                        person.userId,
                        style: context.text.timestamp.copyWith(
                          color: colors.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: picked ? colors.textHeader : null,
                  border: Border.all(
                    color: picked ? colors.textHeader : colors.textMuted,
                    width: 1.5,
                  ),
                ),
                child: picked
                    ? Icon(Icons.check, size: 14, color: colors.floatingSurface)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
