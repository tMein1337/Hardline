// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../settings/widgets/identity_server_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../../rooms/room_members.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../../l10n/l10n.dart';

/// Invites somebody to a room or a space, by user id.
///
/// By id rather than by search, and that is a real limitation rather than a
/// simplification: the user directory would let somebody be found by name, but
/// it is a per-homeserver feature that many deployments disable, and a search
/// box that silently returns nothing on half of them is worse than a field
/// that says what it wants.
///
/// What it can do without a directory is complete from people this account
/// is already in a room with — see `invitableMatching`. Their ids are in local
/// state, so typing part of a name offers them and no request is made.
///
/// Several at once, because inviting a group to a new space one dialog at a
/// time is the kind of thing that makes people give up and use Element.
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

  /// Invitations that already went wrong, and why: listed from the start, to
  /// be tried again.
  final Map<KnownPerson, Object> failed;

  static Future<void> show(
    BuildContext context, {
    required String roomId,
    required String roomName,
    required bool isSpace,
    Map<KnownPerson, Object> failed = const {},
  }) => showDialog(
    context: context,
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

class _InvitePeopleDialogState extends ConsumerState<InvitePeopleDialog> {
  final _input = TextEditingController();

  /// Everybody invited in this sitting, and how it went.
  ///
  /// Kept rather than replaced so inviting five people leaves five rows
  /// saying what happened to each, instead of only the last one. By what was
  /// invited, so trying again replaces the row that failed.
  final _results = <String, _Outcome>{};

  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final MapEntry(key: person, value: error) in widget.failed.entries) {
      _results[person.userId] = _Outcome(
        name: person.name,
        id: person.userId,
        avatarMxc: person.avatarMxc,
        failure: _describe(error),
        retry: () => _invitePerson(person, again: true),
      );
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    final userId = _input.text.trim();
    if (InvitePeopleDialog.looksLikeEmail(userId)) return _inviteEmail(userId);
    final problem = InvitePeopleDialog.validateUserId(userId);
    if (problem != null) {
      // What was typed is not an id. If it names exactly one person this
      // account already knows, that is plainly who was meant — pressing Enter
      // on "ali" with one Alice on offer should not be answered with a
      // lecture about what a user id starts with.
      // Everybody it could mean, also whoever has a row already: with one of
      // two left in the list, the other may still be the one meant.
      final known = _known();
      if (known.length == 1) return _invitePerson(known.single);
      setState(() => _error = problem);
      return;
    }
    await _inviteId(userId);
  }

  /// Whether [key] was invited in this sitting, which the row says already.
  bool _alreadyInvited(String key) {
    final outcome = _results[key];
    if (outcome == null || outcome.failure != null) return false;
    setState(_input.clear);
    return true;
  }

  /// Invites by email through the identity server: to the account the
  /// address belongs to when the server knows it, otherwise with an email
  /// that carries the invitation until the address is registered.
  Future<void> _inviteEmail(String email, {bool again = false}) async {
    if (_busy || _alreadyInvited(email)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final session = await openIdentitySession(
      context,
      ref,
      onProblem: (problem) {
        if (mounted) setState(() => _error = problem);
      },
    );
    if (!mounted) return;
    if (session == null) {
      setState(() => _busy = false);
      return;
    }
    String? failure;
    var name = email;
    String? id;
    try {
      final userId = await session.lookupEmail(email);
      if (userId != null) {
        id = userId;
        // As in _invitePerson: a room that is gone must not read as "invited".
        final room = ref.read(clientProvider).getRoomById(widget.roomId);
        if (room == null) throw StateError(l10n.roomNoLongerHere);
        await room.invite(userId);
      } else {
        await session.inviteEmail(widget.roomId, email);
        name = l10n.emailEmail(email);
      }
    } catch (error) {
      failure = _describe(error);
    }
    if (!mounted) return;
    setState(() {
      _results[email] = _Outcome(
        name: name,
        id: id,
        failure: failure,
        retry: () => _inviteEmail(email, again: true),
      );
      _busy = false;
      // By then the field may hold the next one.
      if (!again) _input.clear();
    });
  }

  /// People already known to this account whom the text could mean.
  List<KnownPerson> _known() => invitableMatching(
    ref.read(clientProvider),
    roomId: widget.roomId,
    query: _input.text,
  );

  /// The same without those who have a row saying how their invitation went.
  List<KnownPerson> _suggestions() => [
    for (final person in _known())
      if (!_results.containsKey(person.userId)) person,
  ];

  Future<void> _inviteId(String userId) =>
      _invitePerson(KnownPerson(userId: userId, name: userId, avatarMxc: null));

  Future<void> _invitePerson(KnownPerson person, {bool again = false}) async {
    final userId = person.userId;
    if (_busy || _alreadyInvited(userId)) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    String? failure;
    try {
      final room = ref.read(clientProvider).getRoomById(widget.roomId);
      if (room == null) throw StateError(l10n.roomNoLongerHere);
      await room.invite(userId);
    } catch (error) {
      failure = _describe(error);
    }

    if (!mounted) return;
    setState(() {
      _results[userId] = _Outcome(
        name: person.name,
        id: userId,
        avatarMxc: person.avatarMxc,
        failure: failure,
        retry: () => _invitePerson(person, again: true),
      );
      _busy = false;
      // By then the field may hold the next one.
      if (!again) _input.clear();
    });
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

  @override
  Widget build(BuildContext context) {
    final typed = _input.text.trim();
    // Offered, never required: the field still takes any id. These are only
    // the people whose id is already sitting in a room this account shares
    // with them, which is nearly everybody anybody wants to invite, and needs
    // no directory to find.
    final suggestions = _suggestions();
    // Somebody not known here, but complete enough to be invited.
    final stranger =
        typed.isNotEmpty &&
        !_results.containsKey(typed) &&
        !suggestions.any((person) => person.userId == typed) &&
        (InvitePeopleDialog.looksLikeEmail(typed) ||
            InvitePeopleDialog.validateUserId(typed) == null);

    return SettingsDialog(
      width: 420,
      title: l10n.inviteRoomName(widget.roomName),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.done),
        ),
      ],
      children: [
        TextField(
          controller: _input,
          autofocus: true,
          enabled: !_busy,
          style: context.text.inputText,
          decoration: settingsFieldDecoration(
            context,
            hint: l10n.nameUserIDEmail,
          ),
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _invite(),
        ),
        if (_error case final message?)
          Text(
            message,
            style: settingsNoteStyle(
              context,
            ).copyWith(color: context.colors.danger),
          ),
        if (_results.isNotEmpty || suggestions.isNotEmpty || stranger)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final MapEntry(:key, value: outcome) in _results.entries)
                _InviteRow(
                  key: Key('invite_result_$key'),
                  name: outcome.name,
                  seed: outcome.id ?? outcome.name,
                  avatarMxc: outcome.avatarMxc,
                  subtitle: outcome.failure ?? outcome.id,
                  failed: outcome.failure != null,
                  trailing: outcome.failure == null
                      ? const _InvitedMark()
                      : TextButton(
                          onPressed: _busy ? null : outcome.retry,
                          child: Text(l10n.tryAgain),
                        ),
                ),
              for (final person in suggestions)
                _InviteRow(
                  key: Key('invite_suggestion_${person.userId}'),
                  name: person.name,
                  seed: person.userId,
                  avatarMxc: person.avatarMxc,
                  subtitle: person.userId,
                  trailing: TextButton(
                    onPressed: _busy ? null : () => _invitePerson(person),
                    child: Text(l10n.invite),
                  ),
                ),
              if (stranger)
                _InviteRow(
                  key: const Key('invite_typed'),
                  name: typed,
                  seed: typed,
                  trailing: TextButton(
                    onPressed: _busy ? null : _invite,
                    child: Text(l10n.invite),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// How one invitation went.
class _Outcome {
  const _Outcome({
    required this.name,
    required this.id,
    required this.failure,
    required this.retry,
    this.avatarMxc,
  });

  final String name;
  final String? id;
  final String? avatarMxc;

  /// Null when it worked.
  final String? failure;
  final VoidCallback retry;
}

/// Somebody who can be invited, or has been.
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
                Text(
                  name,
                  style: context.text.messageBody.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.textHeader,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle case final line? when line != name)
                  Text(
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

class _InvitedMark extends StatelessWidget {
  const _InvitedMark();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Icon(Icons.check, size: 15, color: context.colors.textHeader),
      Text(
        l10n.invited,
        style: settingsNoteStyle(
          context,
        ).copyWith(color: context.colors.textPrimary),
      ),
    ],
  );
}
