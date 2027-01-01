// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/hardline_client.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../../common/notice.dart';
import '../../notifications/push_routes.dart';
import '../../people/people_picker.dart';
import '../../phone/phone_layout.dart';
import '../../rooms/room_members.dart';
import '../../settings/identity_server.dart';
import '../../settings/widgets/identity_server_ui.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../common/emoji_text.dart';

/// Invites people to a room or a space: several are picked, then all of them
/// are invited at once.
///
/// The list has everybody this account already knows, and there is no search
/// beyond that, which is a real limitation rather than a simplification: the
/// user directory would let somebody be found by name, but it is a
/// per-homeserver feature that many deployments disable, and a search that
/// silently returns nothing on half of them is worse than a field that says
/// what it wants. It takes any user id, and any email address.
class InvitePeopleDialog extends ConsumerStatefulWidget {
  const InvitePeopleDialog({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.isSpace,
    this.failed = const {},
  });

  final String roomId;
  final String roomName;
  final bool isSpace;

  /// Invitations that already went wrong, and why: shown in place of the
  /// list of people, to be tried again.
  final Map<KnownPerson, Object> failed;

  static Future<void> show(
    BuildContext context, {
    required String roomId,
    required String roomName,
    required bool isSpace,
    Map<KnownPerson, Object> failed = const {},
  }) => showPeoplePicker(
    context,
    builder: (_) => InvitePeopleDialog(
      roomId: roomId,
      roomName: roomName,
      isSpace: isSpace,
      failed: failed,
    ),
  );

  /// Whether [value] is shaped like a user id.
  ///
  /// Shallow on purpose. `@name:server` is the shape; whether that person
  /// exists is the homeserver's to answer, and it is the only thing that can.
  static String? validateUserId(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return l10n.enterUserID;
    if (!trimmed.startsWith('@')) {
      return l10n.userIDStartsExample;
    }
    if (!trimmed.contains(':')) {
      return l10n.userIDNeedsServer;
    }
    return null;
  }

  /// Whether [text] is an email address rather than a Matrix ID.
  static bool looksLikeEmail(String text) =>
      RegExp(r'^[^@\s:]+@[^@\s:]+\.[^@\s:]+$').hasMatch(text.trim());

  @override
  ConsumerState<InvitePeopleDialog> createState() => _InvitePeopleDialogState();
}

