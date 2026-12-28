// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/own_profile_provider.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_entry.dart';
import '../../common/app_tooltip.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../people/own_status.dart';
import '../../settings/settings_screen.dart';
import '../../voice/widgets/speaking_ring.dart';
import 'first_start_tour.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// The signed-in account: avatar, name, and the way into settings.
///
/// Inside the room card in Simple, a card of its own in Information-rich;
/// [framed] says which, so the row can drop its own tinted background when
/// the card around it already is one.
class UserCard extends ConsumerWidget {
  const UserCard({super.key, this.framed = false});

  final bool framed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final userId = ref.watch(ownUserIdProvider);
    final profile = ref.watch(ownProfileProvider).value;
    final displayName = profile?.displayName ?? localpartOf(userId);

    return Container(
      key: const Key('user_card'),
      margin: framed ? EdgeInsets.zero : const EdgeInsets.all(8),
      padding: const EdgeInsets.all(8),
      decoration: framed
          ? null
          : ShapeDecoration(color: colors.listItemHover, shape: shapes.row()),
      child: Row(
        children: [
          // Rings while your microphone picks you up: this card is on screen
          // for as long as the app is.
          SpeakingRing(
            userId: userId,
            size: 32,
            child: MxAvatar(
              name: displayName,
              seed: userId,
              mxcUri: profile?.avatarUrl?.toString(),
              size: 32,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EmojiText(
                  displayName,
                  style: context.text.username.copyWith(
                    fontSize: context.text.sized(13),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const OwnStatusButton(),
              ],
            ),
          ),
          TourTarget(
            step: TourStep.settings,
            child: CardIconButton(
              key: const Key('user_card_settings'),
              icon: Icons.settings_outlined,
              tooltip: l10n.settings,
              onTap: () => SettingsScreen.open(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small square icon button inside a card, with a soft hover.
class CardIconButton extends StatelessWidget {
  const CardIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.size = 30,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => AnimatedScale(
          scale: hovered ? 1.06 : 1,
          duration: const Duration(milliseconds: 160),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: size,
            height: size,
            decoration: ShapeDecoration(
              color: active || hovered ? colors.listItemHover : null,
              shape: shapes.rounded((size * 0.3).roundToDouble()),
            ),
            child: Icon(
              icon,
              size: size * 0.6,
              color: active || hovered ? colors.textHeader : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Your status under your name; a click offers the others.
///
/// The dot sits beside the text, not on the avatar.
class OwnStatusButton extends ConsumerWidget {
  const OwnStatusButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final status = ref.watch(ownStatusProvider);
    final text = status.message.isEmpty ? status.kind.label : status.message;

    return Hoverable(
      key: const Key('own_status'),
      onTap: () => showContextCard(
        context,
        width: 272,
        builder: (_) => _StatusMenu(host: context),
      ),
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 20,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        transform: Matrix4.translationValues(-4, 0, 0),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: shapes.rounded(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: ShapeDecoration(
                color: status.kind.colorIn(colors),
                shape: const CircleBorder(),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: EmojiText(
                text,
                style: context.text.timestamp.copyWith(
                  color: hovered ? colors.textHeader : colors.textMuted,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(Icons.expand_more, size: 14, color: colors.textMuted),
          ],
        ),
      ),
    );
  }
}

class _StatusMenu extends ConsumerWidget {
  const _StatusMenu({required this.host});

  final BuildContext host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final status = ref.watch(ownStatusProvider);
    final controller = ref.read(ownStatusProvider.notifier);

    return ContextCardSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final kind in StatusKind.values)
            _StatusRow(
              key: Key('status_${kind.name}'),
              kind: kind,
              selected: kind == status.kind,
              onTap: () {
                Navigator.of(context).pop();
                controller.set(status.copyWith(kind: kind));
              },
            ),
          const ContextDivider(),
          ContextMenuRow(
            action: CardAction(
              key: const Key('status_message'),
              label: status.message.isEmpty
                  ? l10n.setStatusMessage
                  : l10n.changeStatusMessage,
              icon: Icons.edit_outlined,
              onTap: () => _editMessage(host, ref),
            ),
          ),
          if (status.message.isNotEmpty)
            ContextMenuRow(
              action: CardAction(
                label: l10n.clearStatusMessage,
                icon: Icons.backspace_outlined,
                onTap: () => controller.set(status.copyWith(message: '')),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Text(
              l10n.someServersTurnPresence,
              style: context.text.timestamp.copyWith(color: colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// A status message only takes effect with Save.
Future<void> _editMessage(BuildContext context, WidgetRef ref) async {
  final current = ref.read(ownStatusProvider);
  // Taken now: [ref] belongs to the status card, which is gone by the time
  // the dialog returns.
  final controller = ref.read(ownStatusProvider.notifier);
  final saved = await showDialog<String>(
    context: context,
    builder: (_) => _StatusMessageDialog(initial: current.message),
  );
  if (saved == null) return;
  await controller.set(current.copyWith(message: saved.trim()));
}

/// Owns its text field's controller, so the field can still be drawn while
/// the dialog fades out after Save.
class _StatusMessageDialog extends StatefulWidget {
  const _StatusMessageDialog({required this.initial});

  final String initial;

  @override
  State<_StatusMessageDialog> createState() => _StatusMessageDialogState();
}

class _StatusMessageDialogState extends State<_StatusMessageDialog> {
  late final _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(l10n.statusMessage, style: context.text.title),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const Key('status_message_field'),
          controller: _field,
          autofocus: true,
          maxLength: 100,
          decoration: InputDecoration(hintText: l10n.whatUp),
          onSubmitted: (text) => Navigator.of(context).pop(text),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('status_message_save'),
          onPressed: () => Navigator.of(context).pop(_field.text),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    super.key,
    required this.kind,
    required this.selected,
    required this.onTap,
  });

  final StatusKind kind;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) {
        final fg = hovered ? colors.textOnAccent : colors.textPrimary;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: ShapeDecoration(
            color: hovered
                ? colors.menuHighlight
                : selected
                ? colors.listItemHover
                : null,
            shape: shapes.rounded(
              (shapes.cardRadius * 0.5).clamp(3.0, 12.0).toDouble(),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: ShapeDecoration(
                  color: kind.colorIn(colors),
                  shape: const CircleBorder(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kind.label,
                      style: context.text.username.copyWith(color: fg),
                    ),
                    Text(
                      kind.hint,
                      style: context.text.timestamp.copyWith(
                        color: fg.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check, size: 16, color: fg),
            ],
          ),
        );
      },
    );
  }
}
