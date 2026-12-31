// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../people/starting_chats.dart';
import '../location/location_widgets.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/plain_sends.dart';
import '../../../core/matrix/transfers.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../attachments/attachment_errors.dart';
import '../attachments/attachment_kind.dart';
import '../attachments/media_prefs.dart';
import 'attachment_card.dart';
import 'attachment_image.dart';
import 'formatted_body.dart';
import 'linkified_text.dart';
import '../link_previews/link_preview_card.dart';
import '../message_deletion.dart';
import '../message_links.dart';
import '../polls/poll_view.dart';
import '../voice_messages/voice_message_content.dart';
import '../voice_messages/voice_message_view.dart';
import 'transfer_progress.dart';
import 'verification_request_row.dart';
import '../verification_request.dart';
import '../../../l10n/l10n.dart';
import '../../../l10n/matrix_localizations.dart';
import '../../common/emoji_text.dart';

const _localizations = HardlineMatrixLocalizations();

/// The content of one message row, below the sender line.
///
/// Branches on [AttachmentKind] rather than adding a variant to `TimelineItem`.
/// The sealed variants there encode *row shape* — avatar, gutter, hover, the
/// mention wash — and an attachment message is still an ordinary message in all
/// of those respects. It also has to keep grouping with the sender's text
/// messages, which `message_grouping.dart` does by event type alone; a new
/// variant would invite someone to "fix" that and silently break it.
///
/// The exhaustiveness guarantee is relocated, not abandoned: the switch below
/// covers every [AttachmentKind], and `attachmentKindOf` is unit-tested.
class MessageBody extends StatelessWidget {
  const MessageBody({
    super.key,
    required this.event,
    required this.isPending,
    this.edited = false,
    this.original,
    this.verification,
  });

  final Event event;

  /// The message as first sent, where [event] is an edit of it.
  final Event? original;
  final bool isPending;

  /// For a verification request: what the room recorded. See `MessageItem`.
  final VerificationRecord? verification;

  /// Adds the "(edited)" marker after the text or the caption.
  final bool edited;

  @override
  Widget build(BuildContext context) {
    if (event.redacted) return _Deleted(event: event);
    if (isPollStart(event)) return PollView(event: event);
    if (event.messageType == MessageTypes.Location) {
      return LocationCard(event: event);
    }
    // Decided by the record, which is computed from the message as first
    // sent: an edit cannot turn an ordinary message into a request card,
    // nor a request into text.
    if (verification case final record?) {
      return VerificationRequestRow(event: event, record: record);
    }
    final kind = attachmentKindOf(event);
    if (kind == null) {
      final text = _Text(event: event, isPending: isPending, edited: edited);
      if (isPending) return text;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          text,
          LinkPreviews(event: event),
        ],
      );
    }

    // An edit changes the caption only: the attachment is long on the server,
    // whatever becomes of the edit.
    final uploading = isPending && !edited;
    final source = attachmentSource(event, original);
    // Ogg/Opus audio plays in place; other audio stays a file card.
    final voice =
        kind == AttachmentKind.audio && isPlayableVoiceContent(event.content);
    // Element names its voice messages "Voice message" in the body and
    // "Voice message.ogg" in the file name, which reads as a caption.
    final caption = isVoiceMessageContent(event.content)
        ? null
        : captionOf(event, original);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (event.status.isError && !edited)
          _FailedUpload(event: event)
        else
          switch (kind) {
            AttachmentKind.audio when voice => VoiceMessageView(
              event: source,
              isPending: uploading,
            ),
            AttachmentKind.image ||
            AttachmentKind.video when uploading => Stack(
              alignment: Alignment.center,
              children: [
                AttachmentImage(
                  event: source,
                  kind: kind,
                  isPending: uploading,
                ),
                UploadRing(event: source),
              ],
            ),
            AttachmentKind.image || AttachmentKind.video => Consumer(
              builder: (context, ref, _) =>
                  ref.watch(mediaPrefsProvider).loadsOnItsOwn(source)
                  ? AttachmentImage(
                      event: source,
                      kind: kind,
                      isPending: uploading,
                    )
                  // Too large to load on its own, or previews are off: a
                  // card with the size and a download button instead.
                  : AttachmentCard(
                      event: source,
                      kind: kind,
                      isPending: uploading,
                    ),
            ),
            AttachmentKind.audio || AttachmentKind.file => AttachmentCard(
              event: source,
              kind: kind,
              isPending: uploading,
            ),
          },
        // The upload shows on the element itself: a ring over a picture, a
        // bar under a file.
        if (uploading &&
            !event.status.isError &&
            (kind == AttachmentKind.audio || kind == AttachmentKind.file))
          UploadBar(event: source),
        if (caption != null) ...[
          const SizedBox(height: 4),
          LinkifiedText(
            text: caption,
            style: context.text.messageBody.copyWith(
              color: isPending && edited ? context.colors.textMuted : null,
            ),
            suffix: edited ? _editedSuffix : null,
            suffixStyle: _suffixStyle(context),
          ),
        ],
      ],
    );
  }
}

