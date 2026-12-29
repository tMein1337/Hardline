// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../l10n/l10n.dart';

import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../activity/widgets/user_context_menu.dart';
import '../../people/person_cards.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import 'message_actions.dart';
import '../../phone/phone_layout.dart';
import '../../phone/phone_message.dart';
import '../reactions.dart';
import 'message_body.dart';
import 'message_menu.dart';
import 'reaction_row.dart';
import 'read_marks.dart';
import '../read_receipts.dart';
import 'reply_preview.dart';
import '../threads/thread_summary.dart';
import '../threads/thread_summary_row.dart';
import '../verification_request.dart';
import '../../../core/util/display_name.dart';
import '../../common/emoji_text.dart';

/// How long the jump-to wash takes to appear and to fade.
const _highlightFade = Duration(milliseconds: 400);

/// How far a row's wash keeps off the edges of the timeline, so it reads as a
/// rounded patch on the plate rather than a band across it.
const _washInset = 8.0;

/// A chat message row.
///
/// Handles both shapes a message can take: a full row with avatar, name and
/// timestamp when the message starts a block, and a bare continuation line
/// otherwise — indented to align with the text above it, with the timestamp
/// revealed in the left gutter on hover.
class MessageTile extends StatelessWidget {
  const MessageTile({
    super.key,
    required this.event,
    required this.showHeader,
    Event? original,
    this.edited = false,
    this.reactions = const [],
    this.highlighted = false,
    this.anchorKey,
    this.thread,
    this.readMarks,
    this.pinned = false,
    this.verification,
  }) : original = original ?? event;

  /// For a verification request: what the room recorded. See `MessageItem`.
  final VerificationRecord? verification;

  /// Whether the message is pinned in its room, which its header says.
  final bool pinned;

  /// The thread under this message, drawn below it as a way in.
  final ThreadSummary? thread;

  /// Whether [event] is an edit, which is said in the row.
  final bool edited;

  /// The reactions drawn under the message.
  final List<ReactionSummary> reactions;

  /// What to draw — the newest edit's content for an edited message.
  final Event event;

  /// The message as first sent. Replies, reactions and edits point at its id,
  /// and only it still carries the reply relation once a message is edited.
  final Event original;
  final bool showHeader;

  /// Whether this is the message somebody jumped to. Washed rather than
  /// outlined, and fades on its own — see `message_list.dart`.
  final bool highlighted;

  /// Scroll target, set only on the highlighted row.
  ///
  /// Cannot be the widget's own `key`: that is already the event id, which is
  /// what keeps element identity stable as the list is rebuilt.
  final GlobalKey? anchorKey;

  /// Who else has read up to this message. Null while read receipts are not
  /// shown at all, which also gives back the gutter they are drawn in.
  final List<ReadMark>? readMarks;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final metrics = context.metrics;
    final sender = event.senderFromMemoryOrFallback;
    final senderName = displaySafeName(sender.calcDisplayname());

    final isPending = !event.status.isSent;
    final isMention = event.mentions.userIds.contains(event.room.client.userID);
    // A message in a thread that answers nobody in particular still names
    // the thread's newest message, for clients without threads. That is a
    // fallback, not a reply, and gets no quote.
    final replyTo = original.inReplyToEventId(includingFallback: false);
    final marks = readMarks;
    // A phone has no hover: a message is held down or swiped instead.
    final phone = isPhoneLayout(context);

