// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/own_profile_provider.dart';
import 'package:hardline/features/accounts/account_entry.dart';
import 'package:hardline/features/accounts/active_client.dart';
import 'package:hardline/features/people/own_status.dart';
import 'package:hardline/features/settings/panes/account_page.dart';
import 'package:hardline/features/settings/profile_controller.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

class _FixedActiveClient extends ActiveClientController {
  _FixedActiveClient(this.active);

  final ActiveClient active;

  @override
  ActiveClient build() => active;
}

class _BusyProfile extends ProfileController {
  @override
  AsyncValue<void> build() => const AsyncLoading();
}

Future<ProviderContainer> _pumpPane(
  WidgetTester tester, {
  List<dynamic> overrides = const [],
  Profile? Function()? profile,
}) async {
  tester.view.physicalSize = const Size(1300, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final client = FakeMatrixClient();
  final container = ProviderContainer(
    overrides: [
      prefsProvider.overrideWithValue(prefs),
      clientProvider.overrideWithValue(client),
      ownProfileProvider.overrideWith(
        (ref) async => profile == null
            ? Profile(userId: client.userID!, displayName: 'Kai')
            : profile(),
      ),
      activeClientProvider.overrideWith(
        () => _FixedActiveClient(
          ActiveClient(client: client, storageKey: kDefaultStorageKey),
        ),
      ),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
        home: const Scaffold(body: FloatingAccountPane()),
      ),
    ),
  );
  return container;
}

void main() {
  testWidgets('status and message only apply with Save', (tester) async {
    final container = await _pumpPane(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_preview')), findsOneWidget);
    expect(find.byKey(const Key('account_unsaved')), findsNothing);

    await tester.tap(find.text('Away').first);
    await tester.enterText(
      find.byKey(const Key('account_status_message')),
      'Deep in a build',
    );
    await tester.pump();
    expect(find.byKey(const Key('account_unsaved')), findsOneWidget);
    expect(find.text('after saving'), findsOneWidget);
    expect(container.read(ownStatusProvider).kind, StatusKind.online);

    await tester.tap(find.byKey(const Key('account_discard')));
    await tester.pump();
    expect(find.byKey(const Key('account_unsaved')), findsNothing);

    await tester.tap(find.text('Away').first);
    await tester.pump();
    await tester.tap(find.byKey(const Key('account_save')));
    await tester.pumpAndSettle();
    expect(container.read(ownStatusProvider).kind, StatusKind.away);
    expect(find.byKey(const Key('account_unsaved')), findsNothing);

    await tester.tap(find.byKey(const Key('account_more')));
    await tester.pump();
    expect(find.text('Ignored people'), findsOneWidget);
    expect(find.byKey(const Key('account_password')), findsOneWidget);
  });

  testWidgets('the unsaved marker lines up with the heading', (tester) async {
    await _pumpPane(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Away').first);
    await tester.pump();

    final heading = tester.getRect(find.text('HOW OTHERS SEE YOU'));
    final marker = tester.getRect(find.text('after saving'));
    expect(marker.center.dy, moreOrLessEquals(heading.center.dy, epsilon: 1));
    expect(marker.left - heading.right, moreOrLessEquals(8, epsilon: 0.01));
  });

  testWidgets('the copy button keeps clear of the Matrix ID', (tester) async {
    await _pumpPane(tester);
    await tester.pumpAndSettle();
    final copy = find.byKey(const Key('account_copy_id'));
    final row = find.ancestor(of: copy, matching: find.byType(Row)).first;
    final id = find.descendant(of: row, matching: find.byType(Text)).first;
    expect(
      tester.getRect(copy).left - tester.getRect(id).right,
      moreOrLessEquals(8, epsilon: 0.01),
    );
  });

  testWidgets('a status set elsewhere is no unsaved change', (tester) async {
    final container = await _pumpPane(tester);
    await tester.pumpAndSettle();
    await container
        .read(ownStatusProvider.notifier)
        .set(const OwnStatus(kind: StatusKind.doNotDisturb, message: 'Asleep'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_unsaved')), findsNothing);
    expect(find.text('Asleep'), findsWidgets);
  });

  testWidgets('a profile that cannot be had leaves the name', (tester) async {
    Profile? profile = Profile(userId: '@kai:x', displayName: 'Kai');
    final container = await _pumpPane(tester, profile: () => profile);
    await tester.pumpAndSettle();
    profile = null;
    container.invalidate(ownProfileProvider);
    await tester.pumpAndSettle();
    expect(find.text('Kai'), findsWidgets);
    expect(find.byKey(const Key('account_unsaved')), findsNothing);
    profile = Profile(userId: '@kai:x', displayName: 'Kay');
    container.invalidate(ownProfileProvider);
    await tester.pumpAndSettle();
    expect(find.text('Kay'), findsWidgets);
    expect(find.byKey(const Key('account_unsaved')), findsNothing);
  });

  testWidgets('Save waits while a picture is still uploading', (tester) async {
    // The controller drops a request that arrives while another runs, so a
    // name saved now would be lost yet reported as saved.
    await _pumpPane(
      tester,
      overrides: [profileControllerProvider.overrideWith(_BusyProfile.new)],
    );
    // Not pumpAndSettle: the busy state keeps a progress indicator spinning.
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Away').first);
    await tester.pump();
    expect(find.byKey(const Key('account_unsaved')), findsOneWidget);
    final save = tester.widget<FilledButton>(
      find.byKey(const Key('account_save')),
    );
    expect(save.onPressed, isNull);
  });
}
