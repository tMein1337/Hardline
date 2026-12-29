// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../polls/poll_view.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/hoverable.dart';
import '../attachments/attachment_kind.dart';
import '../timeline_provider.dart';
import '../../../l10n/l10n.dart';
import '../../../l10n/matrix_localizations.dart';
import '../../common/emoji_text.dart';

const _localizations = HardlineMatrixLocalizations();

/// One line of what a message says, for a quote or a banner.
///
/// Plain text with the reply fallback and the edit marker stripped, and line
/// breaks folded into spaces: a quote is a reminder of the message, not the
/// message, and must stay one line high.
String messageSnippet(Event event) {
  final question = pollQuestion(event);
  if (question != null) return l10n.pollQuestion(question);
  return _bodySnippet(event);
}

String _bodySnippet(Event event) => event
    .calcLocalizedBodyFallback(
      _localizations,
      hideReply: true,
      hideEdit: true,
      plaintextBody: true,
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// The text of [shown] as its author would edit it: the plain body with any
/// reply fallback removed, line breaks kept. For an attachment, its caption.
/// [original] is the message as first sent.
String editableText(Event shown, [Event? original]) =>
    attachmentKindOf(shown) != null
    ? captionOf(shown, original) ?? ''
    : shown.calcLocalizedBodyFallback(
        _localizations,
        hideReply: true,
        hideEdit: true,
        plaintextBody: true,
      );

/// The quote above a reply: a small card with a bar in the colour of whoever
/// is answered, "Reply to Name" and the first line of what they said.
/// Clicking it jumps to the message.
class ReplyPreview extends ConsumerWidget {
  const ReplyPreview({
    super.key,
    required this.roomId,
    required this.replyToEventId,
  });

  final String roomId;
  final String replyToEventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(timelineControllerProvider(roomId));

    // Loaded is the common case — people answer what is on screen — and is
    // answered synchronously, so the quote does not flicker in on every
    // rebuild of the list.
    final loaded = controller.loadedDisplayEvent(replyToEventId);
    if (loaded != null) return _quote(context, ref, loaded);

    return FutureBuilder<Event?>(
      future: controller.fetchEvent(replyToEventId),
      builder: (context, snapshot) {
        final event = snapshot.data;
        if (event != null) return _quote(context, ref, event);
        return _ReplyCard(
          onTap: null,
          barColor: context.colors.dividerStrong,
          semanticLabel: null,
          header: null,
          snippet: Text(
            snapshot.connectionState == ConnectionState.done
                ? l10n.originalMessageNotAvailable
                : l10n.loadingReply,
            style: _snippetStyle(context).copyWith(
              color: context.colors.textMuted,
              fontStyle: FontStyle.italic,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      },
    );
  }

  Widget _quote(BuildContext context, WidgetRef ref, Event event) {
    final colors = context.colors;
    final mine = event.senderId == event.room.client.userID;
    final name = mine
        ? l10n.you
        : displaySafeName(event.senderFromMemoryOrFallback.calcDisplayname());

    return _ReplyCard(
      cardKey: const Key('reply_preview'),
      onTap: () => jumpToMessage(ref, roomId, replyToEventId),
      barColor: colors.avatarColorAwayFromAccent(event.senderId),
      semanticLabel: l10n.jumpToMessageFromName(name),
      header: name,
      snippet: EmojiText(
        event.redacted ? l10n.messageDeleted : messageSnippet(event),
        style: event.redacted
            ? _snippetStyle(
                context,
              ).copyWith(color: colors.textMuted, fontStyle: FontStyle.italic)
            : _snippetStyle(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

TextStyle _snippetStyle(BuildContext context) => context.text.messageBody
    .copyWith(fontSize: context.text.sized(13), height: 1.4);

/// The card itself: a rounded, lightly filled box with a coloured bar down
/// its left edge, at most a comfortable reading width, brighter under the
/// pointer when it can be clicked.
class _ReplyCard extends StatelessWidget {
  const _ReplyCard({
    this.cardKey,
    required this.onTap,
    required this.barColor,
    required this.semanticLabel,
    required this.header,
    required this.snippet,
  });

  /// Widest the card gets, so a quote in a wide chat stays a quote rather
  /// than a banner across the whole timeline.
  static const maxWidth = 520.0;

  /// On the card itself rather than the row it sits in, which is wider.
  final Key? cardKey;
  final VoidCallback? onTap;
  final Color barColor;
  final String? semanticLabel;

  /// Who is answered, shown as "Reply to [header]"; null for the loading and
  /// missing states, which only have the line below.
  final String? header;
  final Widget snippet;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final labelStyle = text.messageBody.copyWith(
      fontSize: text.sized(12),
      height: 1.3,
      color: colors.textMuted,
    );
    final name = header;

    final card = Hoverable(
      onTap: onTap,
      focusable: onTap != null,
      cursor: onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      builder: (context, hovered) => ClipPath(
        clipper: ShapeBorderClipper(shape: context.shapes.row()),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(9, 6, 10, 6),
          decoration: BoxDecoration(
            // Drawn from the text colour so it lifts off light and dark
            // timelines alike, and off a hovered message row behind it.
            color: colors.textPrimary.withValues(
              alpha: hovered && onTap != null ? 0.09 : 0.05,
            ),
            border: Border(left: BorderSide(color: barColor, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (name != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 1),
                  child: Row(
                    children: [
                      Icon(
                        Icons.reply,
                        size: text.sized(13),
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Text(l10n.replyToLead, style: labelStyle),
                      Flexible(
                        child: EmojiText(
                          name,
                          style: labelStyle.copyWith(
                            color: colors.textHeader,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              snippet,
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Semantics(
            key: cardKey,
            button: onTap != null,
            label: semanticLabel,
            child: card,
          ),
        ),
      ),
    );
  }
}
