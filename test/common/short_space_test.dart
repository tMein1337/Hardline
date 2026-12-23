// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/short_space.dart';

void main() {
  Future<void> pump(WidgetTester tester, double height, Widget child) =>
      tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 300, height: height, child: child),
          ),
        ),
      );

  testWidgets('a composer too tall for the space shows its bottom', (
    tester,
  ) async {
    const composer = Key('composer');
    Widget chat(double height) => MessagesAndComposer(
      messages: const SizedBox.expand(key: Key('messages')),
      composer: SizedBox(key: composer, height: height),
    );
    await pump(tester, 200, chat(50));
    expect(tester.getSize(find.byKey(const Key('messages'))).height, 150);
    await pump(tester, 200, chat(320));
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(find.byKey(composer)).dy, 200);
  });

  group('suggestions', () {
    Widget chat(int? selected, {double field = 60, String prefix = 'a'}) =>
        MessagesAndComposer(
          messages: const SizedBox.expand(),
          composer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected != null)
                ComposerSuggestions(
                  ids: [for (var i = 0; i < 8; i++) '$prefix$i'],
                  selected: selected,
                  child: Column(
                    children: [
                      for (var i = 0; i < 8; i++)
                        SizedBox(
                          key: ValueKey(i),
                          height: 36,
                          width: 200,
                          child: const ColoredBox(color: Color(0xFF000000)),
                        ),
                    ],
                  ),
                ),
              SizedBox(key: const Key('field'), height: field),
            ],
          ),
        );
    Rect rect(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

    testWidgets('keep the selected one and the field in view', (tester) async {
      for (final selected in [0, 1, 4, 7, 0]) {
        await pump(tester, 116, chat(selected));
        await tester.pumpAndSettle();
        final row = rect(tester, ValueKey(selected));
        expect(row.top, greaterThanOrEqualTo(-0.01), reason: '$selected');
        expect(row.bottom, lessThanOrEqualTo(56.01), reason: '$selected');
        expect(rect(tester, const Key('field')).bottom, closeTo(116, 0.01));
      }
    });

    testWidgets('go before a tall field where both do not fit', (tester) async {
      for (final selected in [0, 7]) {
        await pump(tester, 116, chat(selected, field: 100));
        await tester.pumpAndSettle();
        final row = rect(tester, ValueKey(selected));
        expect(row.top, greaterThanOrEqualTo(-0.01), reason: '$selected');
        expect(row.bottom, lessThanOrEqualTo(44.01), reason: '$selected');
      }
    });

    testWidgets('leave the bottom of a tall field in view', (tester) async {
      await pump(tester, 116, chat(0, field: 150));
      await tester.pumpAndSettle();
      expect(rect(tester, const Key('field')).bottom, greaterThan(116));
      await pump(tester, 116, chat(null, field: 150));
      await tester.pumpAndSettle();
      expect(rect(tester, const Key('field')).bottom, closeTo(116, 0.01));
    });

    testWidgets('leave the cursor in a tall draft in view', (tester) async {
      final draft = TextEditingController(text: 'line\n' * 12);
      addTearDown(draft.dispose);
      Widget composer({required bool suggest}) => Material(
        child: MessagesAndComposer(
          messages: const SizedBox.expand(),
          composer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (suggest)
                const ComposerSuggestions(
                  ids: ['a'],
                  selected: 0,
                  child: SizedBox(height: 36),
                ),
              TextField(controller: draft, maxLines: null, autofocus: true),
            ],
          ),
        ),
      );
      double cursor() {
        final field = tester
            .state<EditableTextState>(find.byType(EditableText))
            .renderEditable;
        final caret = field.getLocalRectForCaret(draft.selection.extent);
        return field.localToGlobal(caret.center).dy;
      }

      for (final offset in [0, draft.text.length]) {
        await pump(tester, 116, composer(suggest: true));
        await tester.pumpAndSettle();
        draft.selection = TextSelection.collapsed(offset: offset);
        await tester.pumpAndSettle();
        await pump(tester, 116, composer(suggest: false));
        await tester.pumpAndSettle();
        expect(cursor(), inInclusiveRange(0, 116), reason: '$offset');
      }
    });

    testWidgets('scroll back for new ones', (tester) async {
      await pump(tester, 116, chat(0));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ComposerSuggestions), const Offset(0, -90));
      await tester.pumpAndSettle();
      expect(rect(tester, const ValueKey(0)).top, lessThan(0));
      await pump(tester, 116, chat(0, prefix: 'b'));
      await tester.pumpAndSettle();
      expect(rect(tester, const ValueKey(0)).top, closeTo(0, 0.01));
    });
  });
}
