// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/own_profile_provider.dart';
import 'package:hardline/features/accounts/account_entry.dart';
import 'package:hardline/features/accounts/active_client.dart';
import 'package:hardline/features/phone/phone_layout.dart';
import 'package:hardline/features/settings/device_encryption.dart';
import 'package:hardline/features/settings/panes/about_pane.dart';
import 'package:hardline/features/settings/panes/sessions_pane.dart';
import 'package:hardline/features/settings/sessions_provider.dart';
import 'package:hardline/features/settings/settings_screen.dart';
import 'package:hardline/features/settings/settings_section.dart';
import 'package:hardline/features/settings/widgets/settings_layout.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/voice/audio_devices_provider.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/noise_gate.dart';
import 'package:hardline/l10n/l10n.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart' show Profile;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

class _Active extends ActiveClientController {
  _Active(this._active);

  final ActiveClient _active;

  @override
  ActiveClient build() => _active;
}

/// The pages the web version has, and so the ones a phone shows.
const _pages = [
  SettingsSection.account,
  SettingsSection.sessions,
  SettingsSection.security,
  SettingsSection.appearance,
  SettingsSection.chat,
  SettingsSection.activity,
  SettingsSection.notifications,
  SettingsSection.voice,
  SettingsSection.about,
];

void main() {
  tearDown(() => debugPhoneLayoutEverywhere = false);

  Future<void> pump(
    WidgetTester tester,
    SettingsSection section, {
    double width = 360,
  }) async {
    debugPhoneLayoutEverywhere = true;
    // Tall enough to build a whole page at once.
    tester.view.physicalSize = Size(width, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'quiet_hours_v1': jsonEncode({
        'enabled': true,
        'start': 22 * 60,
        'end': 7 * 60,
        'days': [1, 2, 3, 4, 5],
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final client = FakeMatrixClient();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          ownProfileProvider.overrideWith(
            (ref) async => Profile(userId: client.userID!, displayName: 'Kai'),
          ),
          activeClientProvider.overrideWith(
            () => _Active(
              ActiveClient(client: client, storageKey: kDefaultStorageKey),
            ),
          ),
          audioDevicesProvider.overrideWith(
            (ref) => Stream.value(const AudioDevices.empty()),
          ),
          micLevelProvider.overrideWithValue(
            ValueNotifier(const MicLevel.none()),
          ),
          encryptionAvailableProvider.overrideWithValue(true),
          bootPassphraseProvider.overrideWithValue(null),
          sessionsProvider.overrideWithValue(
            AsyncData([
              const SessionInfo(
                deviceId: 'ABCDEFGH',
                isCurrent: true,
                verified: true,
                canVerify: false,
                displayName: 'Hardline (iPhone)',
              ),
              SessionInfo(
                deviceId: 'IJKLMNOP',
                isCurrent: false,
                verified: false,
                canVerify: true,
                displayName: 'Element Desktop: Windows',
                lastSeenAt: DateTime(2026, 12),
              ),
            ]),
          ),
        ],
        child: MaterialApp(
          // German runs longer than English.
          locale: const Locale('de'),
          localizationsDelegates: kLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // The test font draws every letter as a full square, about twice as
          // wide as the real one. Scaled down, lines come out as long as on a
          // phone.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(0.6)),
            child: L10nScope(child: child),
          ),
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: SettingsScreen(initialSection: section),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openFolds(WidgetTester tester) async {
    // A fold can hold another one.
    for (var round = 0; round < 3; round++) {
      final closed = find.byWidgetPredicate(
        (widget) => widget is SettingsMoreHeader && !widget.open,
      );
      for (final header in tester.widgetList<SettingsMoreHeader>(closed)) {
        header.onTap();
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  // The settings leave timers behind that a disposed tree cancels.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  // An overflow fails the test on its own.
  for (final width in [320.0, 360.0, 430.0]) {
    for (final section in _pages) {
      testWidgets('${section.name} fits a phone ${width.round()} px wide', (
        tester,
      ) async {
        await pump(tester, section, width: width);
        await openFolds(tester);

        final choices = find.byWidgetPredicate(
          (widget) => widget is SettingsChoice,
        );
        for (final label in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: choices, matching: find.byType(RichText)),
        )) {
          expect(
            label.didExceedMaxLines,
            isFalse,
            reason: '"${label.text.toPlainText()}" is cut off',
          );
        }
        await close(tester);
      });
    }
  }

  testWidgets('Appearance offers the blur a phone leaves out', (tester) async {
    await pump(tester, SettingsSection.appearance);
    final row = find.byKey(const Key('phone_blur'));
    final container = ProviderScope.containerOf(tester.element(row));
    expect(container.read(shellPrefsProvider).phoneBlur, isFalse);
    await tester.tap(row);
    await tester.pump();
    expect(container.read(shellPrefsProvider).phoneBlur, isTrue);
    final stored = container.read(prefsProvider).getString('shell_prefs_v1')!;
    expect((jsonDecode(stored) as Map)['phoneBlur'], isTrue);
    await close(tester);
  });

  testWidgets('the weekdays of the quiet hours are big enough to tap', (
    tester,
  ) async {
    await pump(tester, SettingsSection.notifications);
    for (var day = 1; day <= 7; day++) {
      final size = tester.getSize(find.byKey(Key('quiet_hours_day_$day')));
      expect(size.width, greaterThanOrEqualTo(kPhoneTouchTarget));
      expect(size.height, greaterThanOrEqualTo(kPhoneTouchTarget));
    }
    await close(tester);
  });

  testWidgets('a keyword is big enough to pause and to remove', (tester) async {
    await pump(tester, SettingsSection.notifications);
    await tester.enterText(find.byKey(const Key('keyword_field')), 'hi');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.getSize(find.byKey(const Key('keyword_hi'))).width,
      lessThan(140),
    );
    for (final part in ['toggle', 'remove']) {
      final size = tester.getSize(find.byKey(Key('keyword_${part}_hi')));
      expect(size.width, greaterThanOrEqualTo(kPhoneTouchTarget));
      expect(size.height, greaterThanOrEqualTo(kPhoneTouchTarget));
    }
    await close(tester);
  });

  testWidgets('back from a page another one led to finds that one as it was', (
    tester,
  ) async {
    await pump(tester, SettingsSection.account);
    final message = find.byKey(const Key('account_status_message'));
    await tester.enterText(message, 'back soon');
    unawaited(
      SettingsScreen.open(
        tester.element(message),
        section: SettingsSection.sessions,
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(message, findsNothing);
    await tester.tap(find.byKey(const Key('settings_back')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<TextField>(message).controller!.text, 'back soon');
    await close(tester);
  });

  testWidgets('a site group moves by its menu', (tester) async {
    await pump(tester, SettingsSection.chat);
    await openFolds(tester);
    List<String> order() => [
      for (final row
          in find
              .byWidgetPredicate(
                (widget) => switch (widget.key) {
                  ValueKey(:final String value) => value.startsWith(
                    'site_group_more_',
                  ),
                  _ => false,
                },
              )
              .evaluate())
        (row.widget.key! as ValueKey<String>).value.substring(
          'site_group_more_'.length,
        ),
    ];
    final before = order();
    expect(before.length, greaterThan(1));

    await tester.tap(find.byKey(Key('site_group_more_${before.first}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    // The first one has nowhere further up to go.
    expect(find.byKey(Key('site_group_up_${before.first}')), findsNothing);
    await tester.tap(find.byKey(Key('site_group_down_${before.first}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // The menu closed, and nothing else with it.
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(order().take(2), [before[1], before[0]]);
    await close(tester);
  });

  testWidgets('taking back a color leaves its name readable', (tester) async {
    await pump(tester, SettingsSection.appearance, width: 320);
    await openFolds(tester);
    // Only a theme of one's own can be changed.
    await tester.tap(find.byKey(const Key('theme_duplicate')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(l10n.full));
    await tester.pump(const Duration(milliseconds: 400));
    final inherited = ColorSlot.inherited.keys.first;
    final swatch = find.byKey(Key('swatch_$inherited'));
    await tester.tap(swatch);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('color_chip_1')));
    await tester.pump(const Duration(milliseconds: 400));

    final revert = tester.widget<IconButton>(
      find.byKey(const Key('slot_editor_revert')),
    );
    expect(revert.onPressed, isNotNull);
    final name = find.byKey(const Key('slot_editor_name'));
    // On one line, not letter by letter.
    expect(tester.getSize(name).height, lessThan(20));
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.descendant(of: name, matching: find.byType(RichText)),
          )
          .didExceedMaxLines,
      isFalse,
    );
    await close(tester);
  });

  testWidgets('a long keyword keeps its cross in reach', (tester) async {
    await pump(tester, SettingsSection.notifications, width: 320);
    const word = 'a phrase much longer than any phone is wide, and then some';
    await tester.enterText(find.byKey(const Key('keyword_field')), word);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    final cross = tester.getRect(find.byKey(const Key('keyword_remove_$word')));
    expect(cross.right, lessThanOrEqualTo(320));
    await close(tester);
  });

  testWidgets('a page opened from another stays on the one screen', (
    tester,
  ) async {
    await pump(tester, SettingsSection.about);
    unawaited(
      SettingsScreen.open(
        tester.element(find.byType(AboutPane)),
        section: SettingsSection.sessions,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SettingsScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(SessionsPane), findsOneWidget);
  });
}
