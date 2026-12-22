// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// How two computers' settings become one: item by item, the newer change
/// wins. No network, no storage, so that it can be tested alone.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'sync_items.dart';

/// One setting in the synced copy, and when it was changed.
@immutable
class SyncEntry {
  const SyncEntry(this.value, this.time);

  final Object? value;

  /// Milliseconds since the epoch, by the clock of whoever changed it.
  final int time;
}

/// What this computer last agreed on with the synced copy for one setting.
/// The setting was changed here since if its fingerprint is another one now.
@immutable
class KnownItem {
  const KnownItem(this.print, this.time);

  final String print;
  final int time;
}

/// The time of a setting that was found, not changed: older than any change.
const _found = 1;

@immutable
class SyncMerge {
  const SyncMerge({
    required this.apply,
    required this.copy,
    required this.known,
    required this.upload,
  });

  /// What to change on this computer.
  final Map<String, Object?> apply;

  /// The copy as it should be on the homeserver.
  final Map<String, SyncEntry> copy;
  final Map<String, KnownItem> known;

  /// Whether [copy] is not what the homeserver has.
  final bool upload;
}

/// Compares [local] with the synced [copy].
///
/// A setting nobody has compared yet ([known] lacks it) gives way to the
/// copy: this computer has only just joined in, or has just learned of it.
///
/// Anything in [copy] that this version does not know stays in it, so an
/// older Hardline does not undo what a newer one stored.
SyncMerge mergeSettings({
  required SyncGroup group,
  required Map<String, Object?> local,
  required Map<String, KnownItem> known,
  required Map<String, SyncEntry> copy,
  required int now,
}) {
  final apply = <String, Object?>{};
  final next = {...copy};
  final nextKnown = {...known};
  var upload = false;
  for (final MapEntry(key: id, :value) in local.entries) {
    final before = known[id];
    if (value == kStaysHere) {
      nextKnown[id] = KnownItem(fingerprint(value), before?.time ?? 0);
      continue;
    }
    final print = fingerprint(value);
    final time = switch (before) {
      null => 0,
      _ when before.print == print => before.time,
      _ => max(now, before.time + 1),
    };
    final theirs = copy[id];
    if (theirs != null && theirs.time > time) {
      if (!fitsItem(id, theirs.value)) continue;
      nextKnown[id] = KnownItem(fingerprint(theirs.value), theirs.time);
      if (fingerprint(theirs.value) != print) apply[id] = theirs.value;
      continue;
    }
    if (theirs == null && before == null && value == null) continue;
    final settled = max(time, _found);
    nextKnown[id] = KnownItem(print, settled);
    if (theirs == null || theirs.time < settled) {
      next[id] = SyncEntry(value, settled);
      upload = true;
    }
  }
  return SyncMerge(apply: apply, copy: next, known: nextKnown, upload: upload);
}

/// Makes [local] the synced copy, whatever is in it now.
SyncMerge replaceCopy({
  required Map<String, Object?> local,
  required Map<String, SyncEntry> copy,
  required int now,
}) {
  // Later than everything the other computers have seen.
  final time = copy.values.fold(now, (t, e) => max(t, e.time + 1));
  final next = {...copy};
  final known = <String, KnownItem>{};
  for (final MapEntry(key: id, :value) in local.entries) {
    known[id] = KnownItem(fingerprint(value), time);
    if (value == kStaysHere) continue;
    if (value == null && !copy.containsKey(id)) continue;
    next[id] = SyncEntry(value, time);
  }
  return SyncMerge(apply: const {}, copy: next, known: known, upload: true);
}

/// [items] as the text that is encrypted.
String encodeCopy(
  Map<String, SyncEntry> items, {
  required int at,
  String? device,
}) => jsonEncode({
  'at': at,
  'by': ?device,
  'items': {
    for (final MapEntry(:key, value: entry) in items.entries)
      key: [entry.value, entry.time],
  },
});

/// A group's copy as it was read from the homeserver.
@immutable
class SyncedCopy {
  const SyncedCopy({required this.items, required this.at, this.device});

  final Map<String, SyncEntry> items;

  /// When and by which session it was last written.
  final int at;
  final String? device;
}

/// Reads what [encodeCopy] wrote; throws [FormatException] on anything else.
SyncedCopy decodeCopy(String text) {
  final json = jsonDecode(text);
  if (json case {'items': final Map<String, Object?> items}) {
    final at = json['at'];
    final by = json['by'];
    return SyncedCopy(
      at: at is int ? at : 0,
      device: by is String ? by : null,
      items: {
        for (final MapEntry(:key, :value) in items.entries)
          if (value case [final Object? setting, final int time])
            key: SyncEntry(setting, time),
      },
    );
  }
  throw const FormatException('Not a synced copy');
}
