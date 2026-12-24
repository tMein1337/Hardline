// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../shell/split_view.dart';
import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../settings/widgets/settings_dialog.dart';
import '../settings/widgets/settings_layout.dart';
import '../settings/widgets/settings_menu_button.dart';
import '../../l10n/l10n.dart';
import '../common/notice.dart';

/// Joins the room that replaced [room] (its tombstone names it) when this
/// account is not in it yet, then opens it.
///
/// The server that sent the tombstone is asked to route the join: it was in
/// the old room, so it is the one most likely to be in the new.
///
/// Takes no WidgetRef: the join waits for the homeserver and a sync, and the
/// tile or dialog it was started from may be gone by then — a disposed ref
/// would throw and report a failure for a join that worked.
///
/// False when it did not get there, which it has said by then: to
/// [onProblem], or in a notice.
Future<bool> followTombstone(
  BuildContext context,
  Room room, {
  void Function(String problem)? onProblem,
}) async {
  final tombstone = room.getState(EventTypes.RoomTombstone);
  final target = tombstone?.content.tryGet<String>('replacement_room');
  if (tombstone == null || target == null) return false;
  final providers = ProviderScope.containerOf(context, listen: false);
  final client = providers.read(clientProvider);
  final notices = Notices.maybeOf(context);
  // Now, not after the wait: somebody may be typing on the right by then.
  providers.read(splitViewProvider.notifier).focus(second: false);
  try {
    if (client.getRoomById(target)?.membership != Membership.join) {
      final server = tombstone.senderId.domain;
      await client.joinRoom(target, via: [?server]);
      // It is joined all the same, and turns up in the list with sync.
      if (!await _waitUntilJoined(client, target)) {
        notices?.info(l10n.joinedShowsUpSoon);
        return true;
      }
    }
    openRoomIn(providers, target, takeFocus: false);
    return true;
  } catch (error) {
    final problem = l10n.couldNotJoinNew(error);
    onProblem == null ? notices?.failed(problem) : onProblem(problem);
    return false;
  }
}

/// The room versions the homeserver offers, its default first.
Future<({String preferred, List<String> stable})> serverRoomVersions(
  Client client,
) async {
  final capabilities = await client.getCapabilities();
  final versions = capabilities.mRoomVersions;
  if (versions == null) return (preferred: '10', stable: const ['10']);
  final stable = [
    for (final MapEntry(:key, :value) in versions.available.entries)
      if (value == RoomVersionAvailable.stable) key,
  ]..sort((a, b) => (int.tryParse(b) ?? 0).compareTo(int.tryParse(a) ?? 0));
  return (preferred: versions.default$, stable: stable);
}

/// Asks which version to move to and upgrades: the server makes a new room,
/// copies the important state over, and leaves a tombstone in the old one
/// pointing at it. Opens the new room afterwards. True when it upgraded.
///
/// Takes no WidgetRef, for the same reason as [followTombstone]: the upgrade
/// and the invites take long enough for the dialog it came from to close.
/// What goes wrong is told to [onProblem].
Future<bool> upgradeRoomFlow(
  BuildContext context,
  String roomId, {
  required void Function(String problem) onProblem,
}) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final client = providers.read(clientProvider);
  final room = client.getRoomById(roomId);
  if (room == null) return false;
  final notices = Notices.maybeOf(context);
  final ({String preferred, List<String> stable}) versions;
  try {
    versions = await serverRoomVersions(client);
  } catch (error) {
    onProblem(l10n.couldNotAskServer(error));
    return false;
  }
  if (!context.mounted) return false;
  final choice = await showDialog<({String version, bool invite})>(
    context: context,
    builder: (_) => _UpgradeDialog(
      current: room.roomVersion ?? '1',
      preferred: versions.preferred,
      stable: versions.stable,
      isPublic: room.joinRules == JoinRules.public,
      isSpace: room.isSpace,
      others: switch (room.summary.mJoinedMemberCount) {
        final joined? => joined - 1,
        null => null,
      },
    ),
  );
  if (choice == null) return false;
  providers.read(splitViewProvider.notifier).focus(second: false);
  try {
    final newId = await client.upgradeRoom(roomId, choice.version);
    await _waitUntilJoined(client, newId);
    if (choice.invite) {
      final me = client.userID;
      final members = room.getParticipants(const [Membership.join]);
      for (final member in members) {
        if (member.id == me) continue;
        try {
          await client.inviteUser(newId, member.id);
        } catch (_) {
          // One refused invite (a server that is gone, an account that is
          // deactivated) must not stop the others.
        }
      }
    }
    // It may have come while the invitations went out.
    final arrived = client.getRoomById(newId)?.membership == Membership.join;
    if (arrived) {
      openRoomIn(providers, newId, takeFocus: false);
      notices?.done(l10n.upgradedRoomVersionVersion(choice.version));
    } else {
      notices?.info(l10n.joinedShowsUpSoon);
    }
    return true;
  } catch (error) {
    onProblem(l10n.couldNotUpgradeError(error));
    return false;
  }
}

