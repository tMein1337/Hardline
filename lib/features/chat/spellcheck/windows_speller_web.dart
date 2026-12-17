// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'spell_check.dart';

/// The web build's stand-in for the Windows spell checker. Never constructed:
/// `spell_check.dart` only makes one on Windows.
class WindowsSpeller implements Speller {
  @override
  Future<List<SuggestionSpan>> check(String text, String language) async =>
      const [];

  @override
  Future<void> learn(String word, String language) async {}

  @override
  Future<List<String>> languages() async => const [];
}
