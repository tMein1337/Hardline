// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../rooms/room_members.dart';
import '../voice/matrix_rtc_membership.dart';
import 'plain_chat.dart';
import 'starting_groups.dart';

/// Asks for the encryption of a new room.
final kEncryptionEvent = StateEvent(
  type: EventTypes.Encryption,
  content: {'algorithm': Client.supportedGroupEncryptionAlgorithms.first},
);

/// Makes a room that is to be encrypted, and holds it back until
/// [settleEncryption] knows whether it is. [create] has to put `request` where
/// [kGroupRequestKey] or [kRoomRequestKey] says.
///
/// This fails when the answer gets lost, though the room may be there: [late]
/// is told of it once it is.
Future<String> createToEncrypt(
  ProviderContainer providers,
  Client client, {
  required bool isGroup,
  required Future<String> Function({
    required bool encrypted,
    required String request,
  })
  create,
  required Future<void> Function(String roomId) late,
}) async {
  final starting = providers.read(startingGroupsProvider.notifier);
  final asked = starting.ask(client, isGroup: isGroup);
  final request = asked.request;
  try {
    // Refused with the encryption, it may be made without: whether it can have
    // that is asked afterwards.
    final roomId = await create(encrypted: true, request: request)
        .onError<MatrixException>(
          (_, _) => create(encrypted: false, request: request),
          test: isRefusal,
        );
    starting.made(asked, roomId);
    return roomId;
  } catch (error) {
    if (madeNoRoom(error)) {
      starting.refused(asked);
    } else {
      unawaited(
        starting.lost(client, asked).then((roomId) async {
          if (roomId != null) await late(roomId);
        }),
      );
    }
    rethrow;
  }
}

/// Whether [roomId], just made by [account], is encrypted, as
/// [ensureEncrypted]. If not, it can be written in once it says so.
Future<bool> settleEncryption(
  ProviderContainer providers,
  Client client, {
  required String? account,
  required String roomId,
}) async {
  final encrypted = await ensureEncrypted(client, roomId);
  if (!encrypted) {
    providers.read(plainChatsProvider.notifier).add((
      account: account,
      roomId: roomId,
    ), PlainChatReason.homeserver);
    providers.read(startingGroupsProvider.notifier).plain(roomId);
  }
  return encrypted;
}

/// Runs [step] every now and then until it says that it is done, or [roomId] is
/// left. Until its encryption is known a room is held back, and nobody else
/// would ask.
///
/// While another account is active this waits for [account] to be again.
Future<void> settleLater(
  ProviderContainer providers,
  String? account,
  String roomId,
  Future<bool> Function(Client client) step,
) async {
  var here = false;
  for (var tries = 1; ; tries++) {
    await Future<void>.delayed(Duration(seconds: 15 * min(tries, 10)));
    final Client client;
    final switched = Completer<void>();
    final ProviderSubscription<Client> switches;
    try {
      switches = providers.listen(clientProvider, (_, _) {
        if (!switched.isCompleted) switched.complete();
      });
      client = switches.read();
    } catch (_) {
      // Hardline is closing.
      return;
    }
    try {
      // Once switched away from, a client does not sync any more.
      await Future.any([client.onSync.stream.first, switched.future]);
    } catch (_) {
      continue;
    } finally {
      switches.close();
    }
    if (switched.isCompleted || client.userID != account) continue;
    final room = client.getRoomById(roomId);
    if (room?.membership != Membership.join) {
      if (here) return;
      continue;
    }
    here = true;
    try {
      if (await step(client)) return;
    } catch (error) {
      debugPrint('Going on with $roomId failed: $error');
    }
  }
}

