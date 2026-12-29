// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../phone/phone_layout.dart';

import '../../../core/util/display_name.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../composer_target.dart';
import 'reply_preview.dart';
import '../../common/emoji_text.dart';

/// The pieces of the composer card in the floating layouts: blocks for what
/// goes out with the next send (reply, poll, files), a line saying what that
/// will be when it is more than one message, and the input row.

/// A block in the composer card: inset, rounded like a row, on a faint fill.
class ComposerBlock extends StatelessWidget {
  const ComposerBlock({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(12, 6, 6, 6),
    this.accentEdge = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// A bar in the accent along the left edge, as on the message replied to.
  final bool accentEdge;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = context.shapes.row();
    Widget body = Padding(padding: padding, child: child);
    if (accentEdge) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: colors.accent, width: 3)),
        ),
        child: body,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: colors.listItemHover,
            shape: shape,
          ),
          child: body,
        ),
      ),
    );
  }
}

/// "Replying to …" or "Editing message", with the way out.
class ComposerTargetBlock extends StatelessWidget {
  const ComposerTargetBlock({
    super.key,
    required this.target,
    required this.onCancel,
  });

  final ComposerTarget target;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final event = target.event;
    final name = displaySafeName(
      event.senderFromMemoryOrFallback.calcDisplayname(),
    );
    final (icon, lead, who) = switch (target) {
      ReplyTarget() => (Icons.reply, l10n.replyingToLead, name),
      EditTarget() => (Icons.edit_outlined, l10n.editingMessage, ''),
    };
    final small = context.text.timestamp;

    return ComposerBlock(
      key: const Key('composer_target_banner'),
      accentEdge: true,
      child: Row(
        children: [
          Icon(icon, size: 14, color: colors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: lead),
                      ...emojiSpans(
                        who,
                        style: TextStyle(
                          color: colors.textHeader,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  style: small.copyWith(color: colors.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                EmojiText(
                  messageSnippet(event),
                  style: small.copyWith(color: colors.textPrimary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          ComposerIconButton(
            key: const Key('composer_target_cancel'),
            icon: Icons.close,
            size: 14,
            tooltip: l10n.cancelEsc,
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

/// Says what the next send will put in the room, when it is more than the
/// text: how many messages, in which order, and that each answers the reply.
///
/// Null when there is nothing worth saying — a plain message, or a reply made
/// of text alone, whose block already says it all.
String? composerSendNote({
  required bool poll,
  required int files,
  required bool hasText,
  String? replyTo,
}) {
  final parts = <String>[];
  var count = 0;
  if (poll) {
    parts.add(l10n.sendNotePoll);
    count++;
  }
  if (files == 0) {
    if (hasText && poll) {
      parts.add(l10n.sendNoteMessage);
      count++;
    }
  } else if (files == 1) {
    parts.add(hasText ? l10n.sendNoteFileWithCaption : l10n.sendNoteFile);
    count++;
  } else {
    if (hasText) {
      parts.add(l10n.sendNoteText);
      count++;
    }
    parts.add(l10n.sendNoteFiles(files));
    count += files;
  }

  final structured = poll || files > 0;
  if (!(count > 1 || (structured && replyTo != null))) return null;

  final joined = parts.join(l10n.sendNoteThen);
  return replyTo == null
      ? l10n.sendNote(count, joined)
      : l10n.sendNoteAsReply(count, joined, replyTo);
}

class ComposerSendNote extends StatelessWidget {
  const ComposerSendNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    key: const Key('composer_send_note'),
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
    child: EmojiText(
      text,
      style: context.text.timestamp.copyWith(color: context.colors.textMuted),
    ),
  );
}

/// A square, softly rounded icon button for the composer row.
class ComposerIconButton extends StatelessWidget {
  const ComposerIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.size = 18,
    this.turns = 0,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final double size;

  /// Rotation, for the plus that turns into a cross while its menu is open.
  final double turns;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // A finger needs more than a pointer does.
    final box = isPhoneLayout(context) ? kPhoneTouchTarget : size + 18;
    return AppTooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: context.shapes.rounded(10),
          hoverColor: colors.listItemHover,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: box,
            height: box,
            decoration: ShapeDecoration(
              color: selected ? colors.cardSelected : null,
              shape: context.shapes.rounded(10),
            ),
            child: AnimatedRotation(
              turns: turns,
              duration: const Duration(milliseconds: 180),
              child: Icon(
                icon,
                size: size,
                color: onPressed == null ? colors.textFaint : colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The round send button, in the accent.
class ComposerSendButton extends StatelessWidget {
  const ComposerSendButton({
    super.key,
    required this.onPressed,
    required this.tooltip,
    this.sending = false,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onPressed != null;
    return AppTooltip(
      message: tooltip,
      child: Material(
        key: const Key('composer_send'),
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: isPhoneLayout(context) ? kPhoneTouchTarget : 36,
            height: isPhoneLayout(context) ? kPhoneTouchTarget : 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled ? colors.accent : colors.listItemHover,
            ),
            child: sending
                ? Padding(
                    padding: const EdgeInsets.all(10),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.textOnAccent,
                    ),
                  )
                : Icon(
                    Icons.arrow_upward_rounded,
                    size: 18,
                    color: enabled ? colors.textOnAccent : colors.textFaint,
                  ),
          ),
        ),
      ),
    );
  }
}
