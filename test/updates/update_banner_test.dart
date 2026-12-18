// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/settings_screen.dart';
import 'package:hardline/features/settings/settings_section.dart';
import 'package:hardline/features/updates/release_feed.dart';
import 'package:hardline/features/updates/release_version.dart';
import 'package:hardline/features/updates/update_banner.dart';
import 'package:hardline/features/updates/update_controller.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FoundUpdate extends UpdateController {
  _FoundUpdate(this.status);

  final UpdateStatus status;
  int checks = 0;
  int installs = 0;

  @override
  UpdateStatus build() => status;

  @override
  Future<void> check({bool automatic = false}) async => checks++;

  @override
  Future<void> install([ReleaseInfo? target]) async => installs++;
}

void main() {
  testWidgets('the banner offers Settings › Updates and the GitHub release, '
      'not two ways to the same page', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    // No assets: nothing this installation could install by itself, so the
    // main button is the one to GitHub.
    final release = ReleaseInfo(
      version: ReleaseVersion.tryParse('99.0.0')!,
      tag: 'v99.0.0',
      pageUrl: Uri.parse('https://example.invalid/v99.0.0'),
      preRelease: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          updateControllerProvider.overrideWith(
            () => _FoundUpdate(UpdateStatus(release: release)),
          ),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(body: UpdateBanner()),
        ),
      ),
    );

    expect(find.text('Release on GitHub'), findsOneWidget);
    expect(find.text('Update details'), findsOneWidget);

    await tester.tap(find.byKey(const Key('update_banner_details')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final page = tester.widget<SettingsScreen>(find.byType(SettingsScreen));
    expect(page.initialSection, SettingsSection.updates);
  });

  testWidgets('after a failed check, Try again checks again instead of '
      'installing', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final release = ReleaseInfo(
      version: ReleaseVersion.tryParse('99.0.0')!,
      tag: 'v99.0.0',
      pageUrl: Uri.parse('https://example.invalid/v99.0.0'),
      preRelease: false,
    );
    final controller = _FoundUpdate(
      UpdateStatus(
        phase: UpdatePhase.failed,
        release: release,
        error: 'GitHub answered with HTTP status 500.',
        checkFailed: true,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          updateControllerProvider.overrideWith(() => controller),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: const Scaffold(body: UpdateBanner()),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('update_banner_action')));
    await tester.pump();
    expect(controller.checks, 1);
    expect(controller.installs, 0);
  });
}
