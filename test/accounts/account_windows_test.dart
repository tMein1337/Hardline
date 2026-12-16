// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/own_profile_provider.dart';
import 'package:hardline/features/accounts/account_entry.dart';
import 'package:hardline/features/accounts/account_registry.dart';
import 'package:hardline/features/accounts/account_windows.dart';
import 'package:hardline/features/accounts/active_client.dart';
import 'package:hardline/features/settings/panes/account_page.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/fake_matrix.dart';

class _FixedActiveClient extends ActiveClientController {
  _FixedActiveClient(this.active);

  final ActiveClient active;

  @override
  ActiveClient build() => active;
}

const _bob = AccountEntry(
  storageKey: 'k2x9',
  userId: '@bob:example.org',
  homeserver: 'example.org',
);

void main() {
  group('windowAccountFromArgs', () {
    test('reads the account a window was opened for', () {
      expect(windowAccountFromArgs(['--account=k2x9']), 'k2x9');
      expect(
        windowAccountFromArgs(['--minimized', '--account=k2x9', '-psn_0_1']),
        'k2x9',
      );
    });

    test('is null for an ordinary launch', () {
      expect(windowAccountFromArgs(const []), isNull);
      expect(windowAccountFromArgs(['--minimized']), isNull);
      expect(windowAccountFromArgs(['--account=']), isNull);
    });
  });

  group('windowTitleFor', () {
    const alice = AccountEntry(
      storageKey: 'a1',
      userId: '@alice:example.org',
      homeserver: 'example.org',
      displayName: 'Alice',
    );

    test('is just the app name while there is one account', () {
      expect(
        windowTitleFor(const AccountsState(entries: [alice]), 'a1'),
        'Hardline',
      );
    });

    test('names the account once there are two', () {
      const accounts = AccountsState(entries: [alice, _bob]);
      expect(windowTitleFor(accounts, 'a1'), 'Alice - Hardline');
      // No display name: the localpart, as everywhere else.
      expect(windowTitleFor(accounts, 'k2x9'), 'bob - Hardline');
    });

    test('uses the Matrix ID where two accounts share a name', () {
      const twin = AccountEntry(
        storageKey: 'a2',
        userId: '@alice:other.org',
        homeserver: 'other.org',
        displayName: 'Alice',
      );
      const accounts = AccountsState(entries: [alice, twin, _bob]);
      expect(windowTitleFor(accounts, 'a1'), '@alice:example.org - Hardline');
      expect(windowTitleFor(accounts, 'a2'), '@alice:other.org - Hardline');
      expect(windowTitleFor(accounts, 'k2x9'), 'bob - Hardline');
    });

    test('is just the app name for an account not in the list', () {
      expect(
        windowTitleFor(const AccountsState(entries: [alice, _bob]), 'gone'),
        'Hardline',
      );
    });
  });

  // Another window writes the account list while this one runs. A change made
  // here must start from what is on disk, or it undoes the other window's.
  test(
    'the account list is changed as it is on disk, not as last read',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      final registry = container.read(accountRegistryProvider.notifier);
      await registry.upsert(
        const AccountEntry(
          storageKey: kDefaultStorageKey,
          userId: '@alice:example.org',
          homeserver: 'example.org',
        ),
      );

      // What the other window's write looks like from here: the file changes,
      // this process's cache does not.
      final onDisk = AccountsState.fromJson(
        jsonDecode(prefs.getString('accounts_v1')!) as Map<String, Object?>,
      );
      await SharedPreferencesStorePlatform.instance.setValue(
        'String',
        'flutter.accounts_v1',
        jsonEncode(
          onDisk.copyWith(entries: [...onDisk.entries, _bob]).toJson(),
        ),
      );

      await registry.refreshProfile(kDefaultStorageKey, displayName: 'Alice');

      final state = container.read(accountRegistryProvider);
      expect(state.entries.map((e) => e.userId), [
        '@alice:example.org',
        '@bob:example.org',
      ]);
      expect(state.byKey(kDefaultStorageKey)!.displayName, 'Alice');
      final saved = AccountsState.fromJson(
        jsonDecode(prefs.getString('accounts_v1')!) as Map<String, Object?>,
      );
      expect(saved, state);
    },
  );

  group('account rows', () {
    Future<void> pumpPage(
      WidgetTester tester, {
      String? windowAccount,
      Set<String> openElsewhere = const {},
    }) async {
      tester.view.physicalSize = const Size(1300, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = FakeMatrixClient();
      final active = windowAccount ?? kDefaultStorageKey;
      final alice = AccountEntry(
        storageKey: active == _bob.storageKey ? 'other' : active,
        userId: client.userID!,
        homeserver: 'example.org',
      );
      SharedPreferences.setMockInitialValues({
        'accounts_v1': jsonEncode(
          AccountsState(
            entries: [alice, _bob],
            activeStorageKey: alice.storageKey,
          ).toJson(),
        ),
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          windowAccountProvider.overrideWithValue(windowAccount),
          accountsOpenElsewhereProvider.overrideWith(
            (ref) => Stream.value(openElsewhere),
          ),
          ownProfileProvider.overrideWith(
            (ref) async => Profile(userId: client.userID!, displayName: 'Kai'),
          ),
          activeClientProvider.overrideWith(
            () => _FixedActiveClient(
              ActiveClient(client: client, storageKey: alice.storageKey),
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
    }

    final openBob = find.byKey(
      const Key('account_open_window_@bob:example.org'),
    );
    final logOutBob = find.byKey(const Key('account_log_out_@bob:example.org'));

    testWidgets('the main window offers both switching and a new window', (
      tester,
    ) async {
      await pumpPage(tester);
      expect(find.text('Switch'), findsOneWidget);
      expect(openBob, findsOneWidget);
      expect(logOutBob, findsOneWidget);
      expect(find.text('Add an account'), findsOneWidget);
    });

    testWidgets('a window opened for one account stays on it', (tester) async {
      await pumpPage(tester, windowAccount: 'w1');
      expect(find.text('Switch'), findsNothing);
      expect(find.text('Add an account'), findsNothing);
      expect(openBob, findsOneWidget);
      expect(logOutBob, findsOneWidget);
    });

    testWidgets('an account open in another window is left alone', (
      tester,
    ) async {
      await pumpPage(tester, openElsewhere: {_bob.storageKey});
      expect(find.byKey(const Key('account_open_elsewhere')), findsOneWidget);
      expect(find.text('Switch'), findsNothing);
      expect(openBob, findsNothing);
      expect(logOutBob, findsNothing);
    });
  });
}
