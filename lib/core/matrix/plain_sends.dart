// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What may go out in the clear in a room that is encrypted: nothing, but for
/// a message somebody confirmed.
library;

import 'dart:async';

import 'package:matrix/matrix.dart';

/// A send that was refused because it would have gone out in the clear.
///
/// A forbidden request to the SDK, which then marks the message as not sent
/// and does not try again.
class PlainSendRefused extends MatrixException {
  PlainSendRefused()
    : super.fromJson({
        'errcode': 'M_FORBIDDEN',
        'error': 'Not sent: the room is encrypted, and this app cannot encrypt',
      });
}

/// A send that came before it was known whether the room is encrypted.
///
/// Not a [MatrixException]: the SDK then tries again every second for a
/// while, and encrypts the message if the room turns out to be encrypted.
class RoomNotKnownYet implements Exception {
  const RoomNotKnownYet();

  @override
  String toString() => 'Not known yet whether the room is encrypted';
}

/// Whether the rooms [client] has are what the homeserver told. Not until the
/// first sync is through, also after ignoring somebody, which empties the
/// list: a room can be there before it is known to be encrypted.
bool knowsRooms(Client client) => client.prevBatch != null;

/// A client that remembers its rooms while they are loaded anew.
abstract interface class RemembersRooms {
  /// Whether [roomId] was not encrypted before.
  bool wasPlain(String roomId);
}

extension MayBeEncrypted on Room {
  /// Whether this is encrypted, or not known not to be; see [knowsRooms].
  bool get mayBeEncrypted {
    if (encrypted || knowsRooms(client)) return encrypted;
    final Object remembering = client;
    return !(remembering is RemembersRooms && remembering.wasPlain(id));
  }
}

/// The SDK's commands that put no message into the room.
const _silentCommands = {
  'dm',
  'create',
  'join',
  'leave',
  'op',
  'kick',
  'ban',
  'unban',
  'invite',
  'myroomnick',
  'myroomavatar',
  'discardsession',
  'clearcache',
  'markasdm',
  'markasgroup',
  'ignore',
  'unignore',
  'roomupgrade',
  'logout',
  'logoutall',
};

/// Whether [text] is a command such as `/leave`, which sends no message.
bool isSilentCommand(String text) {
  final body = text.trim();
  return body.startsWith('/') &&
      _silentCommands.contains(
        // As the SDK does: a line break does not end the name.
        body.substring(1).split(' ').first.toLowerCase(),
      );
}

/// The one send that was confirmed, for as long as it runs.
class _Confirmed {
  _Confirmed(this.roomId);

  final String roomId;
  bool over = false;
}

/// Runs [send], which may put a message in the clear in [roomId] although the
/// room is encrypted. Only once somebody has confirmed that very message.
///
/// Covers what [send] does itself and waits for. Nothing after it, such as
/// sending again what failed.
Future<T> sendInTheClear<T>(String roomId, Future<T> Function() send) async {
  final confirmed = _Confirmed(roomId);
  try {
    return await runZoned(send, zoneValues: {_Confirmed: confirmed});
  } finally {
    confirmed.over = true;
  }
}

/// Whether the running code is a [sendInTheClear] for [roomId].
bool mayGoInTheClear(String roomId) => switch (Zone.current[_Confirmed]) {
  final _Confirmed confirmed => !confirmed.over && confirmed.roomId == roomId,
  _ => false,
};

/// Runs [send], which uploads files for [room]. An upload in the clear is
/// refused if the room is encrypted by then, and the SDK shows the file as not
/// sent.
Future<T> sendingFiles<T>(Room room, Future<T> Function() send) =>
    runZoned(send, zoneValues: {_uploadRoom: (room, _encryptsFiles(room))});

bool _encryptsFiles(Room room) =>
    room.encrypted && room.client.fileEncryptionEnabled;

const _uploadRoom = #uploadRoom;

/// Whether the running [sendingFiles] would upload in the clear for a room
/// that is or may be encrypted. The SDK decides only once whether to encrypt a
/// file, so one that was sent before that was possible stays as it is.
bool uploadsInTheClear() => switch (Zone.current[_uploadRoom]) {
  (final Room room, final bool encrypts) =>
    // Looked up: the room may have been replaced since.
    (room.client.getRoomById(room.id)?.mayBeEncrypted ?? true) &&
        !(encrypts && _encryptsFiles(room)),
  _ => false,
};

/// [content] without the copy of the message it answers. The SDK puts one in
/// front of every reply, and that message was encrypted.
Map<String, Object?> withoutQuote(Map<String, Object?> content) {
  final relation = content['m.relates_to'];
  if (relation is! Map || relation['m.in_reply_to'] == null) return content;
  // Only the thread's newest message, which is not quoted.
  if (relation['is_falling_back'] == true) return content;
  final result = {...content};
  if (content['body'] case final String body when body.startsWith('> <')) {
    // Every quoted line starts like that, and an empty one ends the quote.
    final lines = body.split('\n');
    final end = lines.indexWhere((line) => !line.startsWith('> '));
    result['body'] = end < 0
        ? ''
        : lines.skip(lines[end].isEmpty ? end + 1 : end).join('\n');
  }
  if (content['formatted_body'] case final String html) {
    result['formatted_body'] = html.replaceFirst(
      RegExp('<mx-reply>.*</mx-reply>', caseSensitive: false, dotAll: true),
      '',
    );
  }
  return result;
}
