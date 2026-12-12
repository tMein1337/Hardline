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

void main() {
  testWidgets('status and message only apply with Save', (tester) async {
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
          (ref) async => Profile(userId: client.userID!, displayName: 'Kai'),
        ),
        activeClientProvider.overrideWith(
          () => _FixedActiveClient(
            ActiveClient(client: client, storageKey: kDefaultStorageKey),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: const Scaffold(body: FloatingAccountPane()),
        ),
      ),
    );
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
}
