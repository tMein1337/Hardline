// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// ISpellChecker is reached over FFI, which a web build cannot compile.
import 'windows_speller.dart'
    if (dart.library.js_interop) 'windows_speller_web.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// Spell checking in the composer, by asking the system's own checker:
/// `ISpellChecker` on Windows, `NSSpellChecker` on macOS. Its dictionaries
/// and the words a person added to them are the ones every other program
/// uses. Linux has no such service to ask, so there is none there.
abstract class Speller {
  /// The words in [text] that are misspelt, with what to put instead.
  /// [language] is a tag such as `de-DE`, or empty for the system's.
  Future<List<SuggestionSpan>> check(String text, String language);

  /// Adds [word] to the person's dictionary for [language].
  Future<void> learn(String word, String language);

  /// The tags the system can check, for the settings.
  Future<List<String>> languages();

  static Speller? _instance;
  static bool _made = false;

  /// The system's checker, or null where there is none.
  static Speller? get system {
    if (!_made) {
      _made = true;
      if (!kIsWeb && Platform.isWindows) _instance = WindowsSpeller();
      if (!kIsWeb && Platform.isMacOS) _instance = _MacSpeller();
    }
    return _instance;
  }

  /// For tests: a checker in place of the system's.
  @visibleForTesting
  static set debugOverride(Speller? speller) {
    _made = true;
    _instance = speller;
  }
}

/// The system's own language, as a tag.
String systemLanguageTag() =>
    PlatformDispatcher.instance.locale.toLanguageTag();

final _letter = RegExp(r"[\p{L}\p{M}\p{N}'’]", unicode: true);

/// The composer's controller, which underlines what is misspelt itself.
///
/// Flutter draws a field with spelling results without asking its controller,
/// and the emoji would lose their font. So the results come here instead.
class SpellingController extends EmojiEditingController {
  String _checkedText = '';
  List<SuggestionSpan> _found = const [];
  TextStyle _look = const TextStyle();
  bool _disposed = false;

  /// Takes what the checker [found] in [checkedText].
  void showSpelling(String checkedText, List<SuggestionSpan> found) {
    if (_disposed) return;
    final changed = _found.isNotEmpty || found.isNotEmpty;
    _checkedText = checkedText;
    _found = found;
    if (changed) notifyListeners();
  }

  /// What is misspelt in [text]. A word that was edited since the last check
  /// is left out, and the words after an edit move along with it.
  List<SuggestionSpan> get misspelt {
    if (_found.isEmpty || text == _checkedText) return _found;
    final before = _checkedText;
    final shorter = math.min(before.length, text.length);
    var head = 0;
    while (head < shorter && before[head] == text[head]) {
      head++;
    }
    var tail = 0;
    while (tail < shorter - head &&
        before[before.length - 1 - tail] == text[text.length - 1 - tail]) {
      tail++;
    }
    final moved = text.length - before.length;
    // An edit right beside a word belongs to it when it leaves a letter there.
    bool letterAt(int i) =>
        i >= 0 && i < text.length && _letter.hasMatch(text[i]);
    return [
      for (final span in _found)
        if (span.range.end < head || span.range.end == head && !letterAt(head))
          span
        else if (span.range.start > before.length - tail ||
            span.range.start == before.length - tail &&
                !letterAt(text.length - tail - 1))
          SuggestionSpan(
            TextRange(
              start: span.range.start + moved,
              end: span.range.end + moved,
            ),
            span.suggestions,
          ),
    ];
  }

  /// The misspelt word the cursor is in or beside.
  SuggestionSpan? get misspeltAtCursor {
    final cursor = selection.baseOffset;
    for (final span in misspelt) {
      if (span.range.start <= cursor && cursor <= span.range.end) return span;
    }
    return null;
  }

