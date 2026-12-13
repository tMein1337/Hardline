// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/util/initials.dart';

void main() {
  group('floating initials', () {
    test('one word gives one letter', () {
      expect(floatingInitialsOf('Kai'), 'K');
      expect(floatingInitialsOf('hardline-test'), 'H');
    });

    test('several words give the first and the last', () {
      expect(floatingInitialsOf('Kai (work)'), 'KW');
      expect(floatingInitialsOf('Kai Berg'), 'KB');
      expect(floatingInitialsOf('Anna Maria Weber'), 'AW');
    });

    test('a sigil or nothing', () {
      expect(floatingInitialsOf('@kai:example.org'), 'K');
      expect(floatingInitialsOf('   '), '?');
    });
  });
}
