// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

import 'spell_check.dart';

/// Windows' own spell checker (`ISpellChecker`, Windows 8 and later), over
/// COM. Its dictionaries are the language packs installed in Windows, and
/// "Add to dictionary" lands in the same list every other program uses.
///
/// Lists, errors and their enumerators are released here as soon as they
/// are read ([IUnknown.detach] first, so the finalizer does not release
/// them a second time); the factory and the checkers live as long as the
/// app.
///
/// Called on the platform thread, which the runner has already joined to a
/// single-threaded COM apartment; [CoInitializeEx] here only makes sure.
class WindowsSpeller implements Speller {
  ISpellCheckerFactory? _factory;
  final _checkers = <String, ISpellChecker?>{};

  ISpellCheckerFactory get _spellers => _factory ??= () {
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    return SpellCheckerFactory.createInstance();
  }();

  @override
  Future<List<String>> languages() async {
    final listObject = _spellers.supportedLanguages;
    final list = IEnumString(listObject)..detach();
    final item = calloc<Pointer<Utf16>>();
    final fetched = calloc<Uint32>();
    final tags = <String>[];
    try {
      while (list.next(1, item, fetched) == S_OK && fetched.value == 1) {
        tags.add(item.value.toDartString());
        CoTaskMemFree(item.value);
      }
    } finally {
      free(item);
      free(fetched);
      list.release();
      free(listObject);
    }
    return tags;
  }

  /// The checker for [language], or the nearest one Windows has: the same
  /// language in another region, then English.
  Future<ISpellChecker?> _checkerFor(String language) async {
    final wanted = language.isEmpty ? systemLanguageTag() : language;
    if (_checkers.containsKey(wanted)) return _checkers[wanted];
    ISpellChecker? checker = _create(wanted);
    if (checker == null) {
      final base = wanted.split('-').first.toLowerCase();
      final tags = await languages();
      for (final tag in [
        ...tags.where((t) => t.toLowerCase().startsWith('$base-')),
        ...tags.where((t) => t.toLowerCase().startsWith('en-')),
      ]) {
        checker = _create(tag);
        if (checker != null) break;
      }
    }
    return _checkers[wanted] = checker;
  }

  ISpellChecker? _create(String tag) => using((arena) {
    final native = tag.toNativeUtf16(allocator: arena);
    final supported = arena<Int32>();
    if (FAILED(_spellers.isSupported(native, supported)) ||
        supported.value == 0) {
      return null;
    }
    final object = calloc<COMObject>();
    if (FAILED(_spellers.createSpellChecker(native, object.cast()))) {
      free(object);
      return null;
    }
    return ISpellChecker(object);
  });

  @override
  Future<List<SuggestionSpan>> check(String text, String language) async {
    final checker = await _checkerFor(language);
    if (checker == null || text.trim().isEmpty) return const [];
    final native = text.toNativeUtf16();
    final errorsObject = calloc<COMObject>();
    try {
      if (FAILED(checker.check(native, errorsObject.cast()))) return const [];
      final errors = IEnumSpellingError(errorsObject)..detach();
      final spans = <SuggestionSpan>[];
      try {
        while (true) {
          final errorObject = calloc<COMObject>();
          if (errors.next(errorObject.cast()) != S_OK) {
            free(errorObject);
            break;
          }
          final error = ISpellingError(errorObject)..detach();
          try {
            final start = error.startIndex;
            final end = start + error.length;
            if (end > text.length) continue;
            final suggestions = switch (error.correctiveAction) {
              CORRECTIVE_ACTION_REPLACE => [_take(error.replacement)],
              CORRECTIVE_ACTION_DELETE => [''],
              CORRECTIVE_ACTION_GET_SUGGESTIONS => _suggest(
                checker,
                text.substring(start, end),
              ),
              _ => const <String>[],
            };
            spans.add(
              SuggestionSpan(TextRange(start: start, end: end), suggestions),
            );
          } finally {
            error.release();
            free(errorObject);
          }
        }
      } finally {
        errors.release();
      }
      return spans;
    } finally {
      free(native);
      free(errorsObject);
    }
  }

  List<String> _suggest(ISpellChecker checker, String word) {
    final native = word.toNativeUtf16();
    final listObject = calloc<COMObject>();
    try {
      if (FAILED(checker.suggest(native, listObject.cast()))) return const [];
      final list = IEnumString(listObject)..detach();
      final item = calloc<Pointer<Utf16>>();
      final fetched = calloc<Uint32>();
      final words = <String>[];
      try {
        while (words.length < 5 &&
            list.next(1, item, fetched) == S_OK &&
            fetched.value == 1) {
          words.add(_take(item.value));
        }
      } finally {
        free(item);
        free(fetched);
        list.release();
      }
      return words;
    } finally {
      free(native);
      free(listObject);
    }
  }

  /// A string Windows allocated, read and handed back.
  static String _take(Pointer<Utf16> text) {
    final value = text.toDartString();
    CoTaskMemFree(text);
    return value;
  }

  @override
  Future<void> learn(String word, String language) async {
    final checker = await _checkerFor(language);
    if (checker == null) return;
    final native = word.toNativeUtf16();
    try {
      checker.add(native);
    } finally {
      free(native);
    }
  }
}
