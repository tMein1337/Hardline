// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';

/// How many rooms one request asks for. Enough to fill the card, few enough
/// that a big server answers quickly.
const kDirectoryPageSize = 30;

/// Which kind of entry the directory shows.
enum DirectoryKind {
  all,
  rooms,
  spaces;

  const DirectoryKind();

  String get label => switch (this) {
    DirectoryKind.all => l10n.all,
    DirectoryKind.rooms => l10n.rooms,
    DirectoryKind.spaces => l10n.spaces,
  };

  /// The `room_types` filter for the server, or null for everything.
  ///
  /// `null` inside the list stands for a room without a type, which is what
  /// an ordinary room is.
  List<String?>? get roomTypes => switch (this) {
    all => null,
    rooms => const [null],
    spaces => const ['m.space'],
  };

  /// Whether [room] belongs in this view.
  ///
  /// Checked here as well as on the server: a server that does not know the
  /// filter yet ignores it and sends everything.
  bool accepts(PublishedRoomsChunk room) => switch (this) {
    all => true,
    rooms => room.roomType != 'm.space',
    spaces => room.roomType == 'm.space',
  };
}

/// What to ask the directory for.
PublicRoomQueryFilter? directoryFilter(String term, DirectoryKind kind) {
  final trimmed = term.trim();
  if (trimmed.isEmpty && kind.roomTypes == null) return null;
  return PublicRoomQueryFilter(
    genericSearchTerm: trimmed.isEmpty ? null : trimmed,
    roomTypes: kind.roomTypes,
  );
}

/// The server part of a Matrix id, or null.
String? serverOf(String? matrixId) {
  if (matrixId == null) return null;
  final colon = matrixId.indexOf(':');
  if (colon < 0 || colon == matrixId.length - 1) return null;
  return matrixId.substring(colon + 1);
}

/// A server name as somebody typed it, made into what the API wants, or null
/// when it cannot be one.
///
/// People paste the web address of a server, or its name with a trailing
/// slash; both mean the same server.
String? normalizeServerName(String input) {
  var name = input.trim().toLowerCase();
  for (final scheme in const ['https://', 'http://']) {
    if (name.startsWith(scheme)) name = name.substring(scheme.length);
  }
  while (name.endsWith('/')) {
    name = name.substring(0, name.length - 1);
  }
  if (name.isEmpty || name.length > 255) return null;
  if (!RegExp(r'^[a-z0-9.\-\[\]:]+$').hasMatch(name)) return null;
  if (!name.contains('.') && !name.startsWith('[') && name != 'localhost') {
    return null;
  }
  return name;
}

/// The name a directory entry is shown under.
String directoryName(PublishedRoomsChunk room) {
  final name = room.name?.trim();
  if (name != null && name.isNotEmpty) return name;
  return room.canonicalAlias ?? room.roomId;
}

/// 1234 as "1,234".
String groupDigits(int count) {
  final digits = count.abs().toString();
  final grouped = StringBuffer(count < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  return grouped.toString();
}

/// "1 member", "1,234 members".
String memberLabel(int count) =>
    '${groupDigits(count)} ${count == 1 ? 'member' : 'members'}';

/// What went wrong with a directory request, in words.
String describeDirectoryError(Object error, {required bool ownServer}) {
  if (error is MatrixException) {
    switch (error.errcode) {
      case 'M_FORBIDDEN':
        return ownServer ? l10n.homeserverDoesNotLet : l10n.serverDoesNotShare;
      case 'M_NOT_FOUND':
      case 'M_UNRECOGNIZED':
        return l10n.serverHasNoRoom;
      case 'M_LIMIT_EXCEEDED':
        return l10n.tooManyRequestsWait;
    }
    if (!ownServer) {
      return l10n.homeserverCouldNotGet(error.errorMessage);
    }
    return error.errorMessage;
  }
  return ownServer ? l10n.couldNotReachHomeserver : l10n.couldNotReachServer;
}

/// What went wrong joining or knocking, in words.
String describeJoinError(Object error) {
  if (error is MatrixException) {
    return switch (error.errcode) {
      'M_FORBIDDEN' => l10n.cannotJoinOneMay,
      'M_NOT_FOUND' => l10n.roomNoLongerExists,
      'M_LIMIT_EXCEEDED' => l10n.tooManyRequestsTry,
      _ => error.errorMessage,
    };
  }
  return l10n.couldNotReachHomeserver;
}

/// Other servers whose directory you looked at, so they stay in the list.
///
/// Per computer, not per account: a server's directory is the same whoever
/// asks.
class DirectoryServers extends Notifier<List<String>> {
  static const key = 'room_directory_v1';

  @override
  List<String> build() {
    final raw = ref.watch(prefsProvider).getString(key);
    if (raw == null) return const [];
    try {
      final json = (jsonDecode(raw) as Map).cast<String, Object?>();
      return List.unmodifiable([
        for (final server in (json['servers'] as List? ?? const []))
          if (server is String) ?normalizeServerName(server),
      ]);
    } on FormatException {
      return const [];
    } on TypeError {
      return const [];
    }
  }

  void _set(List<String> servers) {
    state = List.unmodifiable(servers);
    ref.read(prefsProvider).setString(key, jsonEncode({'servers': servers}));
  }

  /// Adds [server] at the end, unless it is already there.
  void add(String server) {
    if (state.contains(server)) return;
    _set([...state, server]);
  }

  void remove(String server) =>
      _set([...state.where((entry) => entry != server)]);
}

final directoryServersProvider =
    NotifierProvider<DirectoryServers, List<String>>(DirectoryServers.new);
