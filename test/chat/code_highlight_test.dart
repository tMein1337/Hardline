// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/code_highlight.dart';

void main() {
  const base = TextStyle(color: Color(0xff000000));

  int colours(TextSpan span) {
    final seen = <Color?>{};
    span.visitChildren((child) {
      seen.add(child.style?.color);
      return true;
    });
    return seen.length;
  }

  test('a named language is coloured', () {
    final span = highlightCode(
      'void main() { print("hi"); }',
      'dart',
      base: base,
      dark: true,
    );
    expect(span, isNotNull);
    expect(colours(span!), greaterThan(1));
  });

  test('an unknown language is left plain', () {
    expect(
      highlightCode('x', 'no-such-language', base: base, dark: true),
      isNull,
    );
  });

  test('prose is not taken for code', () {
    expect(
      highlightCode(
        'see you tomorrow at the station',
        null,
        base: base,
        dark: false,
      ),
      isNull,
    );
  });

  test('the class names the language', () {
    expect(languageOfClass('language-Rust'), 'rust');
    expect(languageOfClass('other'), isNull);
    expect(languageOfClass(null), isNull);
  });
}
