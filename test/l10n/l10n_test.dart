// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/app_layout.dart';

/// The ICU arguments a message uses: `{name}` and `{count, plural, …}`, but
/// not the case labels of a plural or select (`=1{…}`, `other{…}`).
Set<String> _arguments(String message) => {
  for (final m in RegExp(r'(?<![\w=])\{(\w+)\s*[,}]').allMatches(message))
    m.group(1)!,
};

Map<String, dynamic> _arb(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

void main() {
  tearDown(() => setL10nLocale(const Locale('en')));

  group('translation files', () {
    final template = _arb('lib/l10n/app_en.arb');
    final translations = Directory('lib/l10n')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.arb') && !f.path.endsWith('_en.arb'))
        .toList();

    test('there is at least one translation besides English', () {
      expect(translations, isNotEmpty);
    });

    // Some systems draw these characters as coloured emoji, even plain-looking
    // ones such as U+2197 (macOS). Use an Icon next to the text instead.
    test('no text uses an emoji in place of an icon', () {
      final emoji = RegExp(
        r'[\u{2194}-\u{2199}\u{21A9}\u{21AA}\u{231A}\u{231B}'
        r'\u{23E9}-\u{23FA}\u{25AA}\u{25AB}\u{25B6}\u{25C0}'
        r'\u{2600}-\u{2712}\u{2714}-\u{27BF}\u{2934}\u{2935}'
        r'\u{2B05}-\u{2B55}\u{FE0F}\u{1F000}-\u{1FAFF}]',
        unicode: true,
      );
      for (final arb in [
        template,
        for (final file in translations) _arb(file.path),
      ]) {
        final found = {
          for (final MapEntry(:key, :value) in arb.entries)
            if (value is String && emoji.hasMatch(value)) key: value,
        };
        expect(found, isEmpty);
      }
    });

    for (final file in translations) {
      final arb = _arb(file.path);
      final name = file.uri.pathSegments.last;

      test('$name only has keys the English file has', () {
        final unknown = arb.keys.where(
          (k) => !k.startsWith('@') && !template.containsKey(k),
        );
        expect(unknown, isEmpty);
      });

      test('$name uses the same placeholders as English', () {
        final wrong = <String>[];
        for (final entry in arb.entries) {
          if (entry.key.startsWith('@')) continue;
          final declared =
              ((template['@${entry.key}'] as Map?)?['placeholders'] as Map?)
                  ?.keys
                  .toSet() ??
              const <String>{};
          final english = _arguments(template[entry.key] as String);
          final translated = _arguments(entry.value as String);
          if (english.intersection(declared).length !=
                  translated.intersection(declared).length ||
              !translated
                  .intersection(declared)
                  .containsAll(english.intersection(declared))) {
            wrong.add(entry.key);
          }
        }
        expect(wrong, isEmpty);
      });

      test('$name names its language', () {
        expect(arb['languageName'], isA<String>());
        expect(arb['languageName'], isNot(template['languageName']));
      });
    }

    test('German is complete', () {
      final german = _arb('lib/l10n/app_de.arb');
      final missing = template.keys.where(
        (k) => !k.startsWith('@') && !german.containsKey(k),
      );
      expect(missing, isEmpty);
    });
  });

  test('every shipped language can be looked up', () {
    for (final locale in kSupportedLocales) {
      expect(lookupAppLocalizations(locale).localeName, locale.toString());
    }
    expect(kSupportedLocales, contains(const Locale('de')));
  });

  test('plurals and selects come out in German', () {
    setL10nLocale(const Locale('de'));
    expect(l10n.roomsInCommon(1), '1 gemeinsamer Raum');
    expect(l10n.roomsInCommon(3), '3 gemeinsame Räume');
    expect(l10n.reportThis('room'), 'Diesen Raum melden');
  });

  test('the layout names come out in German', () {
    setL10nLocale(const Locale('de'));
    expect(AppLayout.simple.label, 'Einfach');
    expect(AppLayout.informationRich.label, 'Informationsreich');
  });

  testWidgets('switching the language updates text below L10nScope', (
    tester,
  ) async {
    final locale = ValueNotifier(const Locale('en'));
    await tester.pumpWidget(
      ValueListenableBuilder<Locale>(
        valueListenable: locale,
        builder: (context, value, _) => MaterialApp(
          locale: value,
          supportedLocales: kSupportedLocales,
          localizationsDelegates: kLocalizationsDelegates,
          builder: (context, child) => L10nScope(child: child),
          // const on purpose: it reads the global l10n and has no other
          // reason to rebuild when the language changes.
          home: const _Settings(),
        ),
      ),
    );
    expect(find.text('Settings'), findsOneWidget);

    locale.value = const Locale('de');
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(l10n.localeName, 'de');

    locale.value = const Locale('en');
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
  });
}

class _Settings extends StatelessWidget {
  const _Settings();

  @override
  Widget build(BuildContext context) => Text(l10n.settings);
}