    Widget tile({bool menuOpen = false}) => Hoverable(
      cursor: SystemMouseCursors.basic,
      builder: (context, pointed) {
        // The menu's card takes the pointer off the message, which stays
        // highlighted all the same: it is the one the menu is about.
        final hovered = pointed || menuOpen;
        // The jump target is washed in the text colour and outlined, as in
        // the design concept: never the accent. "Someone said your name" and
        // "this is the message you asked for" are different facts, and the
        // mention wash follows the accent, so sharing it would make a jump
        // look like a mention.
        final background = highlighted
            ? colors.textPrimary.withValues(alpha: hovered ? 0.11 : 0.08)
            : isMention
            ? (hovered
                  ? colors.mentionHoverBackground
                  : colors.mentionBackground)
            : (hovered ? colors.messageHover : Colors.transparent);

        // The text stays where it was; only the wash moves in from the edges.
        final inset = metrics.contentPadding < _washInset
            ? metrics.contentPadding
            : _washInset;
        final row = AnimatedContainer(
          key: anchorKey,
          duration: _highlightFade,
          curve: Curves.easeOut,
          margin: EdgeInsets.symmetric(horizontal: inset),
          decoration: ShapeDecoration(
            shape: context.shapes.row(),
            color: background,
          ),
          // The outline keeps the jump target findable while scrolling past.
          // Drawn on top rather than as the background's border, which would
          // pad the row and nudge the timeline as it fades in and out.
          foregroundDecoration: highlighted
              ? ShapeDecoration(
                  shape: context.shapes.row(
                    BorderSide(
                      color: colors.textPrimary.withValues(alpha: 0.18),
                    ),
                  ),
                )
              : null,
          padding: EdgeInsets.only(
            left: metrics.contentPadding - inset,
            right: metrics.contentPadding - inset,
            top: showHeader
                ? metrics.messageBlockSpacing
                : metrics.messageGroupSpacing,
            bottom: 2,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A message that mentions you (which includes a reply to you,
              // where the sender's client lists you in m.mentions) is marked
              // by its light wash alone.
              SizedBox(
                width: metrics.avatarSize,
                child: showHeader
                    ? _SenderTarget(
                        event: event,
                        senderName: senderName,
                        sender: sender,
                        child: MxAvatar(
                          name: senderName,
                          seed: event.senderId,
                          mxcUri: sender.avatarUrl?.toString(),
                          size: metrics.avatarSize,
                        ),
                      )
                    // Continuation: the gutter shows the time on hover only,
                    // and a pin where the message is pinned.
                    : pinned && !hovered
                    ? Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Icon(
                          Icons.push_pin_outlined,
                          key: const Key('message_pinned_mark'),
                          size: 12,
                          color: colors.textMuted,
                        ),
                      )
                    : Opacity(
                        opacity: hovered ? 1 : 0,
                        child: Text(
                          formatClockTime(event.originServerTs.toLocal()),
                          style: context.text.timestamp.copyWith(
                            fontSize: context.text.sized(10),
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
              ),
              SizedBox(width: metrics.avatarGutter),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showHeader) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: _SenderTarget(
                              event: event,
                              senderName: senderName,
                              sender: sender,
                              child: EmojiText(
                                senderName,
                                style: context.text.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatMessageTimestamp(
                              event.originServerTs.toLocal(),
                            ),
                            style: context.text.timestamp,
                          ),
                          if (pinned) const _PinnedMark(),
                        ],
                      ),
                      const SizedBox(height: 2),
                    ],
                    if (replyTo != null)
                      ReplyPreview(
                        roomId: event.roomId!,
                        replyToEventId: replyTo,
                      ),
                    MessageBody(
                      // A request is drawn from the message as first sent;
                      // see `MessageBody`.
                      event: verification == null ? event : original,
                      original: original,
                      isPending: isPending,
                      edited: edited,
                      verification: verification,
                    ),
                    ReactionRow(original: original, reactions: reactions),
                    if (thread case final thread?)
                      ThreadSummaryRow(root: original, summary: thread),
                  ],
                ),
              ),
              if (marks != null) const SizedBox(width: kReadMarksGutter),
            ],
          ),
        );

        return Stack(
          children: [
            row,
            if (marks != null && marks.isNotEmpty)
              Positioned(
                right: metrics.contentPadding,
                bottom: 3,
                child: ReadMarks(room: event.room, marks: marks),
              ),
            // Nothing is left of a deleted message to answer, react to or copy.
            if (pointed && !menuOpen && !phone && !original.redacted)
              Positioned(
                top: 2,
                right: metrics.contentPadding,
                child: MessageActionBar(original: original, shown: event),
              ),
          ],
        );
      },
    );
    // Nothing is left of a deleted message to offer a menu for.
    if (!phone && original.redacted) return tile();
    if (!phone) {
      return MessageMenuRegion(
        original: original,
        shown: event,
        builder: (context, open) => tile(menuOpen: open),
      );
    }
    return PhoneMessageGestures(
      original: original,
      shown: event,
      reactions: reactions,
      child: tile(),
    );
  }
}

/// "Pinned" after the time of a pinned message.
class _PinnedMark extends StatelessWidget {
  const _PinnedMark();

  @override
  Widget build(BuildContext context) {
    final muted = context.colors.textMuted;
    return Padding(
      key: const Key('message_pinned_mark'),
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.push_pin_outlined, size: 12, color: muted),
          const SizedBox(width: 3),
          Text(l10n.pinnedTab, style: context.text.timestamp),
        ],
      ),
    );
  }
}

/// Right-click on a sender's avatar or name opens what can be done about them.
///
/// A left click opens the profile card, which only a tap triggers, so
/// dragging across the name still selects.
class _SenderTarget extends StatelessWidget {
  const _SenderTarget({
    required this.event,
    required this.senderName,
    required this.sender,
    required this.child,
  });

  final Event event;
  final String senderName;
  final User sender;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final person = PersonRef(
      userId: event.senderId,
      displayName: senderName,
      avatarMxc: sender.avatarUrl?.toString(),
      roomId: event.room.id,
    );
    return RightClickRegion(
      onRightClick: (_) => UserContextMenu.show(
        context,
        userId: event.senderId,
        displayName: senderName,
        avatarMxc: sender.avatarUrl?.toString(),
        seenIn: event.room.id,
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showProfileCard(context, person),
        child: child,
      ),
    );
  }
}
