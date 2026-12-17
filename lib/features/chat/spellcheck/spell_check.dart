// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// ISpellChecker is reached over FFI, which a web build cannot compile.
import 'windows_speller.dart'
    if (dart.library.js_interop) 'windows_speller_web.dart';
import '../../../l10n/l10n.dart';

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

/// What Flutter's text field asks, answered by a [Speller].
///
/// The locale Flutter passes is the app's (English, as the app is not
/// translated yet), not the one the person writes in, so it is ignored for
/// [language].
class SystemSpellCheckService extends SpellCheckService {
  SystemSpellCheckService(this.speller, this.language);

  final Speller speller;
  final String language;

  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) async {
    try {
      return await speller.check(text, language);
    } catch (error) {
      debugPrint('[spellcheck] $error');
      return null;
    }
  }
}

/// The text field setting for the composer: underlined in the palette's
/// danger colour, or off.
SpellCheckConfiguration composerSpellCheck({
  required bool enabled,
  required String language,
  required Color underline,
}) {
  final speller = Speller.system;
  if (!enabled || speller == null) {
    return const SpellCheckConfiguration.disabled();
  }
  return SpellCheckConfiguration(
    spellCheckService: SystemSpellCheckService(speller, language),
    misspelledTextStyle: TextStyle(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.wavy,
      decorationColor: underline,
      decorationThickness: 1.5,
    ),
  );
}

/// The menu entries for the misspelt word under the cursor: its
/// suggestions, and adding it to the dictionary. Empty when the word is
/// spelt right or spell checking is off.
List<ContextMenuButtonItem> spellingMenuItems(EditableTextState state) {
  final speller = Speller.system;
  if (speller == null || !state.spellCheckEnabled) return const [];
  final value = state.textEditingValue;
  final span = state.findSuggestionSpanAtCursorIndex(
    value.selection.baseOffset,
  );
  if (span == null || span.range.end > value.text.length) return const [];
  final word = span.range.textInside(value.text);
  final service = state.widget.spellCheckConfiguration?.spellCheckService;
  final language = service is SystemSpellCheckService ? service.language : '';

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
        // The underline goes with the next keystroke, when the text is
        // checked again; until then the word stays out of the menu.
        final results = state.spellCheckResults;
        if (results != null) {
          state.spellCheckResults = SpellCheckResults(
            results.spellCheckedText,
            [
              for (final other in results.suggestionSpans)
                if (other != span) other,
            ],
          );
        }
        state.hideToolbar();
        speller.learn(word, language).catchError((Object error) {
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
