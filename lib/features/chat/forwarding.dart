// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Forwarding a message into another room.
//
// Pure apart from the one send at the bottom, so what goes out can be tested
// without a homeserver — the same split as `message_content.dart`.

import 'package:matrix/matrix.dart';
import '../../core/matrix/hardline_client.dart';
import '../../l10n/l10n.dart';

/// Event types a message can be forwarded as.
///
/// Polls are left out: a forwarded poll would be a fresh poll with nobody's
/// votes, which is not the thing that was forwarded.
const forwardableEventTypes = {EventTypes.Message, EventTypes.Sticker};

/// Whether [original] may be forwarded, shown as [shown] (its newest edit).
///
/// The original decides whether it exists on the server yet: a message still
/// sending has no id, and an attachment still uploading has no `url` to pass
/// on. [shown] decides what kind of message it is now.
bool canForward(Event original, Event shown) =>
    original.status.isSent && forwardContent(shown) != null;

/// The content to send in another room so it shows [shown] again, or null
/// when [shown] is nothing that can be forwarded.
///
/// [shown] is what is on screen: the newest edit, whose content the SDK has
/// already swapped for its `m.new_content`, so an edited message is forwarded
/// as it reads now and not as it was first typed.
///
/// What is kept is the message itself — text, formatting, and for an
/// attachment its `url` or encrypted `file` block, so the media is not
/// uploaded a second time. What is dropped is what ties it to where it came
/// from:
///
///  * `m.relates_to` — a reply, thread or edit points at an event in the old
///    room, which the new room has never seen;
///  * the reply fallback quoted at the top of `body` and `formatted_body`,
///    for the same reason: it would quote a message nobody there can open;
///  * `m.mentions` — forwarding is not saying it again, so nobody who was
///    pinged by the original is pinged a second time in a room they may not
///    even be in. An empty block is sent rather than none, so clients that
///    fall back to scanning the body for names do not ping either.
///
/// An encrypted attachment's `file` block carries the key to its media.
/// Forwarding it hands that key to the target room, which is what forwarding
/// a picture means — the same thing every other client does.
Map<String, Object?>? forwardContent(Event shown) {
  if (shown.redacted || !forwardableEventTypes.contains(shown.type)) {
    return null;
  }
  final msgtype = shown.content['msgtype'];
  if (shown.type == EventTypes.Message) {
    if (msgtype is! String || msgtype.isEmpty) return null;
    // A verification request is a conversation with one device, not a
    // message anybody else could act on.
    if (msgtype.startsWith('m.key.verification')) return null;
  }

  final content = Map<String, Object?>.of(_deepCopy(shown.content));
  final relation = shown.content['m.relates_to'];
  final hadReply = relation is Map && relation['m.in_reply_to'] is Map;
  content
    ..remove('m.relates_to')
    ..remove('m.new_content')
    ..['m.mentions'] = <String, Object?>{};

  if (hadReply) {
    final body = content['body'];
    if (body is String) content['body'] = stripReplyFallback(body);
    final formatted = content['formatted_body'];
    if (formatted is String) {
      content['formatted_body'] = formatted.replaceAll(_htmlReplyFallback, '');
    }
  }
  return content;
}

/// [body] without the `> <@sender> quoted text` lines a reply starts with.
///
/// The same pattern the SDK uses when it hides the fallback on screen, so
/// what is forwarded is what was read — except that a quoted line may not
/// contain `\r`: with `[^\n]*` a CRLF line could be matched two ways, and a
/// fallback without the blank line after it backtracked exponentially.
String stripReplyFallback(String body) => body.replaceFirst(
  RegExp(r'^>( \*)? <[^>]+>[^\n\r]+\r?\n(> [^\r\n]*\r?\n)*\r?\n'),
  '',
);

final _htmlReplyFallback = RegExp(
  '<mx-reply>.*</mx-reply>',
  caseSensitive: false,
  dotAll: true,
);

Object? _deepCopyValue(Object? value) => switch (value) {
  Map() => _deepCopy(value),
  List() => [for (final item in value) _deepCopyValue(item)],
  _ => value,
};

Map<String, Object?> _deepCopy(Map map) => {
  for (final entry in map.entries)
    entry.key as String: _deepCopyValue(entry.value),
};

/// Rooms [shown] can be forwarded into: every joined room that is not a
/// space and where this account may post, in the SDK's order (favourites,
/// then most recently active).
///
/// The room it came from is included. Forwarding there is how a message from
/// far up the history is brought back to the bottom, and leaving it out would
/// make a room that is missing from the list look like a bug.
List<Room> forwardTargets(Client client, Event shown) => [
  for (final room in roomsToShow(client))
    if (!room.isSpace &&
        room.membership == Membership.join &&
        room.canSendEvent(shown.type))
      room,
];

/// Sends [shown] into [target] as a new message.
///
/// Throws when the server refuses it. The SDK reports most refusals by
/// returning null instead (and marks its local echo as failed), so that is
/// turned into an exception here: the caller wants one answer, not two.
Future<void> forwardMessage(Room target, Event shown) async {
  final content = forwardContent(shown);
  if (content == null) {
    throw ArgumentError(l10n.messageCannotForwarded);
  }
  // Another one if the rooms were loaded anew since.
  final client = target.client;
  if (client is HardlineClient) await client.bringBack(target.id);
  final room = client.getRoomById(target.id);
  if (room == null) throw StateError(l10n.syncNotReady);
  final eventId = await room.sendEvent(content, type: shown.type);
  if (eventId == null) {
    throw StateError(l10n.serverDidNotAccept);
  }
}