  /// The word being written is not underlined yet.
  @override
  List<(TextRange, TextStyle)> get marks {
    final writing = misspeltAtCursor;
    return [
      for (final span in misspelt)
        if (span != writing) (span.range, _look),
    ];
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// What Flutter's text field asks, answered by a [Speller] to [controller].
///
/// The locale Flutter passes is the app's (English, as the app is not
/// translated yet), not the one the person writes in, so it is ignored for
/// [language].
class SystemSpellCheckService extends SpellCheckService {
  SystemSpellCheckService(this.speller, this.language, this.controller);

  final Speller speller;
  final String language;
  final SpellingController controller;

  /// Always null: the results are the [controller]'s to draw.
  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) async {
    try {
      controller.showSpelling(text, await speller.check(text, language));
    } catch (error) {
      debugPrint('[spellcheck] $error');
    }
    return null;
  }
}

/// The text field setting for the composer: underlined in the palette's
/// danger colour, or off. [controller] is the field's own.
SpellCheckConfiguration composerSpellCheck({
  required SpellingController controller,
  required bool enabled,
  required String language,
  required Color underline,
}) {
  final speller = Speller.system;
  if (!enabled || speller == null) {
    controller._found = const [];
    return const SpellCheckConfiguration.disabled();
  }
  controller._look = TextStyle(
    decoration: TextDecoration.underline,
    decorationStyle: TextDecorationStyle.wavy,
    decorationColor: underline,
    decorationThickness: 1.5,
  );
  return SpellCheckConfiguration(
    spellCheckService: SystemSpellCheckService(speller, language, controller),
    misspelledTextStyle: controller._look,
  );
}

/// The menu entries for the misspelt word under the cursor: its
/// suggestions, and adding it to the dictionary. Empty when the word is
/// spelt right or spell checking is off.
List<ContextMenuButtonItem> spellingMenuItems(EditableTextState state) {
  final speller = Speller.system;
  final service = state.widget.spellCheckConfiguration?.spellCheckService;
  if (speller == null || service is! SystemSpellCheckService) return const [];
  final controller = service.controller;
  final value = state.textEditingValue;
  final span = controller.misspeltAtCursor;
  if (span == null) return const [];
  final word = span.range.textInside(value.text);

  void replace(String with_) {
    final next = value.replaced(span.range, with_);
    state.userUpdateTextEditingValue(
      next.copyWith(
        selection: TextSelection.collapsed(
          offset: span.range.start + with_.length,
        ),
      ),
      SelectionChangedCause.toolbar,
    );
    state.hideToolbar();
  }

  return [
    for (final suggestion in span.suggestions.take(5))
      ContextMenuButtonItem(
        label: suggestion.isEmpty ? l10n.removeWord(word) : suggestion,
        onPressed: () => replace(suggestion),
      ),
    if (span.suggestions.isEmpty)
      ContextMenuButtonItem(label: l10n.noSuggestions, onPressed: null),
    ContextMenuButtonItem(
      label: l10n.addWordDictionary(word),
      onPressed: () {
        controller.showSpelling(value.text, [
          for (final other in controller.misspelt)
            if (other.range != span.range) other,
        ]);
        state.hideToolbar();
        speller.learn(word, service.language).catchError((Object error) {
          debugPrint('[spellcheck] $error');
        });
      },
    ),
  ];
}

/// macOS, over `hardline/spellcheck` in `MainFlutterWindow.swift`.
class _MacSpeller implements Speller {
  static const _channel = MethodChannel('hardline/spellcheck');

  @override
  Future<List<SuggestionSpan>> check(String text, String language) async {
    final spans = await _channel.invokeListMethod<Object?>('check', {
      'text': text,
      if (language.isNotEmpty) 'language': language.replaceAll('-', '_'),
    });
    return [
      for (final raw in spans ?? const <Object?>[])
        if (raw case [final int start, final int length, final List guesses])
          SuggestionSpan(TextRange(start: start, end: start + length), [
            for (final guess in guesses)
              if (guess is String) guess,
          ]),
    ];
  }

  @override
  Future<void> learn(String word, String language) =>
      _channel.invokeMethod<void>('learn', word);

  @override
  Future<List<String>> languages() async {
    final list = await _channel.invokeListMethod<String>('languages');
    return [
      for (final tag in list ?? const <String>[]) tag.replaceAll('_', '-'),
    ];
  }
}