class _InvitePeopleDialogState extends ConsumerState<InvitePeopleDialog>
    with PeoplePicking {
  /// As of when this opened: too much to go through with every sync.
  late final _known = peopleToMessage(ref.read(clientProvider));

  /// The invitations that did not work, by user id or email address.
  late var _failed = {
    for (final MapEntry(key: person, value: error) in widget.failed.entries)
      person.userId: (person: person, error: error),
  };

  /// How many did.
  int _sent = 0;

  bool _busy = false;

  @override
  bool get locked => _busy;

  @override
  void onEnter() => unawaited(_go());

  Future<void> _go() async {
    if (canGo) await _invite(picked.values.toList());
  }

  /// Invites [people] one after the other. Closes once nobody is left who
  /// could not be invited.
  ///
  /// Goes on when this is dismissed meanwhile: they were asked for. How it
  /// went is then said in a notice.
  Future<void> _invite(List<KnownPerson> people) async {
    if (_busy) return;
    setState(() => _busy = true);
    final providers = ProviderScope.containerOf(context, listen: false);
    final client = providers.read(clientProvider);
    final navigator = Navigator.of(context);
    final host = Navigator.of(context, rootNavigator: true).context;
    final route = ModalRoute.of(context);
    bool open() => mounted && (route?.isActive ?? false);

    bool byEmail(KnownPerson person) =>
        InvitePeopleDialog.looksLikeEmail(person.userId);

    // Only for email addresses, and only once they are reached: nobody else
    // waits for the identity server or fails with it.
    IdentityServerSession? session;
    String? noSession;
    late final opened = () async {
      // Not as another account that was switched to meanwhile.
      if (!host.mounted || !identical(providers.read(clientProvider), client)) {
        noSession = l10n.notEverybodyInvited;
        return;
      }
      // Its terms are asked for even when this was dismissed meanwhile.
      session = await openIdentitySession(
        host,
        providers,
        onProblem: (text) => noSession = text,
      );
    }();

    final failed = <KnownPerson, Object>{};
    final invited = <String>[];
    for (final person in [
      ...people.where((person) => !byEmail(person)),
      ...people.where(byEmail),
    ]) {
      try {
        // A room that is gone must not read as "invited".
        if (roomToShow(client, widget.roomId) == null) {
          throw StateError(l10n.roomNoLongerHere);
        }
        if (byEmail(person)) {
          await opened;
          final emails = session;
          if (emails == null) {
            failed[person] = noSession ?? l10n.identityTermsNotAccepted;
            continue;
          }
          // To the account the address belongs to, when the server knows one.
          // Otherwise an email carries the invitation until it is registered.
          final userId = await emails.lookupEmail(person.userId);
          userId != null
              ? await inviteWhenAllowed(client, widget.roomId, userId)
              : await waitingOutLimits(
                  () => emails.inviteEmail(widget.roomId, person.userId),
                );
        } else {
          await inviteWhenAllowed(client, widget.roomId, person.userId);
        }
        invited.add(person.userId);
      } catch (error) {
        failed[person] = error;
      }
    }
    final sent = _sent + invited.length;
    final left = {
      for (final MapEntry(key: id, value: failure) in _failed.entries)
        if (!invited.contains(id)) id: failure,
      for (final MapEntry(key: person, value: error) in failed.entries)
        person.userId: (person: person, error: error),
    };

    if (open()) {
      if (left.isEmpty) {
        // What is on screen stays as it is while this closes.
        route!.isCurrent ? navigator.pop() : navigator.removeRoute(route);
        if (host.mounted) Notices.maybeOf(host)?.done(l10n.invitedCount(sent));
        return;
      }
      setState(() {
        _busy = false;
        _sent = sent;
        _failed = left;
        picked.clear();
      });
      return;
    }
    if (!host.mounted) return;
    final notices = Notices.maybeOf(host);
    if (left.isEmpty) {
      notices?.done(l10n.invitedCount(sent));
      return;
    }
    notices?.failed(
      l10n.notEverybodyInvited,
      action: NoticeAction(
        label: l10n.open,
        onPressed: () {
          // Not from another account that was switched to meanwhile.
          if (!host.mounted ||
              !identical(providers.read(clientProvider), client)) {
            return;
          }
          InvitePeopleDialog.show(
            host,
            roomId: widget.roomId,
            roomName: widget.roomName,
            isSpace: widget.isSpace,
            failed: {
              for (final (:person, :error) in left.values) person: error,
            },
          );
        },
      ),
    );
  }

  String _describe(Object error) {
    final text = error.toString();
    // The server's words first: it answers these with M_FORBIDDEN as well,
    // which on its own would read as this account not being allowed to.
    if (text.contains('banned')) return l10n.bannedLiftFirst;
    if (text.contains('already in the room') || text.contains('M_BAD_STATE')) {
      return l10n.alreadyHereAlreadyInvited;
    }
    if (text.contains('M_FORBIDDEN')) return l10n.notAllowedMayNot;
    if (text.contains('not a valid user')) return l10n.noSuchUserServer;
    return text;
  }

  /// Somebody not known here whose whole id or email address was typed.
  KnownPerson? _stranger(Iterable<String> listed) {
    final typed = query.text.trim();
    if (!InvitePeopleDialog.looksLikeEmail(typed) &&
            InvitePeopleDialog.validateUserId(typed) != null ||
        typed == ref.read(clientProvider).userID ||
        listed.contains(typed)) {
      return null;
    }
    return KnownPerson(userId: typed, name: typed, avatarMxc: null);
  }

  @override
  Widget build(BuildContext context) => UnsavedInput(
    unsaved: () => _busy || hasInput || _failed.isNotEmpty,
    child: _failed.isNotEmpty ? _failures(context) : _picker(context),
  );

  Widget _picker(BuildContext context) {
    final members = ref.watch(roomMembersProvider(widget.roomId));
    // The full list arrives a little later, and may have somebody in it who
    // was picked meanwhile.
    ref.listen(roomMembersProvider(widget.roomId), (_, now) {
      final left = invitablePeople(picked.values.toList(), now);
      if (_busy || left.length == picked.length) return;
      setState(
        () => picked
          ..clear()
          ..addAll({for (final person in left) person.userId: person}),
      );
    });
    // Who asked to join is waiting for this, and may share no other room with
    // this account.
    final asking = members.standing(MemberStanding.knocking);
    final askingIds = {for (final member in asking) member.userId};
    final people = peopleMatching([
      for (final member in asking)
        KnownPerson(
          userId: member.userId,
          name: member.name,
          avatarMxc: member.avatarMxc,
        ),
      for (final person in invitablePeople(_known, members))
        if (!askingIds.contains(person.userId)) person,
    ], query.text);
    // Who is here already is only of interest when looked for: otherwise the
    // person seems to be unknown.
    final here = query.text.trim().isEmpty
        ? const <RoomMember>[]
        : [
            for (final member in members.matching(query.text).members)
              if (member.standing != MemberStanding.knocking) member,
          ];
    final stranger = _stranger([
      for (final person in people) person.userId,
      for (final member in here) member.userId,
    ]);
    final offered = [...people, ?stranger];

    return PeoplePickerFrame(
      title: l10n.inviteRoomName(widget.roomName),
      field: (maxHeight) => peopleField(
        context,
        name: 'invite',
        hint: l10n.nameUserIDEmail,
        inputWidth: 200,
        onSubmitted: () =>
            submitQuery(offered, matches: offered.length + here.length),
        maxHeight: maxHeight,
      ),
      list: offered.isEmpty && here.isEmpty
          ? Align(
              alignment: Alignment.topLeft,
              child: Text(
                l10n.nobodyByThatNameInvite,
                key: const Key('invite_nobody'),
                style: settingsNoteStyle(context),
              ),
            )
          : ListView.builder(
              key: const Key('invite_people'),
              padding: EdgeInsets.zero,
              itemCount: offered.length + here.length,
              itemBuilder: (context, index) {
                if (index < offered.length) {
                  final person = offered[index];
                  return PersonPickRow(
                    key: Key('invite_person_${person.userId}'),
                    person: person,
                    picked: picked.containsKey(person.userId),
                    onTap: () => toggle(person),
                  );
                }
                final member = here[index - offered.length];
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: _InviteRow(
                    key: Key('invite_here_${member.userId}'),
                    name: member.name,
                    seed: member.userId,
                    avatarMxc: member.avatarMxc,
                    subtitle: member.userId,
                    trailing: Text(switch (member.standing) {
                      MemberStanding.invited => l10n.alreadyInvited,
                      MemberStanding.banned => l10n.banned,
                      _ => l10n.alreadyHere,
                    }, style: settingsNoteStyle(context)),
                  ),
                );
              },
            ),
      onCancel: _busy ? null : () => Navigator.of(context).pop(),
      go: PickerGoButton(
        key: const Key('invite_go'),
        label: l10n.invitePeopleCount(picked.length),
        busy: _busy,
        onPressed: canGo ? _go : null,
      ),
    );
  }

  /// Whoever could not be invited, and why.
  Widget _failures(BuildContext context) {
    final title = l10n.inviteRoomName(widget.roomName);
    final rows = [
      for (final (:person, :error) in _failed.values)
        _InviteRow(
          key: Key('invite_failed_${person.userId}'),
          name: person.name,
          seed: person.userId,
          avatarMxc: person.avatarMxc,
          subtitle: _describe(error),
          failed: true,
          trailing: TextButton(
            onPressed: _busy ? null : () => _invite([person]),
            child: Text(l10n.tryAgain),
          ),
        ),
      if (_sent > 0)
        Text(l10n.invitedOthersCount(_sent), style: settingsNoteStyle(context)),
    ];
    final done = PickerGoButton(
      key: const Key('invite_done'),
      label: l10n.done,
      busy: _busy,
      onPressed: _busy ? null : () => Navigator.of(context).pop(),
    );
    if (isPhoneLayout(context)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            PhonePickerTitle(title),
            Expanded(
              child: ListView(padding: EdgeInsets.zero, children: rows),
            ),
            done,
          ],
        ),
      );
    }
    return SettingsDialog(
      width: 440,
      title: title,
      actions: [done],
      children: rows,
    );
  }
}

/// Somebody who cannot be picked, or whose invitation did not work.
class _InviteRow extends StatelessWidget {
  const _InviteRow({
    super.key,
    required this.name,
    required this.seed,
    required this.trailing,
    this.avatarMxc,
    this.subtitle,
    this.failed = false,
  });

  final String name;
  final String seed;
  final String? avatarMxc;

  /// The id, because two people can share a name and this is an invitation
  /// going to one of them; or why it did not work.
  final String? subtitle;
  final bool failed;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 46),
      child: Row(
        spacing: 12,
        children: [
          MxAvatar(name: name, seed: seed, mxcUri: avatarMxc, size: 32),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                EmojiText(
                  name,
                  style: context.text.messageBody.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.textHeader,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle case final line? when line != name)
                  EmojiText(
                    line,
                    style: failed
                        ? settingsNoteStyle(
                            context,
                          ).copyWith(color: colors.danger)
                        : context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                    maxLines: failed ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}
