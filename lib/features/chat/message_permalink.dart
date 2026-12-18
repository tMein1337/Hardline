// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';

/// The most `via` servers a permalink carries. Three is what the Matrix spec
/// suggests and what other clients send: enough that one server being down
/// or gone does not strand the link, few enough to keep it short.
const kPermalinkViaCount = 3;

/// A `matrix.to` link that points at one message.
///
/// It names the room by its id rather than its alias: an alias can be moved
/// to another room or dropped, the id cannot, and a link to a message should
/// keep pointing at that message. An id says nothing about where the room
/// lives, so [via] names servers that can be asked to find it.
///
/// `parseMatrixTo` in `message_links.dart` reads these links back, which is
/// how clicking one inside Hardline jumps to the message.
Uri messagePermalink({
  required String roomId,
  required String eventId,
  List<String> via = const [],
}) {
  final query = via.isEmpty
      ? ''
      : '?${via.map((s) => 'via=${Uri.encodeQueryComponent(s)}').join('&')}';
  return Uri.parse(
    'https://matrix.to/#/${Uri.encodeComponent(roomId)}'
    '/${Uri.encodeComponent(eventId)}$query',
  );
}

/// The permalink for [event], with `via` servers picked from [room].
///
/// Built from what this client already holds, so the link is on the
/// clipboard at once: fetching a big room's member list first would delay it
/// by seconds and download megabytes for three server names. With lazy
/// loading the members held are mostly recent senders, so the moderators
/// named in `m.room.power_levels` and the creators (both always held) whose
/// member event is not held are passed along as well. Whether they are still in the room is not
/// known, so their servers only fill places left after the confirmed ones.
/// One whose membership is known to be other than joined is left out.
Uri permalinkForEvent(Room room, Event event) {
  final members = <String, int>{
    for (final member in room.getParticipants(const [Membership.join]))
      member.id: room.getPowerLevelByUserId(member.id).level,
  };
  final unconfirmed = <String, int>{};
  // Creators count too: from room version 12 they outrank everyone without
  // being listed in `users`.
  final ranked = room.getState(EventTypes.RoomPowerLevels)?.content['users'];
  final candidates = {
    if (ranked is Map) ...ranked.keys.whereType<String>(),
    ...room.creatorUserIds,
  };
  for (final userId in candidates) {
    if (members.containsKey(userId)) continue;
    final level = room.getPowerLevelByUserId(userId).level;
    if (level < 50) continue;
    final membership = room.getState(EventTypes.RoomMember, userId);
    if (membership != null && membership.content['membership'] != 'join') {
      continue;
    }
    unconfirmed[userId] = level;
  }
  return messagePermalink(
    roomId: room.id,
    eventId: event.eventId,
    via: permalinkVia(
      members: members,
      unconfirmedModerators: unconfirmed,
      serverAcl: room.getState('m.room.server_acl')?.content,
    ),
  );
}

/// Copies the permalink for [event] and says so, the same way the room
/// menu's "Copy link" does. [host] must still be mounted when this runs:
/// the menu that offered it is usually gone by then.
Future<void> copyMessageLink(BuildContext host, Event event) async {
  final messenger = ScaffoldMessenger.maybeOf(host);
  final link = permalinkForEvent(event.room, event).toString();
  await Clipboard.setData(ClipboardData(text: link));
  messenger?.showSnackBar(SnackBar(content: Text(l10n.linkCopied)));
}

/// Picks the servers a permalink names, the way the Matrix spec describes
/// for room ids ("Routing" under matrix.to URIs):
///
/// 1. the server of the member with the highest power level, if that is at
///    least 50 (someone who can moderate, so their server is likely to stay);
/// 2. then the servers with the most joined members, most first.
///
/// [members] maps each joined user id to their power level.
/// [unconfirmedModerators] are moderators who may or may not still be in the
/// room; their servers come last, highest level first, and only fill places
/// the confirmed members leave free. Servers that are
/// IP addresses are left out (they tend to change), and so is any server the
/// room's [serverAcl] (`m.room.server_acl` content) bans, since it could not
/// help anyone find the room.
List<String> permalinkVia({
  required Map<String, int> members,
  Map<String, int> unconfirmedModerators = const {},
  Map<String, Object?>? serverAcl,
  int count = kPermalinkViaCount,
}) {
  final acl = _ServerAcl.parse(serverAcl);
  bool usable(String server) =>
      server.isNotEmpty && !_isIpLiteral(server) && acl.allows(server);

  final population = <String, int>{};
  String? topServer;
  var topLevel = 49;
  for (final MapEntry(key: userId, value: level) in members.entries) {
    final server = _serverOf(userId);
    if (server == null || !usable(server)) continue;
    population[server] = (population[server] ?? 0) + 1;
    if (level > topLevel) {
      topLevel = level;
      topServer = server;
    }
  }

  final byPopulation = population.keys.toList()
    ..sort((a, b) {
      final diff = population[b]!.compareTo(population[a]!);
      // Ties broken by name, so the same room always gives the same link.
      return diff != 0 ? diff : a.compareTo(b);
    });
  final fallback =
      unconfirmedModerators.entries.where((e) => e.value >= 50).toList()
        ..sort((a, b) {
          final diff = b.value.compareTo(a.value);
          return diff != 0 ? diff : a.key.compareTo(b.key);
        });
  return {
    ?topServer,
    ...byPopulation,
    for (final entry in fallback)
      if (_serverOf(entry.key) case final server? when usable(server)) server,
  }.take(count).toList();
}

/// The server part of a user id, `@name:server` → `server`, port included.
String? _serverOf(String userId) {
  final colon = userId.indexOf(':');
  if (!userId.startsWith('@') || colon == -1) return null;
  return userId.substring(colon + 1).toLowerCase();
}

bool _isIpLiteral(String server) {
  if (server.startsWith('[')) return true; // IPv6, always bracketed here.
  final host = server.split(':').first;
  return RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host);
}

/// `m.room.server_acl`, read as the spec says: a server must match an
/// `allow` glob and no `deny` glob. Globs match the name without its port.
class _ServerAcl {
  const _ServerAcl(this.allow, this.deny);

  static _ServerAcl parse(Map<String, Object?>? content) {
    if (content == null) return const _ServerAcl(null, []);
    List<RegExp> globs(Object? list) => [
      if (list is List)
        for (final glob in list.whereType<String>()) _glob(glob),
    ];
    return _ServerAcl(globs(content['allow']), globs(content['deny']));
  }

  /// Null when the room has no ACL: everything is allowed.
  final List<RegExp>? allow;
  final List<RegExp> deny;

  bool allows(String server) {
    final name = server.split(':').first;
    if (deny.any((glob) => glob.hasMatch(name))) return false;
    final allow = this.allow;
    return allow == null || allow.any((glob) => glob.hasMatch(name));
  }

  static RegExp _glob(String glob) => RegExp(
    '^${RegExp.escape(glob).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$',
    caseSensitive: false,
  );
}
