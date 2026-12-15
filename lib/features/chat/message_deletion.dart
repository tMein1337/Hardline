// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Deleting a message: the rules for who may, and the requests that do it.
//
// Matrix calls it a redaction. The server strips the message down to its
// envelope (who, when, in which room) for everybody, and keeps a note of who
// did it and why. What a reader already has on screen or in a notification
// is out of anybody's reach, which is why the confirmation says so.

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../core/util/display_name.dart';
import '../../l10n/l10n.dart';

/// Key this client puts into the redaction of an edit, holding the id of the
/// message that was edited.
///
/// A redacted event loses its content, `m.relates_to` included, so once an
/// edit has been deleted nothing on it says it was ever an edit. Loaded from
/// the server later it looks exactly like a deleted message of its own, and a
/// message edited twice would leave three "Message deleted" rows behind. The
/// redaction itself is not stripped, so the fact travels on it instead.
/// Other clients ignore unknown keys in a redaction.
const kRedactedEditOfKey = 'io.hardline.edit_of';

/// Whether [redaction] (the content of the event that deleted something) is
/// one this client sent for an edit rather than for a message.
bool isDeletedEdit(Map<String, Object?>? redaction) =>
    redaction?[kRedactedEditOfKey] is String;

/// The content of a redaction: the reason when one was given, and for an
/// edit the message it belonged to (see [kRedactedEditOfKey]).
@visibleForTesting
Map<String, Object?> redactionContent({String? reason, String? editOf}) => {
  if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
  kRedactedEditOfKey: ?editOf,
};

/// Whether deleting [original] removes somebody else's message, which only a
/// moderator may, rather than one of our own.
bool deletesSomeoneElses(Event original) =>
    original.senderId != original.room.client.userID;

/// Whether this account may delete [original] from the hover bar.
///
/// Our own messages always, as long as the server has them; one that never
/// left this machine ([EventStatus.error]) can be thrown away instead.
/// Somebody else's only with the room's `redact` level, which is what the
/// permissions page calls "Remove other people's messages". A message still
/// being sent has no id that a deletion could name yet.
bool canDeleteMessage(Event original) {
  if (original.redacted) return false;
  final mine = !deletesSomeoneElses(original);
  if (original.status.isError) return mine;
  if (!original.status.isSent) return false;
  return mine || original.room.canRedact;
}

/// Deletes [original] for everybody, with its edits.
///
/// The edits go first: each holds the full text of a version of the message,
/// and deleting only the original (what most clients do) leaves every
/// earlier wording readable through the relations API. They are asked for
/// from the server rather than taken from the timeline, which may not have
/// loaded them all. Only the sender's own edits count — anybody else's
/// "edit" was never shown as one, and deleting it is not ours to do unless
/// we moderate.
///
/// A message that never reached the server is just dropped from this
/// machine.
Future<void> deleteMessage(Event original, {String? reason}) async {
  if (!original.status.isSent) {
    await original.cancelSend();
    return;
  }

  final room = original.room;
  final client = room.client;

  for (final editId in await _editsOf(original)) {
    await _redact(
      client,
      room.id,
      editId,
      redactionContent(reason: reason, editOf: original.eventId),
    );
  }
  await _redact(
    client,
    room.id,
    original.eventId,
    redactionContent(reason: reason),
  );
}

Future<List<String>> _editsOf(Event original) async {
  final ids = <String>[];
  String? from;
  // A cap, not a guess at the usual number: every page is one request, and
  // somebody who edited a message a thousand times should not keep this
  // looping forever on a server that keeps handing back a next page.
  for (var page = 0; page < 20; page++) {
    final response = await original.room.client.getRelatingEventsWithRelType(
      original.room.id,
      original.eventId,
      RelationshipTypes.edit,
      from: from,
    );
    for (final event in response.chunk) {
      if (event.senderId == original.senderId) ids.add(event.eventId);
    }
    from = response.nextBatch;
    if (from == null) break;
  }
  return ids;
}

/// `PUT /rooms/{room}/redact/{event}/{txn}`, written out because the SDK's
/// version sends only a reason and the edit marker has to go along.
Future<void> _redact(
  Client client,
  String roomId,
  String eventId,
  Map<String, Object?> content,
) async {
  final txnId = client.generateUniqueTransactionId();
  final path =
      '/client/v3/rooms/${Uri.encodeComponent(roomId)}'
      '/redact/${Uri.encodeComponent(eventId)}/${Uri.encodeComponent(txnId)}';
  try {
    await client.request(RequestType.PUT, path, data: content);
  } on MatrixException catch (error) {
    // A few edits in a row can run into the rate limit. The server says how
    // long to wait; the same transaction id makes the retry safe to repeat.
    final wait = error.retryAfterMs;
    if (wait == null) rethrow;
    await Future<void>.delayed(Duration(milliseconds: wait));
    await client.request(RequestType.PUT, path, data: content);
  }
}

/// The line a deleted message leaves behind.
///
/// "Message deleted" when the sender took it back; when somebody else did,
/// their name, since that is the one thing a reader would want to know about
/// a message that vanished. The reason, when one was given, follows.
String deletedMessageLabel(Event redacted) {
  final because = redacted.redactedBecause;
  final reason = because?.content.tryGet<String>('reason')?.trim();
  final byOther = because != null && because.senderId != redacted.senderId;
  final label = byOther
      ? l10n.removedSenderFromMemoryOrFallback(
          displaySafeName(because.senderFromMemoryOrFallback.calcDisplayname()),
        )
      : l10n.messageDeleted;
  return reason == null || reason.isEmpty ? label : '$label: $reason';
}