const _editedSuffix = ' (edited)';

TextStyle _suffixStyle(BuildContext context) =>
    context.text.timestamp.copyWith(fontSize: context.text.sized(10));

class _Text extends StatelessWidget {
  const _Text({
    required this.event,
    required this.isPending,
    required this.edited,
  });

  final Event event;
  final bool isPending;
  final bool edited;

  @override
  Widget build(BuildContext context) {
    final style = context.text.messageBody.copyWith(
      color: isPending
          ? context.colors.textMuted
          : context.text.messageBody.color,
    );
    final suffix = edited ? _editedSuffix : null;
    final suffixStyle = _suffixStyle(context);

    // Formatted text is drawn from its HTML. Only for the message types that
    // are text: a formatted caption or an unknown type falls back to the
    // plain body below.
    final html = _formattedBody(event);
    if (html != null) {
      return FormattedBody(
        html: html,
        style: style,
        mentions: _mentionNames(event),
        suffix: suffix,
        suffixStyle: suffixStyle,
      );
    }

    // Resolves replies, edits and non-text message types to something
    // presentable, and handles pending sends. `plaintextBody: true` keeps the
    // body the literal text the sender typed.
    final body = event.calcLocalizedBodyFallback(
      _localizations,
      hideReply: true,
      hideEdit: true,
      plaintextBody: true,
    );

    return LinkifiedText(
      text: body,
      mentions: _mentionNames(event),
      suffix: suffix,
      suffixStyle: suffixStyle,
      style: style,
    );
  }
}

/// The HTML to draw for a text message, or null to draw the plain body.
///
/// The reply fallback is stripped by the sanitizer; what is left after it
/// may be nothing, for a client that put the whole message in the fallback.
String? _formattedBody(Event event) {
  if (!event.isRichMessage || event.redacted) return null;
  if (!const {
    MessageTypes.Text,
    MessageTypes.Notice,
    MessageTypes.Emote,
  }.contains(event.messageType)) {
    return null;
  }
  final html = event.formattedText;
  final withoutFallback = stripHtmlReplyFallback(html);
  if (withoutFallback.trim().isEmpty) return null;
  if (event.messageType != MessageTypes.Emote) return withoutFallback;
  // "/me waves" is drawn "* Alice waves", as the plain fallback would be.
  final name = const HtmlEscape().convert(
    displaySafeName(event.senderFromMemoryOrFallback.calcDisplayname()),
  );
  return '* $name $withoutFallback';
}

/// [html] without its `<mx-reply>…</mx-reply>` blocks.
///
/// Not `<mx-reply>.*?</mx-reply>` as one pattern: that tries every opening
/// tag against the rest of the text, so a body of many unclosed tags costs
/// time quadratic in its length — and this runs on every build of the tile.
/// Once an opening tag has no closing one after it, no later one can have
/// one either, so the search can stop there and stays linear.
String stripHtmlReplyFallback(String html) {
  final out = StringBuffer();
  var from = 0;
  while (true) {
    final open = _replyOpen.allMatches(html, from).firstOrNull;
    if (open == null) break;
    final close = _replyClose.allMatches(html, open.end).firstOrNull;
    if (close == null) break;
    out.write(html.substring(from, open.start));
    from = close.end;
  }
  if (from == 0) return html;
  out.write(html.substring(from));
  return out.toString();
}

