// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The content of the messages this client sends, as plain maps.
//
// Pure, so what goes on the wire can be tested without a homeserver — the
// same reason `mentions.dart` is kept apart from the widgets.

import 'package:matrix/matrix.dart';

import 'attachments/attachment_kind.dart';
import 'markdown_format.dart';
import 'mentions.dart';
import 'voice_messages/voice_message_content.dart';

/// The content of a text message saying [body].
///
/// [body] is Markdown, and goes out as typed; the HTML rendering of it goes
/// alongside as `formatted_body` whenever it says more than the plain text
/// (see `markdown_format.dart`). [candidates] are the room's members, for
/// turning `@name` into a real mention; [alsoMention] adds people the text
/// does not name, such as the sender of the message a reply answers.
Map<String, Object?> textMessageContent(
  String body, {
  List<MentionCandidate> candidates = const [],
  Set<String> alsoMention = const {},
  String msgtype = MessageTypes.Text,
}) {
  final mentioned = {...mentionedUserIds(body, candidates), ...alsoMention};
  final html = markdownToMatrixHtml(body, candidates: candidates);
  final mentionsRoom = _roomMention.hasMatch(body);

  return {
    'msgtype': msgtype,
    'body': body,
    if (html != null) ...{
      'format': 'org.matrix.custom.html',
      'formatted_body': html,
    },
    if (mentioned.isNotEmpty || mentionsRoom)
      'm.mentions': {
        ...mentionsBlock(mentioned),
        if (mentionsRoom) 'room': true,
      },
  };
}

/// `@room` as a word of its own, which pings everybody who may be pinged.
/// Permission is the homeserver's to check, not ours.
final _roomMention = RegExp(r'(^|\s)@room\b');

/// The content of the attachment [content] with [caption] instead of the one
/// it has. An empty [caption] leaves it without one.
///
/// An edit replaces the whole message, so everything that makes up the
/// attachment stays in: its `url` or encrypted `file` block, and its `info`.
/// [original] is the message as first sent, where [content] is of an edit: it
/// has the file name when another client left that out of the edit.
Map<String, Object?> captionedContent(
  Map<String, Object?> content,
  String caption, {
  Map<String, Object?>? original,
  List<MentionCandidate> candidates = const [],
}) {
  // Clients that predate captions send only a body, which is the file name.
  final name =
      content['filename'] ??
      original?['filename'] ??
      bodyWithoutQuote(original ?? content);
  final body = caption.trim();
  return {
    for (final MapEntry(:key, :value) in content.entries)
      if (!_captionKeys.contains(key)) key: value,
    'filename': name,
    'body': name,
    if (body.isNotEmpty)
      ...textMessageContent(
        body,
        candidates: candidates,
        msgtype: content['msgtype']! as String,
      ),
  };
}

/// What belongs to a caption or to one version of a message, rather than to
/// the attachment.
const _captionKeys = {
  'format',
  'formatted_body',
  'm.mentions',
  'm.relates_to',
  'm.new_content',
};

/// The content of an edit replacing [originalEventId] with [newContent].
///
/// Shaped as the spec asks (`m.replace`):
///
///  * `m.new_content` is the whole new message, and is what every client that
///    understands edits draws;
///  * the top level is a fallback for clients that do not, so its body is the
///    new text marked with an asterisk, the way people mark a correction by
///    hand. An attachment is repeated there too, or they would draw a broken
///    one;
///  * the top-level `m.mentions` holds only the people the edit names who the
///    message did not name before. Anybody already mentioned was notified
///    once, and repeating it on every typo fix would notify them again.
Map<String, Object?> editContent(
  Map<String, Object?> newContent, {
  required String originalEventId,
  Set<String> previouslyMentioned = const {},
}) {
  final mentions = newContent['m.mentions'];
  final now = mentions is Map
      ? {...?(mentions['user_ids'] as List?)?.cast<String>()}
      : <String>{};
  final added = now.difference(previouslyMentioned);

  final body = newContent['body'];
  final formatted = newContent['formatted_body'];

  return {
    ...newContent,
    // A file name is not a text to mark: it would read as a caption.
    if (body != newContent['filename']) 'body': '* $body',
    if (formatted is String) 'formatted_body': '* $formatted',
    'm.mentions': mentionsBlock(added),
    'm.new_content': newContent,
    'm.relates_to': {
      'rel_type': RelationshipTypes.edit,
      'event_id': originalEventId,
    },
  };
}

/// Message types that are text, all of which an edit replaces.
const editableMessageTypes = {
  MessageTypes.Text,
  MessageTypes.Emote,
  MessageTypes.Notice,
};

/// Whether editing [original] changes the caption of an attachment, which
/// itself stays as it is.
///
/// Voice messages have none: their body is a fixed text for other clients.
bool hasEditableCaption(Event original) =>
    original.type == EventTypes.Message &&
    attachmentKindOf(original) != null &&
    !isVoiceMessageContent(original.content);

/// Whether [original] is a message this account may edit from the composer.
bool isEditableByMe(Event original) =>
    original.senderId == original.room.client.userID &&
    original.type == EventTypes.Message &&
    !original.redacted &&
    original.status.isSent &&
    (editableMessageTypes.contains(original.messageType) ||
        hasEditableCaption(original));

/// The text "Copy text" puts on the clipboard for [shown], or null when the
/// message has none worth copying.
///
/// [shown] is what is on screen: the newest edit, if any. The reply fallback
/// is left out, and formatted messages are turned into their plain text
/// (the SDK's `plaintextBody`), so what lands on the clipboard is what the
/// reader sees rather than the HTML or a quote of the message it answers.
/// An emote is copied without the `* name` the timeline draws in front of it,
/// the same way the sender typed it.
///
/// Attachments copy their caption; one without a caption has no text, only
/// a file name, and is left to the attachment's own menu.
String? copyableText(Event shown, [Event? original]) {
  if (shown.type != EventTypes.Message || shown.redacted) return null;
  final String text;
  if (editableMessageTypes.contains(shown.messageType)) {
    text = shown.calcUnlocalizedBody(
      hideReply: true,
      hideEdit: true,
      plaintextBody: true,
    );
  } else {
    text = captionOf(shown, original) ?? '';
  }
  return text.trim().isEmpty ? null : text;
}
