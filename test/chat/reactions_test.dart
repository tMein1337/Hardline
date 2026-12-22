// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/emoji_data.dart';
import 'package:hardline/features/chat/reactions.dart';
import 'package:hardline/features/chat/widgets/reaction_picker.dart';
import 'package:hardline/features/chat/widgets/reaction_row.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';

ReactionEvent _r(
  String key,
  String sender,
  int minute, {
  String? id,
  bool sent = true,
}) => (
  key: key,
  senderId: sender,
  eventId: id ?? '\$$key$sender$minute',
  timestamp: DateTime(2026, 1, 1, 12, minute),
  sent: sent,
);

void main() {
  group('summarizeReactions', () {
    test('groups by key in the order each key first appeared', () {
      final summary = summarizeReactions([
        _r('🎉', '@b:x', 3),
        _r('👍', '@a:x', 1),
        _r('👍', '@b:x', 2),
      ], me: _me);

      expect(summary.map((s) => s.key), ['👍', '🎉']);
      expect(summary.first.count, 2);
      expect(summary.first.senderIds, ['@a:x', '@b:x']);
    });

    test('one person counts once per key', () {
      final summary = summarizeReactions([
        _r('👍', '@a:x', 1),
        _r('👍', '@a:x', 2),
      ], me: _me);

      expect(summary.single.count, 1);
    });

    test('knows which reaction is ours, and whether it has been sent', () {
      final summary = summarizeReactions([
        _r('👍', '@a:x', 1),
        _r('👍', _me, 2, id: r'$mine', sent: false),
        _r('❤️', '@a:x', 3),
      ], me: _me);

      expect(summary[0].mine, isTrue);
      expect(summary[0].myEventId, r'$mine');
      expect(summary[0].mySent, isFalse);
      expect(summary[1].mine, isFalse);
    });
  });

  group('describeReaction', () {
    test('names everybody up to five', () {
      expect(describeReaction(['You'], '👍'), 'You reacted with 👍');
      expect(
        describeReaction(['Alice', 'Bob', 'You'], '👍'),
        'Alice, Bob and You reacted with 👍',
      );
    });

    test('counts the rest', () {
      expect(
        describeReaction(['a', 'b', 'c', 'd', 'e', 'f', 'g'], '🎉'),
        'a, b, c, d, e and 2 others reacted with 🎉',
      );
    });
  });

  group('searchEmoji', () {
    test('finds by keyword', () {
      expect(searchEmoji('thumbs'), containsAll(['👍', '👎']));
      expect(searchEmoji('heart').first, isNotEmpty);
    });

    test('every word has to match', () {
      expect(searchEmoji('thumbs up'), ['👍']);
    });

    test('an empty query finds nothing rather than everything', () {
      expect(searchEmoji('  '), isEmpty);
    });
  });

  group('the reaction picker', () {
    final theme = buildThemeData(AppPalettes.dark, AppMetrics.standard);

    /// Opens the picker, runs [interact] and returns what was picked.
    Future<String?> open(
      WidgetTester tester,
      Future<void> Function() interact, {
      Size size = const Size(1000, 800),
      Map<String, Object> prefs = const {},
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(prefs);
      final stored = await SharedPreferences.getInstance();
      String? picked = 'not closed';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(stored),
            clientProvider.overrideWithValue(FakeMatrixClient()),
          ],
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    picked = await showReactionPicker(
                      context,
                      anchor: const Rect.fromLTWH(400, 100, 30, 30),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reaction_picker')), findsOneWidget);
      await interact();
      await tester.pumpAndSettle();
      return picked;
    }

    Future<void> search(WidgetTester tester, String text) async {
      await tester.enterText(
        find.byKey(const Key('emoji_picker_search')),
        text,
      );
      await tester.pump();
    }

    testWidgets('a quick reaction is one click', (tester) async {
      final picked = await open(
        tester,
        () => tester.tap(find.byKey(const Key('quick_reaction_👍'))),
      );
      expect(picked, '👍');
      expect(find.byKey(const Key('reaction_picker')), findsNothing);
    });

    testWidgets('an emoji from the grid closes it', (tester) async {
      final picked = await open(
        tester,
        () => tester.tap(find.byKey(const Key('emoji_😃'))),
      );
      expect(picked, '😃');
    });

    testWidgets('has no stickers, which cannot be a reaction', (tester) async {
      await open(tester, () async {
        expect(find.byKey(const Key('emoji_picker_stickers')), findsNothing);
      });
    });

    testWidgets('uses the skin tone of the emoji picker', (tester) async {
      final picked = await open(
        tester,
        () => tester.tap(find.byKey(const Key('quick_reaction_👍'))),
        prefs: {'emoji_skin_tone_v1': 3},
      );
      expect(picked, withSkinTone('👍', 3));
    });

    testWidgets('Enter in the search takes the first match', (tester) async {
      final picked = await open(tester, () async {
        await search(tester, 'rocket');
        await tester.testTextInput.receiveAction(TextInputAction.done);
      });
      expect(picked, '🚀');
    });

    testWidgets('text that is no emoji can still be sent as typed', (
      tester,
    ) async {
      final picked = await open(tester, () async {
        await search(tester, ' LGTM ');
        await tester.tap(find.byKey(const Key('reaction_picker_custom')));
      });
      expect(picked, 'LGTM');
    });

    testWidgets('a sentence is not offered as a reaction', (tester) async {
      await open(tester, () async {
        await search(tester, 'this is far too long');
        expect(find.byKey(const Key('reaction_picker_custom')), findsNothing);
        expect(find.text('No emoji found'), findsOneWidget);
      });
    });

    testWidgets('shrinks to fit a low window', (tester) async {
      final picked = await open(
        tester,
        () => tester.tap(find.byKey(const Key('emoji_😀'))),
        size: const Size(1000, 330),
      );
      expect(picked, '😀');
    });

    testWidgets('is a sheet with finger-sized buttons on a phone', (
      tester,
    ) async {
      debugPhoneLayoutEverywhere = true;
      addTearDown(() => debugPhoneLayoutEverywhere = false);
      final picked = await open(tester, () async {
        final quick = find.byKey(const Key('quick_reaction_🎉'));
        expect(
          tester.getSize(quick).height,
          greaterThanOrEqualTo(kPhoneTouchTarget),
        );
        await tester.tap(quick);
      }, size: const Size(390, 844));
      expect(picked, '🎉');
    });
  });
}