final _replyOpen = RegExp('<mx-reply>', caseSensitive: false);
final _replyClose = RegExp('</mx-reply>', caseSensitive: false);

/// The people this message names, as user id to display name.
///
/// Read from `m.mentions.user_ids` — the list the homeserver's push rules act
/// on — rather than from the text or from `formatted_body`. That keeps the
/// body the literal characters the sender typed, which is the property the
/// link handling above depends on, while still drawing a pill for each name.
///
/// Names come from the room's member state so the pill says what the reader's
/// client calls that person, not what the sender's did. A user the room has
/// never loaded resolves to their id, which is honest and still clickable.
Map<String, String> _mentionNames(Event event) {
  final ids = {
    ...event.mentions.userIds,
    ...linkedUserIds(event.formattedText),
  };
  if (ids.isEmpty) return const {};

  final room = event.room;
  return {
    for (final id in ids)
      id: displaySafeName(
        room.unsafeGetUserFromMemoryOrFallback(id).calcDisplayname(),
        fallback: id,
      ),
  };
}

/// A failed upload, with the two things worth offering: try again, or drop it.
class _FailedUpload extends StatefulWidget {
  const _FailedUpload({required this.event});

  final Event event;

  @override
  State<_FailedUpload> createState() => _FailedUploadState();
}

class _FailedUploadState extends State<_FailedUpload> {
  bool _busy = false;
  String? _error;

  Future<void> _retry() async {
    if (_busy || isHeldBack(context, widget.event.room.id)) return;
    setState(() => _busy = true);
    try {
      // Reads the bytes back out of the SDK's cache and re-enters
      // sendFileEvent. Throws FileNoLongerInCacheException once the cache has
      // expired, which is a different message and leaves only Remove.
      await Transfers.instance.sending(
        () => sendingFiles(widget.event.room, widget.event.sendAgain),
      );
    } catch (error) {
      debugPrint('Could not retry ${widget.event.eventId}: $error');
      if (mounted) setState(() => _error = describeAttachmentError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    try {
      await widget.event.cancelSend();
    } catch (error) {
      debugPrint('Could not remove ${widget.event.eventId}: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final name =
        widget.event.content.tryGet<String>('filename') ?? widget.event.body;
    final error = _error;

    return Container(
      constraints: const BoxConstraints(maxWidth: 400),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.attachmentCard,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.danger),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: colors.danger),
              const SizedBox(width: 8),
              Expanded(
                child: EmojiText(
                  error ?? l10n.couldNotUploadName(name),
                  style: context.text.subtitle.copyWith(color: colors.danger),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // A file that is no longer cached can never be retried, so the
              // button would be a lie.
              if (error == null)
                TextButton(
                  onPressed: _busy ? null : _retry,
                  child: Text(l10n.retry),
                ),
              TextButton(
                onPressed: _busy ? null : _remove,
                child: Text(
                  l10n.remove,
                  style: TextStyle(color: colors.textMuted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What is left of a deleted message: who removed it, and why if they said.
class _Deleted extends StatelessWidget {
  const _Deleted({required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.text.messageBody.copyWith(
      color: colors.textMuted,
      fontStyle: FontStyle.italic,
    );
    return Row(
      key: const Key('message_deleted'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.delete_outline,
          size: context.text.sized(15),
          color: colors.textMuted,
        ),
        const SizedBox(width: 6),
        Flexible(child: Text(deletedMessageLabel(event), style: style)),
      ],
    );
  }
}

/// The users a formatted body links to with `matrix.to`, whether or not
/// `m.mentions` names them, so each pill shows a name this client knows.
@visibleForTesting
Set<String> linkedUserIds(String html) {
  if (!html.contains('matrix.to')) return const {};
  return {
    for (final match in _userLink.allMatches(html))
      if (Uri.tryParse(_unescape(match.group(1)!)) case final uri?)
        if (parseMatrixTo(uri)?.identifier case final id?
            when id.startsWith('@'))
          id,
  };
}

final _userLink = RegExp(r"""href\s*=\s*["']([^"']*matrix\.to/#/[^"']*)["']""");

String _unescape(String attribute) => attribute.replaceAll('&amp;', '&');
