// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/composer_format.dart';

TextEditingValue _value(String text, int start, [int? end]) => TextEditingValue(
  text: text,
  selection: TextSelection(baseOffset: start, extentOffset: end ?? start),
);

void main() {
  test('wraps the selection and keeps it selected', () {
    final out = applyComposerFormat(
      _value('a word b', 2, 6),
      ComposerFormat.bold,
    );
    expect(out.text, 'a **word** b');
    expect(out.selection.textInside(out.text), 'word');
  });

  test('a second press takes the formatting off again', () {
    final once = applyComposerFormat(
      _value('a word b', 2, 6),
      ComposerFormat.bold,
    );
    final twice = applyComposerFormat(once, ComposerFormat.bold);
    expect(twice.text, 'a word b');
    expect(twice.selection.textInside(twice.text), 'word');
  });

  test('with nothing selected the cursor lands between the markers', () {
    final out = applyComposerFormat(_value('x ', 2), ComposerFormat.code);
    expect(out.text, 'x ``');
    expect(out.selection, const TextSelection.collapsed(offset: 3));
  });

  test('a link selects the address to type over', () {
    final out = applyComposerFormat(
      _value('see here', 4, 8),
      ComposerFormat.link,
    );
    expect(out.text, 'see [here](https://)');
    expect(out.selection.textInside(out.text), 'https://');
  });

  test('lists number each selected line and come off again', () {
    final list = applyComposerFormat(
      _value('one\ntwo\nthree', 0, 13),
      ComposerFormat.numbers,
    );
    expect(list.text, '1. one\n2. two\n3. three');
    final back = applyComposerFormat(list, ComposerFormat.numbers);
    expect(back.text, 'one\ntwo\nthree');
  });

  test('a quote prefixes the whole line the cursor is on', () {
    final out = applyComposerFormat(
      _value('a\nhello\nb', 4),
      ComposerFormat.quote,
    );
    expect(out.text, 'a\n> hello\nb');
  });

  test('a code block goes on lines of its own', () {
    final out = applyComposerFormat(
      _value('ab', 1, 1),
      ComposerFormat.codeBlock,
    );
    expect(out.text, 'a\n```\n\n```\nb');
  });
}
