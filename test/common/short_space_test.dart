// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/short_space.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';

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
      composer: ShortSpaceScroll(
        child: SizedBox(key: composer, height: height),
      ),
    );
    await pump(tester, 200, chat(50));
    expect(tester.getSize(find.byKey(const Key('messages'))).height, 150);
    await pump(tester, 200, chat(320));
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(find.byKey(composer)).dy, 200);
    // Some of the messages stay, or they would be read unseen.
    expect(tester.getSize(find.byKey(const Key('messages'))).height, 40);
  });

  group('suggestions', () {
    late TextEditingController draft;
    setUp(() => draft = TextEditingController(text: 'line'));
    tearDown(() => draft.dispose());

    Widget chat(int? selected, {String prefix = 'a'}) => Material(
      child: MessagesAndComposer(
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
                      SizedBox(key: ValueKey(i), height: 36, width: 200),
                  ],
                ),
              ),
            Flexible(
              child: ShortSpaceScroll(
                child: TextField(
                  controller: draft,
                  maxLines: 8,
                  minLines: 1,
                  autofocus: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    Rect row(WidgetTester tester, int index) =>
        tester.getRect(find.byKey(ValueKey(index)));
    Rect rows(WidgetTester tester) =>
        tester.getRect(find.byType(ComposerSuggestions));
    void expectShown(WidgetTester tester, int index) {
      expect(
        row(tester, index).top,
        greaterThanOrEqualTo(rows(tester).top - 0.01),
      );
      expect(
        row(tester, index).bottom,
        lessThanOrEqualTo(rows(tester).bottom + 0.01),
      );
    }

    double cursor(WidgetTester tester) {
      final field = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final caret = field.getLocalRectForCaret(draft.selection.extent);
      return field.localToGlobal(caret.center).dy;
    }

    testWidgets('keep the selected one and the field in view', (tester) async {
      for (final selected in [0, 1, 4, 7, 0]) {
        await pump(tester, 156, chat(selected));
        await tester.pumpAndSettle();
        expectShown(tester, selected);
        expect(cursor(tester), inInclusiveRange(rows(tester).bottom, 156));
      }
    });

    testWidgets('leave a field its height in the shortest side card', (
      tester,
    ) async {
      const field = Key('field');
      // Less the card's tabs and the thread's header.
      const space = kMinSideCardHeight - 46 - 38;
      await pump(
        tester,
        space,
        const MessagesAndComposer(
          messages: SizedBox.expand(),
          composer: Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ComposerSuggestions(
                  ids: ['a'],
                  selected: 0,
                  child: SizedBox(height: 200),
                ),
                Flexible(
                  child: ShortSpaceScroll(
                    child: SizedBox(key: field, height: 54),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        tester.getRect(find.byKey(field)).top,
        greaterThanOrEqualTo(rows(tester).bottom),
      );
      expect(rows(tester).height, greaterThanOrEqualTo(44));
    });

    testWidgets('keep the selected one as the space shrinks', (tester) async {
      await pump(tester, 400, chat(7));
      await tester.pumpAndSettle();
      await pump(tester, 156, chat(7));
      await tester.pumpAndSettle();
      expectShown(tester, 7);
    });

    testWidgets('stay as a tall draft is typed on', (tester) async {
      draft.text = 'line\n' * 6;
      await pump(tester, 156, chat(0));
      await tester.pumpAndSettle();
      for (final text in ['@', '@a', '@an']) {
        await tester.enterText(find.byType(TextField), 'line\n' * 6 + text);
        await tester.pumpAndSettle();
        expectShown(tester, 0);
        expect(cursor(tester), inInclusiveRange(rows(tester).bottom, 156));
      }
      await pump(tester, 156, chat(null));
      await tester.pumpAndSettle();
      expect(cursor(tester), inInclusiveRange(0, 156));
    });

    testWidgets('are all there where they fit', (tester) async {
      await pump(tester, 500, chat(0));
      await tester.pumpAndSettle();
      expect(rows(tester).height, 8 * 36);
    });

    testWidgets('scroll back for new ones', (tester) async {
      await pump(tester, 156, chat(0));
      await tester.pumpAndSettle();
      final top = row(tester, 0).top;
      await tester.drag(find.byType(ComposerSuggestions), const Offset(0, -90));
      await tester.pumpAndSettle();
      expect(row(tester, 0).top, lessThan(top));
      await pump(tester, 156, chat(0, prefix: 'b'));
      await tester.pumpAndSettle();
      expect(row(tester, 0).top, closeTo(top, 0.01));
    });
  });
}
