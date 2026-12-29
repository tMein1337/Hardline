// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../chat/packs/pack_editor.dart';
import '../../chat/packs/pack_store.dart';
import '../../common/app_tooltip.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../common/notice.dart';
import '../../notifications/push_routes.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_layout.dart';
import '../../spaces/space_hierarchy_provider.dart';
import '../../spaces/widgets/add_existing_rooms_dialog.dart';
import '../room_admin.dart';
import 'room_manage_dialog.dart';
import '../../common/emoji_text.dart';

/// What the room is: picture, name and topic, then what belongs to it, then
/// the ways out.
class RoomGeneralSection extends ConsumerWidget {
  const RoomGeneralSection({
    super.key,
    required this.roomId,
    required this.info,
    required this.busy,
    required this.run,
    required this.name,
    required this.topic,
    required this.onEdited,
    required this.onPickPicture,
    required this.onUpgrade,
    required this.onFollowUpgrade,
    required this.onLeave,
    required this.onDelete,
  });

  final String roomId;
  final RoomAdminInfo info;
  final bool busy;
  final RunChange run;

  /// The fields' text, held by the dialog so turning the page keeps it.
  final TextEditingController name;
  final TextEditingController topic;
  final VoidCallback onEdited;

  final VoidCallback onPickPicture;
  final VoidCallback onUpgrade;
  final VoidCallback onFollowUpgrade;

