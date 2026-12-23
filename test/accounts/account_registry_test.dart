// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/accounts/account_entry.dart';
import 'package:hardline/features/accounts/account_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const alice = AccountEntry(
    storageKey: kDefaultStorageKey,
    userId: '@alice:example.org',
    homeserver: 'example.org',
    displayName: 'Alice',
    avatarUrl: 'mxc://example.org/abc',
  );
  const bob = AccountEntry(
    storageKey: 'k2x9',
    userId: '@bob:example.org',
    homeserver: 'example.org',
  );

  group('AccountEntry', () {
    test('round-trips through JSON', () {
      expect(AccountEntry.fromJson(alice.toJson()), alice);
      expect(AccountEntry.fromJson(bob.toJson()), bob);
    });

    test('falls back to the localpart when no display name is cached', () {
      expect(bob.label, 'bob');
      expect(alice.label, 'Alice');
    });

    test('rejects entries with nothing to identify them by', () {
      expect(AccountEntry.fromJson(null), isNull);
      expect(AccountEntry.fromJson('nonsense'), isNull);
      expect(AccountEntry.fromJson({'userId': '@a:b'}), isNull);
      expect(AccountEntry.fromJson({'storageKey': 'k'}), isNull);
      expect(
        AccountEntry.fromJson({'storageKey': '', 'userId': '@a:b'}),
        isNull,
      );
    });
  });

  group('AccountsState', () {
    test('round-trips through JSON', () {
      const state = AccountsState(
        entries: [alice, bob],
        activeStorageKey: 'k2x9',
      );
      expect(AccountsState.fromJson(state.toJson()), state);
    });

    // A corrupt row must cost one account, not the ability to start.
    test('drops unparseable entries and keeps the rest', () {
      final state = AccountsState.fromJson({
        'entries': [
          alice.toJson(),
          {'userId': '@broken:example.org'},
          bob.toJson(),
        ],
        'active': kDefaultStorageKey,
      });

      expect(state.entries, [alice, bob]);
      expect(state.activeStorageKey, kDefaultStorageKey);
    });

    // Nothing downstream can open a database for an account that is not there,
    // so the active key must never survive its entry.
    test('repoints active when it names an entry that did not survive', () {
      final state = AccountsState.fromJson({
        'entries': [bob.toJson()],
        'active': 'gone',
      });

      expect(state.activeStorageKey, bob.storageKey);
    });

    test('is empty for a blob with nothing usable in it', () {
      final state = AccountsState.fromJson({'entries': 'not a list'});
      expect(state.entries, isEmpty);
      expect(state.activeStorageKey, isNull);
      expect(state.isEmpty, isTrue);
    });

    test(
      'removing the active account is not representable as a dangling key',
      () {
        const state = AccountsState(
          entries: [alice, bob],
          activeStorageKey: kDefaultStorageKey,
        );
        expect(state.active, alice);
        expect(state.byUserId('@bob:example.org'), bob);
        expect(state.byKey('nope'), isNull);
      },
    );
  });

  test('a person signing in over another session is listed once', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final registry = container.read(accountRegistryProvider.notifier);
    await registry.upsert(bob);
    await registry.upsert(alice);
    final entry = AccountEntry(
      storageKey: alice.storageKey,
      userId: bob.userId,
      homeserver: bob.homeserver,
    );
    await registry.upsert(entry);
    expect(container.read(accountRegistryProvider).entries, [entry]);
  });

  test('a session that is still listed was not replaced', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final registry = container.read(accountRegistryProvider.notifier);
    await registry.upsert(bob);
    await changeReplacedSessions(
      prefs,
      (all) => all[bob.storageKey] = bob.userId,
    );
    expect(readReplacedSessions(prefs), isEmpty);
    await registry.remove(bob.storageKey);
    expect(readReplacedSessions(prefs), {bob.storageKey: bob.userId});
  });

  test('remembers replaced sessions until all accounts are erased', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      changeReplacedSessions(prefs, (all) => all['abc'] = '@me:x'),
      changeReplacedSessions(prefs, (all) => all['def'] = '@you:x'),
    ]);
    expect(readReplacedSessions(prefs), {'abc': '@me:x', 'def': '@you:x'});
    await forgetAllAccounts(prefs);
    expect(readReplacedSessions(prefs), isEmpty);
  });

  group('generateStorageKey', () {
    test('produces filename-safe, non-empty, distinct keys', () {
      final keys = {for (var i = 0; i < 200; i++) generateStorageKey()};

      expect(keys.length, greaterThan(190), reason: 'keys should not collide');
      for (final key in keys) {
        expect(key, isNotEmpty);
        expect(key, matches(RegExp(r'^[0-9a-z]+$')));
      }
    });
  });
}
