// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import '../../../l10n/l10n.dart';

/// Where Element and others keep a room's widgets (MSC1236): one state event
/// per widget, its id as the state key, emptied to remove it. `m.widget` is
/// the unstable spec name, read too; written is what every client reads.
const kWidgetEventType = 'im.vector.modular.widgets';
const kWidgetEventTypeStable = 'm.widget';

/// The Jitsi server a new conference goes on unless the person picks
/// another; Element's own.
const kDefaultJitsiDomain = 'meet.element.io';

/// One app pinned to a room: a Jitsi conference, an Etherpad, any web page.
@immutable
class RoomWidget {
  const RoomWidget({
    required this.id,
    required this.stateKey,
    required this.type,
    required this.url,
    this.name,
    this.data = const {},
    this.creator,
    this.sender,
    this.stateType = kWidgetEventType,
  });

  /// Null when [content] is empty (a removed widget) or not one.
  static RoomWidget? fromState(
    String stateKey,
    Map<String, Object?> content, {
    String? sender,
    String stateType = kWidgetEventType,
  }) {
    final url = content['url'];
    final type = content['type'];
    if (url is! String || url.isEmpty || type is! String) return null;
    final data = content['data'];
    return RoomWidget(
      id: content['id'] is String ? content['id']! as String : stateKey,
      stateKey: stateKey,
      type: type,
      url: url,
      name: content['name'] is String ? content['name']! as String : null,
      data: data is Map ? Map<String, Object?>.from(data) : const {},
      creator: content['creatorUserId'] is String
          ? content['creatorUserId']! as String
          : null,
      sender: sender,
      stateType: stateType,
    );
  }

  final String id;
  final String stateKey;
  final String type;
  final String url;
  final String? name;
  final Map<String, Object?> data;
  final String? creator;

  /// Who set the state event: the one to trust or not, whatever
  /// [creator] claims.
  final String? sender;

  /// Which of the two state types it was read from, and so is removed from.
  final String stateType;

  bool get isJitsi => type == 'm.jitsi' || type == 'jitsi';

  /// The Jitsi conference this is, straight on its server, without the page
  /// of somebody's Element in between.
  Uri? get jitsiConference {
    if (!isJitsi) return null;
    final domain = data['domain'];
    final conference = data['conferenceId'];
    if (domain is! String || conference is! String) return null;
    if (!RegExp(r'^[\w.-]+(:\d+)?$').hasMatch(domain)) return null;
    return Uri.https(domain, '/$conference');
  }

  String get label {
    final named = name?.trim();
    if (named != null && named.isNotEmpty) return named;
    if (isJitsi) return l10n.jitsiConference;
    return Uri.tryParse(url)?.host ?? l10n.widget;
  }

  /// Whether opening it hands the page who you are: your Matrix ID, display
  /// name or avatar in the address.
  bool get sharesIdentity =>
      url.contains(r'$matrix_user_id') ||
      url.contains(r'$matrix_display_name') ||
      url.contains(r'$matrix_avatar_url');

  /// The address to open for this account, with the `$matrix_…` and
  /// `$<data key>` placeholders filled in (as the widget spec has it).
  /// Null unless it ends up as an `http(s)` address.
  Uri? launchUri({
    required String userId,
    required String roomId,
    String displayName = '',
    String avatarUrl = '',
  }) {
    if (jitsiConference case final direct?) {
      final quoted = displayName.replaceAll('"', '');
      return direct.replace(
        fragment: [
          if (quoted.isNotEmpty)
            'userInfo.displayName=${Uri.encodeComponent('"$quoted"')}',
          if (data['isAudioOnly'] == true) 'config.startAudioOnly=true',
        ].join('&'),
      );
    }
    final values = <String, String>{
      for (final entry in data.entries)
        if (entry.value is String && RegExp(r'^[\w-]+$').hasMatch(entry.key))
          '\$${entry.key}': entry.value! as String,
      r'$matrix_user_id': userId,
      r'$matrix_room_id': roomId,
      r'$matrix_display_name': displayName,
      r'$matrix_avatar_url': avatarUrl,
    };
    // Longest first, so `$matrix_user_id` is not eaten by a `$matrix` key.
    final keys = values.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    var filled = url;
    for (final key in keys) {
      filled = filled.replaceAll(key, Uri.encodeComponent(values[key]!));
    }
    final uri = Uri.tryParse(filled);
    if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
      return null;
    }
    return uri;
  }
}

/// The room's widgets, asked of the server: until a room's timeline is
/// opened, the client drops state types it does not preload, and widgets are
/// one of them.
Future<List<RoomWidget>> fetchRoomWidgets(Room room) async {
  final events = await room.client.getRoomState(room.id);
  final byId = <String, RoomWidget>{};
  for (final type in [kWidgetEventTypeStable, kWidgetEventType]) {
    for (final event in events.where((e) => e.type == type)) {
      final widget = RoomWidget.fromState(
        event.stateKey ?? '',
        event.content,
        sender: event.senderId,
        stateType: type,
      );
      // The modular type is what Element writes; it wins over a stale stable
      // one with the same id.
      if (widget != null) byId[widget.stateKey] = widget;
    }
  }
  return byId.values.toList()..sort((a, b) => a.label.compareTo(b.label));
}

bool canEditWidgets(Room room) => room.canChangeStateEvent(kWidgetEventType);

/// A conference id nobody guesses: Jitsi rooms are open to whoever has the
/// name.
@visibleForTesting
String newConferenceId([Random? random]) {
  final source = random ?? Random.secure();
  const letters = 'abcdefghijklmnopqrstuvwxyz';
  final tail = List.generate(
    20,
    (_) => letters[source.nextInt(letters.length)],
  ).join();
  return 'Hardline$tail';
}

/// The state content of a new widget, as Element writes it.
@visibleForTesting
Map<String, Object?> widgetContent({
  required String id,
  required String type,
  required String name,
  required String url,
  required String creator,
  Map<String, Object?> data = const {},
}) => {
  'id': id,
  'type': type,
  'name': name,
  'url': url,
  'data': data,
  'creatorUserId': creator,
};

Future<void> addJitsiWidget(
  Room room, {
  required String domain,
  String? name,
  bool audioOnly = false,
}) {
  final conference = newConferenceId();
  final id = 'jitsi_${DateTime.now().millisecondsSinceEpoch}';
  return room.client.setRoomStateWithKey(
    room.id,
    kWidgetEventType,
    id,
    widgetContent(
      id: id,
      type: 'jitsi',
      name: name ?? l10n.jitsiConference,
      url: 'https://$domain/$conference',
      creator: room.client.userID!,
      data: {
        'domain': domain,
        'conferenceId': conference,
        'isAudioOnly': audioOnly,
      },
    ),
  );
}

Future<void> addWebWidget(Room room, {required String name, required Uri url}) {
  final id = 'web_${DateTime.now().millisecondsSinceEpoch}';
  return room.client.setRoomStateWithKey(
    room.id,
    kWidgetEventType,
    id,
    widgetContent(
      id: id,
      type: 'm.custom',
      name: name,
      url: url.toString(),
      creator: room.client.userID!,
      data: {'url': url.toString()},
    ),
  );
}

Future<void> removeWidget(Room room, RoomWidget widget) => room.client
    .setRoomStateWithKey(room.id, widget.stateType, widget.stateKey, {});