  /// Null where the page is not the place for it: a phone's overview has
  /// them.
  final VoidCallback? onLeave;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kind = info.isSpace ? 'space' : 'chat';
    final facts = <Widget>[
      if (info.alias.isNotEmpty)
        SettingsActionRow(
          title: l10n.address,
          trailing: _Address(alias: info.alias),
        ),
      if (info.isSpace && info.canAddRooms)
        SettingsActionRow(
          title: l10n.rooms,
          subtitle: l10n.roomsInSpace(info.childCount),
          trailing: TextButton(
            key: const Key('room_manage_add_rooms'),
            onPressed: busy
                ? null
                : () => showAddExistingRooms(context, roomId),
            child: Text(l10n.addRoomsEllipsis),
          ),
        ),
      RoomParentRows(roomId: roomId, info: info, busy: busy, run: run),
      SettingsActionRow(
        title: l10n.emojiStickers,
        trailing: TextButton(
          key: const Key('room_manage_pack'),
          onPressed: () => showPackEditor(
            context,
            pack: PackRef.room(roomId),
            title: l10n.emojiStickers,
          ),
          child: Text(l10n.openEllipsis),
        ),
      ),
      // An upgraded room is over, so the way on is not folded away.
      if (info.replacementRoomId != null)
        SettingsActionRow(
          title: l10n.roomVersion2,
          subtitle: l10n.roomVersionReplaced(info.roomVersion),
          trailing: TextButton(
            key: const Key('room_manage_follow_upgrade'),
            onPressed: busy ? null : onFollowUpgrade,
            child: Text(l10n.goNewOne),
          ),
        )
      else
        SettingsMore(
          label: l10n.more,
          children: [
            SettingsActionRow(
              title: l10n.roomVersion2,
              subtitle: info.roomVersion,
              trailing: info.canUpgrade
                  ? TextButton(
                      key: const Key('room_manage_upgrade'),
                      onPressed: busy ? null : onUpgrade,
                      child: Text(l10n.upgrade2),
                    )
                  : null,
            ),
          ],
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 22,
      children: [
        _identity(context, kind),
        SettingsSection(
          title: info.isSpace ? l10n.space : l10n.chat,
          children: facts,
        ),
        if (onLeave != null)
          SettingsSection(
            title: l10n.leave,
            children: [
              SettingsActionRow(
                title: l10n.leaveKind(kind),
                subtitle: l10n.staysForEverybody,
                trailing: DangerTextButton(
                  key: const Key('room_manage_leave'),
                  label: l10n.leaveEllipsis,
                  onPressed: busy ? null : onLeave,
                ),
              ),
              if (info.canDismantle)
                SettingsActionRow(
                  title: l10n.deleteKind(kind),
                  subtitle: l10n.deleteForEveryone(kind),
                  trailing: DangerTextButton(
                    key: const Key('room_manage_delete'),
                    label: l10n.deleteEllipsis,
                    onPressed: busy ? null : onDelete,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _identity(BuildContext context, String kind) {
    final avatar = _Picture(
      roomId: roomId,
      info: info,
      onTap: info.canSetAvatar && !busy ? _pictureTapped : null,
      editable: info.canSetAvatar,
    );
    return Row(
      crossAxisAlignment: info.canDescribe
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      spacing: 18,
      children: [
        avatar,
        Expanded(
          child: info.canDescribe
              // They were filled in after the dialog opened. It says itself
              // whether something in them is not saved yet.
              ? UnsavedInput(
                  unsaved: () => false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      SettingsField(
                        fieldKey: const Key('room_manage_name'),
                        label: l10n.name,
                        hint: info.fullName.isEmpty ? info.name : null,
                        controller: name,
                        enabled: !busy,
                        onChanged: (_) => onEdited(),
                      ),
                      SettingsField(
                        fieldKey: const Key('room_manage_topic'),
                        label: l10n.topic,
                        hint: l10n.topicHint(kind),
                        controller: topic,
                        enabled: !busy,
                        lines: 2,
                        onChanged: (_) => onEdited(),
                      ),
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    EmojiText(
                      info.name,
                      style: context.text.title.copyWith(
                        fontSize: context.text.sized(17),
                        fontWeight: FontWeight.w700,
                        color: context.colors.textHeader,
                      ),
                    ),
                    if (info.topic.isNotEmpty)
                      EmojiText(
                        info.topic,
                        style: context.text.messageBody.copyWith(
                          color: context.colors.textMuted,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  /// Straight to the file picker, or first the question whether to change the
  /// picture there is or take it away.
  void _pictureTapped(BuildContext context, WidgetRef ref) {
    if (info.avatarMxc == null) return onPickPicture();
    final box = context.findRenderObject()! as RenderBox;
    showContextCard<void>(
      context,
      at: box.localToGlobal(Offset(0, box.size.height + 8)),
      width: 200,
      builder: (_) => ContextMenuCard(
        actions: [
          CardAction(
            label: l10n.changePicture,
            icon: Icons.image_outlined,
            onTap: onPickPicture,
          ),
          CardAction(
            label: l10n.removePicture,
            icon: Icons.delete_outline,
            danger: true,
            onTap: () => run(
              () => ref.read(roomAdminProvider).removeAvatar(roomId),
              done: l10n.pictureRemoved,
            ),
          ),
        ],
      ),
    );
  }
}

/// A button for a way out: neutral until read, red in its words.
class DangerTextButton extends StatelessWidget {
  const DangerTextButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: ButtonStyle(
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? context.colors.textFaint
            : context.colors.danger,
      ),
    ),
    child: Text(label),
  );
}

/// The room's picture, with a camera on it for whoever may change it.
class _Picture extends ConsumerWidget {
  const _Picture({
    required this.roomId,
    required this.info,
    required this.editable,
    required this.onTap,
  });

  static const _size = 84.0;

  final String roomId;
  final RoomAdminInfo info;
  final bool editable;
  final void Function(BuildContext context, WidgetRef ref)? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final picture = MxAvatar(
      name: info.name,
      seed: roomId,
      mxcUri: info.avatarMxc,
      size: _size,
      borderRadius: BorderRadius.circular(_size * 0.31),
    );
    if (!editable) return picture;
    return AppTooltip(
      message: l10n.changePicture,
      child: Semantics(
        button: true,
        label: l10n.changePicture,
        child: Hoverable(
          key: const Key('room_manage_picture'),
          focusable: true,
          onTap: onTap == null ? null : () => onTap!(context, ref),
          builder: (context, hovered) => Stack(
            clipBehavior: Clip.none,
            children: [
              picture,
              Positioned(
                right: -5,
                bottom: -5,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color.alphaBlend(
                      colors.textHeader.withValues(alpha: hovered ? 0.3 : 0.14),
                      colors.floatingSurface,
                    ),
                    border: Border.all(color: colors.floatingSurface, width: 3),
                  ),
                  child: Icon(
                    Icons.photo_camera_outlined,
                    size: 14,
                    color: colors.textHeader,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The published address; a click copies it.
class _Address extends StatelessWidget {
  const _Address({required this.alias});

  final String alias;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: l10n.copyAddress,
      child: Hoverable(
        key: const Key('room_manage_address'),
        focusable: true,
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: alias));
          if (!context.mounted) return;
          Notices.maybeOf(context)?.done(l10n.addressCopied);
        },
        builder: (context, hovered) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: hovered ? 0.08 : 0),
            shape: context.shapes.row(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Flexible(
                child: Text(
                  alias,
                  style: context.text.timestamp.copyWith(
                    fontSize: context.text.sized(12.5),
                    color: colors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(
                Icons.copy_all_outlined,
                size: 14,
                color: hovered ? colors.textHeader : colors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The spaces a room is filed under, each with the way out of it, and those
/// it claims to belong to without this account being in them.
class RoomParentRows extends ConsumerWidget {
  const RoomParentRows({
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

  Future<void> _takeOut(
    BuildContext context,
    WidgetRef ref,
    RoomParent parent,
  ) async {
    final confirmed = await confirmRoomChange(
      context,
      title: l10n.takeOutName(parent.name),
      body: l10n.takeOutOfSpaceBody(parent.name),
      action: l10n.takeOut,
    );
    if (!confirmed || !context.mounted) return;
    // Taken now: the row goes as soon as sync has the change, which can be
    // before the request returns.
    final providers = ProviderScope.containerOf(context, listen: false);
    await run(() async {
      await providers
          .read(roomAdminProvider)
          .removeFromSpace(parent.id, roomId);
      providers.invalidate(spaceHierarchyProvider(parent.id));
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final parent in info.parents)
        SettingsActionRow(
          title: l10n.partOfSpace(parent.name),
          // Only when this account can write to that space. It is not a
          // question about the room being looked at, which is why somebody
          // who runs the room may still not see this.
          trailing: parent.canRemove
              ? TextButton(
                  key: Key('room_manage_detach_${parent.id}'),
                  onPressed: busy ? null : () => _takeOut(context, ref, parent),
                  child: Text(l10n.takeOutEllipsis),
                )
              : null,
        ),
      for (final parent in info.claimedParents)
        AppTooltip(
          // Worded as the room's claim, because that is all it is: nothing
          // here can check the space lists it back without being in it.
          message: l10n.roomSaysBelongsId(parent.id),
          child: SettingsActionRow(
            title: l10n.saysPartSpaceNot,
            trailing: TextButton(
              key: Key('room_manage_join_parent_${parent.id}'),
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await ref
                          .read(clientProvider)
                          .joinRoom(parent.id, via: parent.via);
                    }, done: l10n.joinedWillAppearRail),
              child: Text(l10n.join2),
            ),
          ),
        ),
    ],
  );
}
