// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/app_info.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/panes/updates_pane.dart';
import 'package:hardline/features/updates/patch_notes.dart';
import 'package:hardline/features/updates/release_feed.dart';
import 'package:hardline/features/updates/release_version.dart';
import 'package:hardline/features/updates/update_controller.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Status extends UpdateController {
  _Status(this.status);

  final UpdateStatus status;

  @override
  UpdateStatus build() => status;
}

ReleaseInfo _release(String version, String note) => ReleaseInfo(
  version: ReleaseVersion.tryParse(version)!,
  tag: 'v$version',
  pageUrl: Uri.parse('https://example.invalid/v$version'),
  preRelease: version.contains('-'),
  publishedAt: DateTime(2026, 12, 24),
  notes: '### Quick patch notes\n\n- $note',
);

Future<void> _pump(
  WidgetTester tester,
  UpdateStatus status, {
  List<ReleaseInfo> saved = const [],
}) async {
  tester.view.physicalSize = const Size(1240, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  await savePatchNotes(prefs, saved);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        updateControllerProvider.overrideWith(() => _Status(status)),
      ],
      child: MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: const Scaffold(body: UpdatesPane()),
      ),
    ),
  );
}

void main() {
  final notes = find.byKey(const Key('updates_installed_notes'));

  testWidgets('the installed version shows its patch notes at the bottom of '
      'the main column, also while a newer one is on offer', (tester) async {
    final newer = _release('99.0.0', 'From the future');
    await _pump(
      tester,
      UpdateStatus(
        phase: UpdatePhase.available,
        release: newer,
        // A pre-release build on the stable channel still finds its own list.
        releases: [newer, _release(kAppVersion, 'Already here')],
      ),
    );

    expect(
      find.descendant(of: notes, matching: find.text('Already here')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: notes, matching: find.text('From the future')),
      findsNothing,
    );
    expect(
      tester.getTopLeft(notes).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const Key('updates_channel'))).dy,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('before the first check it says how to get them', (tester) async {
    await _pump(tester, const UpdateStatus());
    expect(
      find.descendant(
        of: notes,
        matching: find.text(
          'Check for updates to see what’s new in this version.',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('right after an update the list is there without a check', (
    tester,
  ) async {
    await _pump(
      tester,
      const UpdateStatus(),
      saved: [_release(kAppVersion, 'Already here')],
    );
    expect(
      find.descendant(of: notes, matching: find.text('Already here')),
      findsOneWidget,
    );
  });
}
