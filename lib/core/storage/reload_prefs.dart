// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'counting_prefs.dart';

final _changed = StreamController<Set<String>>.broadcast();

/// The preferences a [reloadPrefs] found changed by another window or tab.
/// Controllers that had read them still hold the old values, and would write
/// them back with the next change to anything stored under the same key.
Stream<Set<String>> get prefsChangedElsewhere => _changed.stream;

/// `SharedPreferences.reload()` that loses nothing stored while it reads, and
/// tells [prefsChangedElsewhere] what is new.
Future<void> reloadPrefs(SharedPreferences prefs) async {
  final before = {for (final key in prefs.getKeys()) key: prefs.get(key)};
  int writes;
  do {
    writes = CountingPrefsStore.writes;
    await prefs.reload();
  } while (writes != CountingPrefsStore.writes);
  bool same(Object? a, Object? b) =>
      a is List && b is List ? listEquals(a, b) : a == b;
  final changed = {
    for (final key in {...before.keys, ...prefs.getKeys()})
      if (!same(before[key], prefs.get(key))) key,
  };
  if (changed.isNotEmpty) _changed.add(changed);
}