/// Leaves the empty [roomId]. If that fails too, again once the homeserver is
/// back, but not for ever when it says no.
///
/// One that is used by then is kept, and [encrypt] is what is tried again.
Future<void> giveUpRoom(
  Client client,
  String roomId,
  Future<bool> Function(String roomId) encrypt,
) async {
  Future<bool> used() async {
    final room = client.getRoomById(roomId);
    if (room == null) return false;
    // Only stands in for the newest message until that is known.
    if (room.lastEvent?.type == EventTypes.refreshingLastEvent) {
      await room.refreshLastEvent();
    }
    final people =
        (room.summary.mJoinedMemberCount ?? 0) +
        (room.summary.mInvitedMemberCount ?? 0);
    return people > 1 ||
        // Nothing that making a room brings counts there.
        room.lastEvent != null ||
        // Somebody is in a call there.
        (room.states[kCallMemberEventType]?.values.any(
              (member) => member.content.isNotEmpty,
            ) ??
            false);
  }

  var left = false;
  var refusals = 0;
  for (var tries = 1; refusals < 10; tries++) {
    try {
      if (!left && await used()) {
        await encrypt(roomId);
        return;
      }
      if (!left) await answerTo(() => client.leaveRoom(roomId));
      left = true;
      await answerTo(() => client.forgetRoom(roomId));
      return;
    } catch (error) {
      debugPrint('Giving up $roomId failed: $error');
      if (error is MatrixException && isRefusal(error)) refusals++;
    }
    await Future<void>.delayed(Duration(seconds: 15 * min(tries, 10)));
    try {
      await client.onSync.stream.first;
    } catch (_) {
      return;
    }
  }
}

/// Whether [error] says that there is no room, rather than that the answer got
/// lost.
bool madeNoRoom(Object error) =>
    error is MatrixException &&
    (isRefusal(error) || error.error != MatrixError.M_UNKNOWN);

/// Whether the homeserver said no, rather than that something went wrong. It
/// may have a code of its own for it.
bool isRefusal(MatrixException error) => switch (error.error) {
  MatrixError.M_LIMIT_EXCEEDED || MatrixError.M_UNKNOWN_TOKEN => false,
  MatrixError.M_UNKNOWN =>
    error.raw['errcode'] is String &&
        !const {'M_UNKNOWN', 'M_MISSING_TOKEN'}.contains(error.raw['errcode']),
  _ => true,
};

/// What the homeserver says to [request], which may take it a while each time.
Future<T> answerTo<T>(Future<T> Function() request) =>
    waitingOutLimits(() => request().timeout(const Duration(seconds: 20)));

/// Makes sure that the homeserver has the room just made encrypted: it may
/// have left that out without a word, and is then asked for it once more.
///
/// False when it refuses, or says yes and still has it unencrypted. Throws when
/// it does not say.
Future<bool> ensureEncrypted(Client client, String roomId) async {
  for (var tries = 1; ; tries++) {
    try {
      if (await _isEncrypted(client, roomId)) return true;
      if (!await _setEncrypted(client, roomId, last: tries == 3)) {
        // It may refuse because it is about to do that by itself.
        await Future<void>.delayed(const Duration(seconds: 2));
        return await _isEncrypted(client, roomId);
      }
      if (await _isEncrypted(client, roomId)) return true;
      if (tries == 3) return false;
    } catch (_) {
      if (tries == 3) rethrow;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  }
}

/// False when the homeserver refuses. Other codes may also stand for something
/// passing, and only counts the [last] time.
Future<bool> _setEncrypted(
  Client client,
  String roomId, {
  required bool last,
}) async {
  try {
    await answerTo(
      () => client.setRoomStateWithKey(
        roomId,
        EventTypes.Encryption,
        '',
        kEncryptionEvent.content,
      ),
    );
    return true;
  } on MatrixException catch (error) {
    if (error.error == MatrixError.M_FORBIDDEN || last && isRefusal(error)) {
      return false;
    }
    rethrow;
  }
}

Future<bool> _isEncrypted(Client client, String roomId) async {
  if (client.getRoomById(roomId)?.encrypted ?? false) return true;
  try {
    final content = await answerTo(
      () => client.getRoomStateWithKey(roomId, EventTypes.Encryption, ''),
    );
    return content['algorithm'] is String;
  } on MatrixException catch (error) {
    if (error.error == MatrixError.M_NOT_FOUND) return false;
    rethrow;
  }
}
