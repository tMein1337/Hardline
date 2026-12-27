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
  const KnownItem(this.print, this.time, [this.from]);

  final String print;
  final int time;

  /// The fingerprint of the copy's value this one was taken from. Another
  /// one than [print] when a controller here stores that value differently.
  final String? from;
}

/// The time of a setting that was found, not changed: older than any change.
const _found = 1;

/// The time of one that was found and is not as Hardline comes. Later than
/// [_found]: a computer where nobody ever chose anything must not reset it.
const _foundChosen = 2;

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
/// On joining that goes for entries the copy does not have, too: they are
/// removed here, not handed to the other computers. Only what somebody made
/// ([isCreation]) is kept, and shared.
///
/// Two values with the same time, both found when sync was switched on in
/// two places at once, are settled by their fingerprints, so that every
/// computer picks the same one. One that somebody chose wins over a default
/// that was only found.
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
  final joining = known.isEmpty && copy.isNotEmpty;
  var upload = false;
  for (final MapEntry(key: id, :value) in local.entries) {
    final before = known[id];
    if (value == kStaysHere) {
      nextKnown[id] = KnownItem(fingerprint(value), before?.time ?? 0);
      continue;
    }
    final print = fingerprint(value);
    final theirs = copy[id];
    // New to this version, or to the copy: another computer that was first
    // here has only said that nothing was chosen there.
    final chosenHere =
        !joining &&
        !isMapEntry(id) &&
        !isUntouched(id, value) &&
        (theirs == null ||
            theirs.time <= _found && isUntouched(id, theirs.value));
    final time = switch (before) {
      null => chosenHere ? _foundChosen : 0,
      _ when before.print == print => before.time,
      _ => max(now, before.time + 1),
    };
    if (joining &&
        value != null &&
        theirs != null &&
        theirs.value == null &&
        isCreation(id)) {
      // Deleted on another computer. What is still here is not lost to that.
      nextKnown[id] = KnownItem(print, max(now, theirs.time + 1));
      next[id] = SyncEntry(value, max(now, theirs.time + 1));
      upload = true;
      continue;
    }
    if (joining &&
        theirs == null &&
        isMapEntry(id) &&
        !isCreation(id) &&
        !isBuiltIn(id)) {
      nextKnown[id] = KnownItem(fingerprint(null), _found);
      apply[id] = null;
      continue;
    }
    var tieIsOurs = false;
    if (theirs != null && theirs.time >= time) {
      // A newer Hardline stored it in a way this one cannot read. What is here
      // is old then, and not to be taken for new at the next [noteChanges].
      final unread = before ?? KnownItem(print, 0);
      if (!fitsItem(id, theirs.value)) {
        nextKnown[id] = unread;
        continue;
      }
      final value = fingerprint(theirs.value) == print
          ? theirs.value
          : asRead(id, theirs.value);
      if (value == null && theirs.value != null) {
        nextKnown[id] = unread;
        continue;
      }
      final their = fingerprint(value);
      final taken = before?.print == print ? before?.from : null;
      if (theirs.time == time && (their == print || taken == their)) continue;
      // Taken over before, by a version that could not read all of it.
      final reread = taken != null && theirs.time == time;
      if (theirs.time > time || reread || their.compareTo(print) > 0) {
        nextKnown[id] = KnownItem(their, theirs.time, their);
        if (their != print) apply[id] = value;
        continue;
      }
      tieIsOurs = true;
    }
    final settled = max(time, _found);
    nextKnown[id] = KnownItem(print, settled);
    if (theirs == null || theirs.time < settled || tieIsOurs) {
      next[id] = SyncEntry(value, settled);
      upload = true;
    }
  }
  return SyncMerge(apply: apply, copy: next, known: nextKnown, upload: upload);
}

/// What this computer has to remember for [local] to win over whatever is in
/// the synced [copy] at the next [mergeSettings]. What somebody made on
/// another computer is not cleared away by that.
Map<String, KnownItem> claimSettings({
  required Map<String, Object?> local,
  required Map<String, SyncEntry> copy,
  required int now,
}) {
  final time = _after(copy, now);
  return {
    for (final MapEntry(key: id, :value) in local.entries)
      if (value != null || !isCreation(id))
        id: KnownItem(fingerprint(value), time),
  };
}

/// [known] with the time of every change made to [local] since. Comparing
/// can come much later, without a connection for one, and by then the change
/// must not look newer than one made elsewhere in between. The same goes for
/// an entry that is new, a volume for somebody or a pin.
Map<String, KnownItem> noteChanges({
  required Map<String, Object?> local,
  required Map<String, KnownItem> known,
  required int now,
}) => {
  // Without any, this computer has yet to join in.
  if (known.isNotEmpty)
    for (final MapEntry(key: id, :value) in local.entries)
      if (!known.containsKey(id) &&
          isMapEntry(id) &&
          value != null &&
          value != kStaysHere &&
          !cameWithUpdate(id, value))
        id: KnownItem(fingerprint(value), now),
  for (final MapEntry(key: id, value: item) in known.entries)
    id: switch (local[id]) {
      _ when !local.containsKey(id) => item,
      kStaysHere => item,
      final value when fingerprint(value) == item.print => item,
      final value => KnownItem(fingerprint(value), max(now, item.time + 1)),
    },
};

/// Whether nothing was written to one of the copies [a] and [b] since the
/// other.
bool sameCopy(Map<String, SyncEntry> a, Map<String, SyncEntry> b) =>
    a.length == b.length &&
    a.entries.every((e) => b[e.key]?.time == e.value.time);

/// [current] with what this computer [wrote] taken back to [old], as a change
/// that the other computers take over. What one of them changed since then
/// stays; settings [old] did not have go back to their default.
Map<String, SyncEntry> restoreCopy({
  required Map<String, SyncEntry> old,
  required Map<String, SyncEntry> current,
  required Map<String, int> wrote,
  required int now,
}) {
  final time = _after(current, now);
  return {
    for (final MapEntry(key: id, value: entry) in current.entries)
      id: entry.time == wrote[id] ? SyncEntry(old[id]?.value, time) : entry,
  };
}

/// Later than everything the other computers have seen in [copy].
int _after(Map<String, SyncEntry> copy, int now) =>
    copy.values.fold(now, (t, e) => max(t, e.time + 1));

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
