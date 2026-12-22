// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/widgets/theme_library_card.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/theme/theme_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _taken = 'Another theme already has this name.';

void main() {
  late WidgetRef ref;
  late String own;
  late ProviderContainer container;
  late ValueNotifier<bool> page;

  /// Two buttons that open the dialogs for a theme of the user's own.
  Future<void> open(WidgetTester tester) async {
    page = ValueNotifier(true);
    addTearDown(page.dispose);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: page,
              builder: (_, shown, child) => shown ? child! : const SizedBox(),
              child: Consumer(
                builder: (context, widgetRef, _) {
                  ref = widgetRef;
                  return Column(
                    children: [
                      TextButton(
                        onPressed: () => renameTheme(
                          context,
                          ref,
                          ref.read(themeLibraryProvider).byId(own)!,
                        ),
                        child: const Text('open rename'),
                      ),
                      TextButton(
                        onPressed: () => createTheme(context, ref),
                        child: const Text('open create'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.text('open rename')),
    );
    final library = container.read(themeLibraryProvider.notifier);
    own = library.duplicate('hardline_day');
    await library.rename(own, 'Mine');
  }

  String ownName() => container.read(themeLibraryProvider).byId(own)!.name;

  Future<void> show(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  testWidgets('renaming to a taken name says so and changes nothing', (
    tester,
  ) async {
    await open(tester);
    await show(tester, 'open rename');

    await tester.enterText(find.byType(TextField), ' Day Panel ');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.text(_taken), findsOneWidget);
    expect(ownName(), 'Mine');

    // Typing on clears the message, and a free name goes through.
    await tester.enterText(find.byType(TextField), 'Day Panel at home');
    await tester.pump();
    expect(find.text(_taken), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(ownName(), 'Day Panel at home');
  });

  testWidgets('Enter on a taken name keeps the cursor in the field', (
    tester,
  ) async {
    await open(tester);
    await show(tester, 'open rename');

    await tester.enterText(find.byType(TextField), 'Day Panel');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text(_taken), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('keeping the name a theme already has is not an error', (
    tester,
  ) async {
    await open(tester);
    await show(tester, 'open rename');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(ownName(), 'Mine');
  });

  testWidgets('a new theme starts with a free name and refuses a taken one', (
    tester,
  ) async {
    await open(tester);
    await ref.read(themeControllerProvider.notifier).setPreset('hardline_day');
    ref.read(themeLibraryProvider.notifier).duplicate('hardline_day');
    final before = ref.read(themeLibraryProvider).entries.length;
    await show(tester, 'open create');

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'Day Panel (copy) (2)');

    await tester.enterText(find.byType(TextField), 'Mine');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(find.text(_taken), findsOneWidget);
    expect(ref.read(themeLibraryProvider).entries, hasLength(before));
  });

  testWidgets('an empty name is asked for again', (tester) async {
    await open(tester);
    await show(tester, 'open rename');
    await tester.enterText(find.byType(TextField), '  ');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a name.'), findsOneWidget);
    expect(ownName(), 'Mine');
  });

  testWidgets('works when the page behind the dialog is gone', (tester) async {
    await open(tester);
    await show(tester, 'open rename');
    page.value = false;
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'Day Panel');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(find.text(_taken), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Still mine');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(ownName(), 'Still mine');
  });
}
