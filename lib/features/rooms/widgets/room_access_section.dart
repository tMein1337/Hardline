// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show HistoryVisibility;

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_layout.dart';
import '../../settings/widgets/settings_menu_button.dart';
import '../room_admin.dart';
import 'room_manage_dialog.dart';
import '../../common/emoji_text.dart';

/// The option [info] amounts to, or null for a rule this app does not offer.
///
/// A room without a rule is one people have to be invited to, so that is what
/// is shown for it. Unless its state is not [loaded], when the rule may just
/// not have been read.
RoomAccess? shownAccess(RoomAdminInfo info, {required bool loaded}) =>
    info.joinRule == null
    ? (loaded ? RoomAccess.inviteOnly : null)
    : RoomAccess.of(info.joinRule);

/// Who can join, whether the room can be found, and what somebody new can
/// read. Without permission the same page, in words instead of controls.
class RoomAccessSection extends ConsumerWidget {
  const RoomAccessSection({
    super.key,
    required this.roomId,
    required this.info,
    required this.busy,
    required this.run,
  });

  final String roomId;
  final RoomAdminInfo info;
  final bool busy;
  final RunChange run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Nothing after a failure either: the value from before may no longer be
    // the right one.
    final listed = switch (ref.watch(roomListedProvider(roomId))) {
      AsyncData(:final value) => value,
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 22,
      children: [
        _access(context, ref),
        if (listed != null || info.canChangeGuestAccess || info.guestsAllowed)
          SettingsSection(
            title: l10n.findingIt,
            children: [
              // Nothing until the homeserver has answered. A switch drawn off
              // and then flipped on a moment later is a switch somebody has
              // already clicked.
              if (listed != null)
                _toggle(
                  key: const Key('room_manage_listed'),
                  title: l10n.listedHomeserverSDirectory,
                  subtitle: l10n.anybodyBrowsingDirectoryCan,
                  value: listed,
                  editable: info.canPublish,
                  onChanged: (next) async {
                    // The page may be turned before the answer is there.
                    final providers = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    await run(
                      () => providers
                          .read(roomAdminProvider)
                          .setListed(roomId, next),
                    );
                    providers.invalidate(roomListedProvider(roomId));
                  },
                ),
              _toggle(
                key: const Key('room_manage_guests'),
                title: l10n.guestsCanJoin,
                subtitle: l10n.guestAccountsWhichSome,
                value: info.guestsAllowed,
                editable: info.canChangeGuestAccess,
                onChanged: (next) => run(
                  () =>
                      ref.read(roomAdminProvider).setGuestAccess(roomId, next),
                ),
              ),
            ],
          ),
        // A space holds no conversation, so there is no history for anybody
        // to be shown or not shown.
        if (!info.isSpace) _history(context, ref),
      ],
    );
  }

  Widget _access(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(roomStateLoadProvider(roomId)).hasValue;
    final current = shownAccess(info, loaded: loaded);
    final rule = info.joinRule == null && !loaded
        ? l10n.couldNotLoadWhoCanJoin
        : describeJoinRule(info.joinRule);
    if (!info.canChangeAccess) {
      return SettingsActionRow(
        title: current?.label ?? rule,
        subtitle: current?.detail,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (current == null)
          EmojiText(
            rule,
            style: context.text.messageBody.copyWith(
              color: context.colors.textHeader,
            ),
          ),
        SettingsRadioList<RoomAccess>(
          key: const Key('room_manage_access'),
          values: [
            RoomAccess.inviteOnly,
            if (info.canAskToJoin || current == RoomAccess.askToJoin)
              RoomAccess.askToJoin,
            // Offered when there is a space to refer to, and kept on show
            // when it is what the room is already set to, or the selection
            // would vanish from under somebody who had it.
            if (info.canRestrictToSpace || current == RoomAccess.spaceMembers)
              RoomAccess.spaceMembers,
            RoomAccess.public,
          ],
          selected: current,
          labelOf: (access) => access.label,
          detailOf: (access) => access.detail,
          onChanged: busy
              ? null
              : (access) {
                  // Without a rule, the shown one can still be written down.
                  if (access == current && info.joinRule != null) return;
                  run(
                    () => ref
                        .read(roomAdminProvider)
                        .setAccess(
                          roomId,
                          access,
                          throughSpaceIds: [
                            for (final parent in info.parents) parent.id,
                          ],
                        ),
                  );
                },
        ),
      ],
    );
  }

  Widget _toggle({
    required Key key,
    required String title,
    required String subtitle,
    required bool value,
    required bool editable,
    required ValueChanged<bool> onChanged,
  }) => editable
      ? SettingsToggleRow(
          key: key,
          title: title,
          subtitle: subtitle,
          value: value,
          onChanged: busy ? null : onChanged,
        )
      : SettingsActionRow(
          key: key,
          title: title,
          trailing: SettingsValue(value ? l10n.yes : l10n.no),
        );

  Widget _history(BuildContext context, WidgetRef ref) {
    // Unset is not "nothing": homeservers treat a room with no such event as
    // `shared`, so that is what is shown as selected.
    final current = info.history ?? HistoryVisibility.shared;
    return SettingsSection(
      title: l10n.history,
      children: [
        SettingsActionRow(
          key: const Key('room_manage_history'),
          title: l10n.whatNewMembersCan,
          subtitle: current.detail,
          trailing: info.canChangeHistory
              ? IgnorePointer(
                  ignoring: busy,
                  child: SizedBox(
                    width: 170,
                    child: SettingsMenuButton<HistoryVisibility>(
                      expanded: true,
                      values: const [
                        HistoryVisibility.shared,
                        HistoryVisibility.invited,
                        HistoryVisibility.joined,
                        HistoryVisibility.worldReadable,
                      ],
                      selected: current,
                      labelOf: (visibility) => visibility.label,
                      onChanged: (visibility) {
                        if (visibility == info.history) return;
                        run(
                          () => ref
                              .read(roomAdminProvider)
                              .setHistory(roomId, visibility),
                        );
                      },
                    ),
                  ),
                )
              : SettingsValue(current.label),
        ),
      ],
    );
  }
}
