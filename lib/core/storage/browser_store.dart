// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart';

import '../matrix/group_chats.dart';
import '../matrix/media_cache.dart';
import 'nested_transactions.dart';

/// The web build's store: the SDK's own IndexedDB one, with nested
/// transactions made safe (see [JoinsNestedTransactions]), and the account's
/// [media] beside it, emptied whenever the store is.
class BrowserStore extends MatrixSdkDatabase with JoinsNestedTransactions {
  BrowserStore._(super.name, {required this.media, super.maxFileSize})
    : super.buildWithoutOpen();

  final MediaCache media;

  /// While [clear] runs.
  var _emptying = false;

  /// Goes up with every sign-in and sign-out.
  var _sessionChanges = 0;

  /// Named after `MatrixSdkDatabase.init`, which it stands in for.
  static Future<BrowserStore> init(
    String name, {
    required MediaCache media,
    int maxFileSize = 0,
  }) async {
    final store = BrowserStore._(name, media: media, maxFileSize: maxFileSize);
    await store.open();
    return store;
  }

  /// The first thing the SDK reads: whether there is a session. Without one,
  /// media can only be left over from one that is gone.
  @override
  Future<Map<String, dynamic>?> getClient(String name) async {
    final changes = _sessionChanges;
    final client = await super.getClient(name);
    // Signed in or out while this was read (a token refresh reads it too):
    // what it found says nothing about now.
    if (_emptying || changes != _sessionChanges) return client;
    if (client != null) {
      media.resume();
    } else {
      unawaited(media.suspend());
    }
    return client;
  }

  /// Files a group chat's marker with the state that is read at the start,
  /// when the room is opened and it was not: see
  /// `HardlineStore._preloadGroupMarkers`, which can look for all of them.
  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(
    List<String> events,
    Room room,
  ) async {
    final states = await super.getUnimportantRoomEventStatesForRoom(
      events,
      room,
    );
    final misfiled = [
      for (final state in states)
        if (state.type == kGroupChatType) state,
    ];
    if (misfiled.isEmpty) return states;
    if (room.getState(kGroupChatType) != null) {
      // Filed again since: this one is out of date.
      return [
        for (final state in states)
          if (state.type != kGroupChatType) state,
      ];
    }
    for (final state in misfiled) {
      await storeEventUpdate(
        room.id,
        state,
        EventUpdateType.state,
        room.client,
      );
    }
    return states;
  }

  /// Signed in.
  @override
  Future<int> insertClient(
    String name,
    String homeserverUrl,
    String token,
    DateTime? tokenExpiresAt,
    String? refreshToken,
    String userId,
    String? deviceId,
    String? deviceName,
    String? prevBatch,
    String? olmAccount,
    String? oidcClientId,
  ) {
    _sessionChanges++;
    media.resume();
    return super.insertClient(
      name,
      homeserverUrl,
      token,
      tokenExpiresAt,
      refreshToken,
      userId,
      deviceId,
      deviceName,
      prevBatch,
      olmAccount,
      oidcClientId,
    );
  }

  /// Signed out.
  @override
  Future<void> clear() async {
    _emptying = true;
    _sessionChanges++;
    try {
      await media.suspend();
      await super.clear();
    } finally {
      _emptying = false;
    }
  }

  @override
  Future<void> clearCache() async {
    await media.clear();
    await super.clearCache();
  }

  @override
  Future<void> delete() async {
    await media.suspend();
    await super.delete();
  }

  @override
  Future<void> close() async {
    media.close();
    await super.close();
  }
}
