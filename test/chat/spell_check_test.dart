// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/spellcheck/spell_check.dart';

class _FakeSpeller implements Speller {
  final learnt = <String>[];
  String? lastLanguage;

  @override
  Future<List<SuggestionSpan>> check(String text, String language) async {
    lastLanguage = language;
    final at = text.indexOf('helo');
    if (at < 0) return const [];
    return [
      SuggestionSpan(TextRange(start: at, end: at + 4), const [
        'hello',
        'help',
      ]),
    ];
  }

  @override
  Future<void> learn(String word, String language) async => learnt.add(word);

  @override
  Future<List<String>> languages() async => const ['de-DE', 'en-US'];
}

void main() {
  late _FakeSpeller speller;
  late SpellingController controller;
  setUp(() {
    Speller.debugOverride = speller = _FakeSpeller();
    controller = SpellingController();
  });
  tearDown(() => Speller.debugOverride = null);

  Future<EditableTextState> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(
            controller: controller,
            spellCheckConfiguration: composerSpellCheck(
              controller: controller,
              enabled: true,
              language: 'de-DE',
              underline: Colors.red,
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'say helo there');
    await tester.pumpAndSettle();
    return tester.state<EditableTextState>(find.byType(EditableText));
  }

  testWidgets('a suggestion replaces the misspelt word', (tester) async {
    final state = await pump(tester);
    expect(speller.lastLanguage, 'de-DE');
    expect(controller.misspelt, hasLength(1));

    state.userUpdateTextEditingValue(
      state.textEditingValue.copyWith(
        selection: const TextSelection.collapsed(offset: 6),
      ),
      SelectionChangedCause.tap,
    );
    final items = spellingMenuItems(state);
    expect(items.map((i) => i.label), [
      'hello',
      'help',
      'Add "helo" to the dictionary',
    ]);
    items.first.onPressed!();
    await tester.pump();
    expect(state.textEditingValue.text, 'say hello there');
    expect(state.textEditingValue.selection.baseOffset, 9);
  });

  testWidgets('emoji stay in colour beside a misspelt word', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'helo ❤️ helo ok');
    await tester.pumpAndSettle();
    final parts = <String, TextStyle?>{};
    tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable
        .text!
        .visitChildren((span) {
          if (span is TextSpan && span.text != null) {
            parts[span.text!] = span.style;
          }
          return true;
        });
    expect(parts['❤️']?.fontFamily, 'Noto Color Emoji');
    expect(parts['helo']?.decorationStyle, TextDecorationStyle.wavy);
  });

  test('underlines move with an edit and leave the edited word', () {
    const found = [
      SuggestionSpan(TextRange(start: 0, end: 3), ['one']),
      SuggestionSpan(TextRange(start: 4, end: 7), ['two']),
      SuggestionSpan(TextRange(start: 8, end: 13), ['three']),
    ];
    controller
      ..text = 'oen tow thre3'
      ..showSpelling('oen tow thre3', found);
    controller.text = 'oen toxxw thre3';
    expect(
      [
        for (final s in controller.misspelt)
          s.range.textInside(controller.text),
      ],
      ['oen', 'thre3'],
    );
    controller.text = '';
    expect(controller.misspelt, isEmpty);
  });

  test('a word written further is no longer the one that was checked', () {
    List<String> after(String checked, String now) {
      controller
        ..text = checked
        ..showSpelling(checked, [
          for (final word in RegExp(r'\w+').allMatches(checked))
            SuggestionSpan(
              TextRange(start: word.start, end: word.end),
              const [],
            ),
        ])
        ..text = now;
      return [for (final s in controller.misspelt) s.range.textInside(now)];
    }

    expect(after('Hardl', 'Hardli'), isEmpty);
    expect(after('Hardl', 'Hardl '), ['Hardl']);
    expect(after('helo wrld', 'helowrld'), isEmpty);
    expect(after('wrld', 'xwrld'), isEmpty);
    expect(after('wrld', 'x wrld'), ['wrld']);
  });

  testWidgets('a word added to the dictionary leaves the menu', (tester) async {
    final state = await pump(tester);
    state.userUpdateTextEditingValue(
      state.textEditingValue.copyWith(
        selection: const TextSelection.collapsed(offset: 5),
      ),
      SelectionChangedCause.tap,
    );
    spellingMenuItems(state).last.onPressed!();
    await tester.pump();
    expect(speller.learnt, ['helo']);
    expect(spellingMenuItems(state), isEmpty);
  });

  testWidgets('nothing is offered on a word spelt right', (tester) async {
    final state = await pump(tester);
    state.userUpdateTextEditingValue(
      state.textEditingValue.copyWith(
        selection: const TextSelection.collapsed(offset: 1),
      ),
      SelectionChangedCause.tap,
    );
    expect(spellingMenuItems(state), isEmpty);
  });

  test('switched off, or with no checker, nothing is checked', () {
    expect(
      composerSpellCheck(
        controller: controller,
        enabled: false,
        language: '',
        underline: Colors.red,
      ),
      const SpellCheckConfiguration.disabled(),
    );
    Speller.debugOverride = null;
    expect(
      composerSpellCheck(
        controller: controller,
        enabled: true,
        language: '',
        underline: Colors.red,
      ),
      const SpellCheckConfiguration.disabled(),
    );
  });

  test('the prefs keep the spelling choice', () {
    const prefs = ChatPrefsState(
      spellCheck: false,
      spellCheckLanguage: 'de-DE',
    );
    final back = ChatPrefsState.fromJson(prefs.toJson());
    expect(back.spellCheck, isFalse);
    expect(back.spellCheckLanguage, 'de-DE');
    expect(const ChatPrefsState().spellCheck, isTrue);
  });
}