/// Waits for sync to bring a room just joined, unless it was faster than the
/// answer to the join: it may not name the room again for a long time.
///
/// False when sync did not bring it in [_joinPatience]. Waiting on would keep
/// a dialog locked for as long as the connection is down.
Future<bool> _waitUntilJoined(Client client, String roomId) async {
  bool joined() => client.getRoomById(roomId)?.membership == Membership.join;
  if (joined()) return true;
  try {
    await client.waitForRoomInSync(roomId, join: true).timeout(_joinPatience);
    return true;
  } on TimeoutException {
    return joined();
  }
}

const _joinPatience = Duration(seconds: 20);

class _UpgradeDialog extends StatefulWidget {
  const _UpgradeDialog({
    required this.current,
    required this.preferred,
    required this.stable,
    required this.isPublic,
    required this.isSpace,
    required this.others,
  });

  final String current;
  final String preferred;
  final List<String> stable;
  final bool isPublic;
  final bool isSpace;

  /// How many people are in it besides this account. Null when the server has
  /// not said.
  final int? others;

  @override
  State<_UpgradeDialog> createState() => _UpgradeDialogState();
}

class _UpgradeDialogState extends State<_UpgradeDialog> {
  late String _version = widget.stable.contains(widget.preferred)
      ? widget.preferred
      : (widget.stable.isEmpty ? widget.preferred : widget.stable.first);
  late bool _invite = !widget.isPublic;

  @override
  Widget build(BuildContext context) {
    final kind = widget.isSpace ? 'space' : 'chat';
    final versions = {...widget.stable, widget.preferred}.toList();
    return SettingsDialog(
      title: l10n.upgradeRoom(kind),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('room_upgrade_confirm'),
          style: dangerButtonStyle(context),
          onPressed: () => Navigator.of(
            context,
          ).pop((version: _version, invite: _invite && widget.others != 0)),
          child: Text(l10n.upgrade),
        ),
      ],
      children: [
        SettingsDialogText(l10n.upgradeMakesNewRoom(kind)),
        SettingsActionRow(
          title: l10n.version,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              SettingsValue(widget.current),
              Icon(
                Icons.chevron_right,
                size: 16,
                color: context.colors.textMuted,
              ),
              SizedBox(
                width: 88,
                child: SettingsMenuButton<String>(
                  key: const Key('room_upgrade_version'),
                  expanded: true,
                  menuWidth: 200,
                  values: versions,
                  selected: _version,
                  labelOf: (version) => version,
                  menuLabelOf: (version) => version == widget.preferred
                      ? l10n.recommendedVersion(version)
                      : version,
                  onChanged: (version) => setState(() => _version = version),
                ),
              ),
            ],
          ),
        ),
        if (widget.others != 0)
          SettingsToggleRow(
            key: const Key('room_upgrade_invite'),
            title: switch (widget.others) {
              final others? => l10n.inviteOtherMembers(others),
              null => l10n.inviteEverybodyElse,
            },
            subtitle: l10n.usefulWhenNewRoom,
            value: _invite,
            onChanged: (value) => setState(() => _invite = value),
          ),
      ],
    );
  }
}
