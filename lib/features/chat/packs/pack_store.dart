// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/plain_sends.dart';

/// Custom emoji and sticker packs (MSC2545), as Element and others keep
/// them: the account's own pack in account data, a room's packs in its
/// state, and the room packs to offer everywhere in a third place.
const kUserPackType = 'im.ponies.user_emotes';
const kRoomPackType = 'im.ponies.room_emotes';
const kEmoteRoomsType = 'im.ponies.emote_rooms';

/// Which pack: the account's own ([roomId] null), or one of a room's.
@immutable
class PackRef {
  const PackRef.user() : roomId = null, stateKey = '';
  const PackRef.room(String this.roomId, [this.stateKey = '']);

  final String? roomId;
  final String stateKey;

  bool get isUser => roomId == null;

  @override
  bool operator ==(Object other) =>
      other is PackRef && other.roomId == roomId && other.stateKey == stateKey;

  @override
  int get hashCode => Object.hash(roomId, stateKey);
}

/// The pack's JSON as stored, or an empty pack. A copy: edit freely.
Map<String, Object?> readPack(Client client, PackRef ref) {
  final Map<String, Object?>? content;
  if (ref.isUser) {
    content = client.accountData[kUserPackType]?.content;
  } else {
    content = client
        .getRoomById(ref.roomId!)
        ?.getState(kRoomPackType, ref.stateKey)
        ?.content;
  }
  return _deepCopy(content ?? const {'images': {}});
}

/// Stores [pack] where [ref] says.
Future<void> writePack(Client client, PackRef ref, Map<String, Object?> pack) {
  if (ref.isUser) {
    return client.setAccountData(client.userID!, kUserPackType, pack);
  }
  return client.setRoomStateWithKey(
    ref.roomId!,
    kRoomPackType,
    ref.stateKey,
    pack,
  );
}

/// Whether this account may change [ref].
bool canEditPack(Client client, PackRef ref) {
  // A pack is written whole, from what is known of it.
  if (!knowsRooms(client)) return false;
  if (ref.isUser) return true;
  final room = client.getRoomById(ref.roomId!);
  return room != null &&
      room.membership == Membership.join &&
      room.canChangeStateEvent(kRoomPackType);
}

/// The images of [pack], shortcode to its JSON.
Map<String, Map<String, Object?>> packImages(Map<String, Object?> pack) {
  final images = pack['images'];
  if (images is! Map) return {};
  return {
    for (final MapEntry(:key, :value) in images.entries)
      if (key is String && value is Map) key: value.cast<String, Object?>(),
  };
}

/// What an image is offered as. Empty means both, per the MSC.
enum PackUsage { emoticon, sticker }

Set<PackUsage> usageOf(Map<String, Object?> image, Map<String, Object?> pack) {
  List? raw = image['usage'] as List?;
  final packInfo = pack['pack'];
  if ((raw == null || raw.isEmpty) && packInfo is Map) {
    raw = packInfo['usage'] as List?;
  }
  if (raw == null || raw.isEmpty) return PackUsage.values.toSet();
  return {
    for (final usage in PackUsage.values)
      if (raw.contains(usage.name)) usage,
  };
}

/// A shortcode for [filename]: lowercase letters, digits, `_` and `-`,
/// made unique against [taken].
String shortcodeFor(String filename, Iterable<String> taken) {
  final base = filename
      .replaceFirst(RegExp(r'\.[A-Za-z0-9]+$'), '')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  final stem = base.isEmpty ? 'image' : base;
  final used = taken.toSet();
  if (!used.contains(stem)) return stem;
  for (var i = 2; ; i++) {
    if (!used.contains('${stem}_$i')) return '${stem}_$i';
  }
}

/// [pack] with an image added under [shortcode].
Map<String, Object?> withImage(
  Map<String, Object?> pack,
  String shortcode,
  Map<String, Object?> image,
) {
  final next = _deepCopy(pack);
  final images = (next['images'] as Map?)?.cast<String, Object?>() ?? {};
  images[shortcode] = image;
  next['images'] = images;
  return next;
}

/// [pack] without [shortcode].
Map<String, Object?> withoutImage(Map<String, Object?> pack, String shortcode) {
  final next = _deepCopy(pack);
  (next['images'] as Map?)?.remove(shortcode);
  return next;
}

/// [pack] with [from] renamed to [to], keeping its place in the order.
/// Unchanged when [to] is empty or taken.
Map<String, Object?> withRenamedImage(
  Map<String, Object?> pack,
  String from,
  String to,
) {
  final images = packImages(pack);
  if (to.isEmpty || from == to || images.containsKey(to)) return pack;
  final next = _deepCopy(pack);
  next['images'] = {
    for (final MapEntry(:key, :value) in images.entries)
      (key == from ? to : key): value,
  };
  return next;
}

/// [pack] with [shortcode] offered as [usage].
Map<String, Object?> withUsage(
  Map<String, Object?> pack,
  String shortcode,
  Set<PackUsage> usage,
) {
  final images = packImages(pack);
  final image = images[shortcode];
  if (image == null) return pack;
  final changed = {...image};
  if (usage.length == PackUsage.values.length || usage.isEmpty) {
    changed.remove('usage');
  } else {
    changed['usage'] = [for (final u in usage) u.name];
  }
  return withImage(pack, shortcode, changed);
}

/// Whether a room's pack is offered in every room, not only its own.
bool isPackEverywhere(Client client, PackRef ref) {
  if (ref.isUser) return true;
  final rooms = client.accountData[kEmoteRoomsType]?.content['rooms'];
  if (rooms is! Map) return false;
  final keys = rooms[ref.roomId];
  return keys is Map && keys.containsKey(ref.stateKey);
}

/// Offers a room's pack everywhere, or only in its room again.
Future<void> setPackEverywhere(Client client, PackRef ref, bool on) {
  final content = _deepCopy(
    client.accountData[kEmoteRoomsType]?.content ?? const {},
  );
  final rooms = (content['rooms'] as Map?)?.cast<String, Object?>() ?? {};
  final keys = (rooms[ref.roomId] as Map?)?.cast<String, Object?>() ?? {};
  if (on) {
    keys[ref.stateKey] = <String, Object?>{};
  } else {
    keys.remove(ref.stateKey);
  }
  if (keys.isEmpty) {
    rooms.remove(ref.roomId);
  } else {
    rooms[ref.roomId!] = keys;
  }
  content['rooms'] = rooms;
  return client.setAccountData(client.userID!, kEmoteRoomsType, content);
}

Map<String, Object?> _deepCopy(Map<String, Object?> json) =>
    (_copy(json) as Map).cast<String, Object?>();

Object? _copy(Object? value) => switch (value) {
  Map() => <String, Object?>{
    for (final MapEntry(:key, :value) in value.entries) '$key': _copy(value),
  },
  List() => [for (final item in value) _copy(item)],
  _ => value,
};
