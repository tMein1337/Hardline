// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../../l10n/l10n.dart';

/// Joins the room that replaced [room] (its tombstone names it) when this
/// account is not in it yet, then opens it.
///
/// The server that sent the tombstone is asked to route the join: it was in
/// the old room, so it is the one most likely to be in the new.
///
/// Takes no WidgetRef: the join waits for the homeserver and a sync, and the
/// tile or dialog it was started from may be gone by then — a disposed ref
/// would throw and report a failure for a join that worked.
Future<void> followTombstone(BuildContext context, Room room) async {
  final tombstone = room.getState(EventTypes.RoomTombstone);
  final target = tombstone?.content.tryGet<String>('replacement_room');
  if (tombstone == null || target == null) return;
  final providers = ProviderScope.containerOf(context, listen: false);
  final client = providers.read(clientProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    if (client.getRoomById(target)?.membership != Membership.join) {
      final server = tombstone.senderId.domain;
      await client.joinRoom(target, via: [?server]);
      await client.waitForRoomInSync(target, join: true);
    }
    openRoomIn(providers, target);
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.couldNotJoinNew(error))),
    );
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
Future<bool> upgradeRoomFlow(BuildContext context, String roomId) async {
  final providers = ProviderScope.containerOf(context, listen: false);
  final client = providers.read(clientProvider);
  final room = client.getRoomById(roomId);
  if (room == null) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ({String preferred, List<String> stable}) versions;
  try {
    versions = await serverRoomVersions(client);
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.couldNotAskServer(error))),
    );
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
    ),
  );
  if (choice == null) return false;
  try {
    final newId = await client.upgradeRoom(roomId, choice.version);
    await client.waitForRoomInSync(newId, join: true);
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
    openRoomIn(providers, newId);
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.upgradedRoomVersionVersion(choice.version))),
    );
    return true;
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.couldNotUpgradeError(error))),
    );
    return false;
  }
}

class _UpgradeDialog extends StatefulWidget {
  const _UpgradeDialog({
    required this.current,
    required this.preferred,
    required this.stable,
    required this.isPublic,
  });

  final String current;
  final String preferred;
  final List<String> stable;
  final bool isPublic;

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
    final colors = context.colors;
    final versions = {...widget.stable, widget.preferred}.toList();
    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.upgradeRoom, style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.upgradeMakesNewRoom, style: context.text.messageBody),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  l10n.versionCurrent(widget.current),
                  style: context.text.subtitle,
                ),
                DropdownButton<String>(
                  key: const Key('room_upgrade_version'),
                  value: _version,
                  items: [
                    for (final version in versions)
                      DropdownMenuItem(
                        value: version,
                        child: Text(
                          version == widget.preferred
                              ? '$version (recommended)'
                              : version,
                        ),
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _version = value ?? _version),
                ),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _invite,
              title: Text(l10n.inviteEverybodyNewRoom),
              subtitle: Text(l10n.usefulWhenNewRoom),
              onChanged: (value) => setState(() => _invite = value ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        TextButton(
          key: const Key('room_upgrade_confirm'),
          onPressed: () =>
              Navigator.of(context).pop((version: _version, invite: _invite)),
          child: Text(l10n.upgrade, style: TextStyle(color: colors.danger)),
        ),
      ],
    );
  }
}
