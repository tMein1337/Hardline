// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/accounts/account_actions.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/encryption/encryption_status.dart';
import 'package:hardline/features/settings/settings_screen.dart';
import 'package:hardline/features/settings/sync/settings_sync.dart';
import 'package:hardline/features/settings/sync/settings_sync_ui.dart';
import 'package:hardline/features/settings/sync/sync_items.dart';
import 'package:hardline/features/settings/sync/sync_store.dart';
import 'package:hardline/features/settings/widgets/settings_layout.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSync extends SettingsSync {
  _FakeSync(this.initial, {this.different = false});

  final SettingsSyncState initial;
  final bool different;
  final calls = <String>[];

  @override
  SettingsSyncState build() => initial;

  @override
  Future<bool> differs({bool lead = false, SyncGroup? group}) async =>
      different;

  @override
  Future<int?> turnOn({
    required bool useCopy,
    bool lead = false,
    bool asked = false,
  }) async {
    calls.add('on $useCopy${lead ? ' lead' : ''}');
    if (onFails case final error?) throw error;
    state = SettingsSyncState(
      verified: true,
      ready: true,
      on: true,
      groups: {
        for (final group in SyncGroup.values)
          if (group.onByDefault) group,
      },
      changedAt: DateTime(2026, 12, 1, 14, 2),
      changedBy: 'Hardline (NixOS)',
      problem: problemAfter,
    );
    return different || lead ? 1 : null;
  }

  SyncJoin joining = (here: {}, there: {}, added: {}, taken: {});

  @override
  SyncJoin joins(Set<SyncGroup> groups) => joining;

  bool own = false;
  bool same = false;

  @override
  Set<SyncGroup> replaces(Set<SyncGroup> groups) => same ? const {} : groups;

  @override
  bool replacesOwn(Set<SyncGroup> groups) => own;

  bool arrives = true;
  Completer<bool>? flushes;

  @override
  Future<bool> flush({SyncGroup? group}) async =>
      await flushes?.future ?? arrives;

  @override
  Future<void> turnOff() async {
    calls.add('off');
    state = const SettingsSyncState(verified: true, ready: true);
  }

  Object? undoFails;
  Object? onFails;
  SyncProblem? problemAfter;

  @override
  int session = 1;

  @override
  Future<bool> undo(int id) async {
    calls.add('undo');
    if (undoFails case final error?) throw error;
    return id == 1;
  }

  @override
  Future<int?> setGroup(SyncGroup group, bool on, {bool useCopy = true}) async {
    calls.add('${group.name} $on $useCopy');
    return different ? 1 : null;
  }

  @override
  Future<void> deleteCopy() async {
    calls.add('delete');
    await deletes?.future;
  }

  Completer<void>? deletes;
}

const _unverified = EncryptionStatus(
  available: true,
  crossSigningEnabled: true,
  secretsCached: false,
  ownDeviceSigned: false,
  keyBackupEnabled: true,
  hasRecoveryKey: true,
);

void main() {
  Future<void> show(
    WidgetTester tester,
    _FakeSync sync, {
    Widget? child,
    EncryptionStatus status = const EncryptionStatus.unavailable(),
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          settingsSyncProvider.overrideWith(() => sync),
          encryptionStatusProvider.overrideWith((_) async => status),
        ],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: SingleChildScrollView(
              child: child ?? const SettingsSyncSection(),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('an unverified session offers to verify, not to sync', (
    tester,
  ) async {
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      status: _unverified,
    );
    await tester.pump();
    expect(find.byKey(const Key('settings_sync_verify')), findsOneWidget);
    expect(find.byKey(const Key('settings_sync')), findsNothing);
  });

  testWidgets('switches on without a question when nothing differs', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true),
    );
    await show(tester, sync);
    // What to sync can be chosen before.
    await tester.tap(find.byKey(const Key('settings_sync_what')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_appearance')));
    expect(sync.calls, ['appearance true true']);
    sync.calls.clear();

    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(sync.calls, ['on true']);
    expect(find.textContaining('Hardline (NixOS)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings_sync_hotkeys')));
    expect(sync.calls.last, 'hotkeys true true');

    await tester.tap(find.byKey(const Key('settings_sync_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_delete_confirm')));
    await tester.pumpAndSettle();
    expect(sync.calls.last, 'delete');
    expect(find.textContaining('Synced copy deleted.'), findsOneWidget);
  });

  testWidgets('says that sync is off when the copy was only partly deleted', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true, hasCopy: true),
    )..deletes = Completer();
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_delete_confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Deleting…'), findsOneWidget);
    // Not a second time meanwhile.
    await tester.tap(find.byKey(const Key('settings_sync_delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_sync_delete_confirm')), findsNothing);
    sync.deletes!.completeError(const SyncCopyLeft('offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sync is off on all'), findsOneWidget);
  });

  testWidgets('asks whose settings to keep when they differ', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
    expect(find.text("Use this computer's"), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_sync_ask_cancel')));
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_ask_no')));
    await tester.pumpAndSettle();
    expect(sync.calls, ['on false']);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(sync.calls.last, 'undo');
  });

  testWidgets('a second account can be made the one to follow', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        groups: {SyncGroup.people},
        peopleOnly: true,
        leader: '@a:example.org',
        leaderGroups: {SyncGroup.appearance},
      ),
    );
    await show(tester, sync);
    expect(find.textContaining('@a:example.org'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_sync_lead')));
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
    expect(
      find.textContaining(
        'No longer synced through @a:example.org here: Appearance.',
      ),
      findsOne,
    );
    await tester.tap(find.byKey(const Key('settings_sync_lead_confirm')));
    await tester.pumpAndSettle();
    expect(sync.calls, ['on true lead']);
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('a second account without its part is not told that nothing is '
      'selected', (tester) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(
          verified: true,
          ready: true,
          on: true,
          groups: {SyncGroup.appearance, SyncGroup.chat},
          peopleOnly: true,
          leader: '@a:example.org',
          leaderGroups: {SyncGroup.appearance},
        ),
      ),
    );
    expect(find.text('Nothing is selected below.'), findsNothing);
    expect(
      find.text('"Pinned chats and people" is off below.'),
      findsOneWidget,
    );
  });

  testWidgets('an unverified account is told what another one syncs here', (
    tester,
  ) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(
          ready: true,
          leader: '@a:example.org',
          leaderGroups: {SyncGroup.appearance},
        ),
      ),
      status: _unverified,
    );
    await tester.pump();
    expect(find.byKey(const Key('settings_sync_verify')), findsOneWidget);
    expect(
      find.textContaining('Synced through @a:example.org'),
      findsOneWidget,
    );
  });

  testWidgets('a copy left behind can be deleted with sync off', (
    tester,
  ) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(verified: true, ready: true, hasCopy: true),
      ),
    );
    expect(find.byKey(const Key('settings_sync_delete')), findsOneWidget);
  });

  testWidgets('the question after signing in: both answers', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true, ask: true),
      different: true,
    );
    await show(
      tester,
      sync,
      child: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => askAboutSyncedSettings(context, ref),
          child: const Text('ask'),
        ),
      ),
    );
    await tester.tap(find.text('ask'));
    await tester.pumpAndSettle();
    expect(find.textContaining('From then on'), findsOneWidget);
    // The computer just woke up. It is not asked again, but tried again.
    sync.onFails = const SyncNotReady();
    await tester.tap(find.byKey(const Key('settings_sync_ask_yes')));
    await tester.pumpAndSettle();
    expect(find.textContaining('still waiting'), findsOneWidget);
    sync
      ..onFails = null
      ..calls.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(sync.calls, ['on true']);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(sync.calls.last, 'undo');

    await tester.tap(find.text('ask'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not on this computer'));
    await tester.pumpAndSettle();
    expect(sync.calls.last, 'off');

    // Switched on after all, it asks whose settings to keep.
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(sync.calls.last, 'off');
    await tester.tap(find.text("Use this computer's"));
    await tester.pumpAndSettle();
    expect(sync.calls.last, 'on false');
  });

  testWidgets('waits for the homeserver before it can be switched on', (
    tester,
  ) async {
    final sync = _FakeSync(const SettingsSyncState(verified: true));
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
    expect(find.text('Waiting for your homeserver.'), findsOneWidget);
  });

  testWidgets('one group asks too, and names what is replaced', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true, on: true),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync_what')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_hotkeys')));
    await tester.pumpAndSettle();
    expect(find.textContaining('they replace: Hotkeys.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_sync_ask_no')));
    await tester.pumpAndSettle();
    expect(sync.calls, ['hotkeys true false']);

    // The next change takes the offer to undo this one away.
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('an undo that failed can be tried again', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true),
      different: true,
    )..undoFails = Exception('offline');
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_ask_yes')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    sync.undoFails = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(sync.calls, ['on true', 'undo', 'undo']);
  });

  testWidgets('a second account is told that only its part is replaced', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.appearance, SyncGroup.people},
        copies: {SyncGroup.appearance, SyncGroup.people},
        leader: '@a:example.org',
      ),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('they replace: Pinned chats and people.'),
      findsOneWidget,
    );
  });

  testWidgets('sync that lost its key offers to verify', (tester) async {
    await show(
      tester,
      _FakeSync(const SettingsSyncState(ready: true, on: true)),
      status: _unverified,
    );
    await tester.pump();
    expect(find.byKey(const Key('settings_sync_verify')), findsOneWidget);
    expect(find.byKey(const Key('settings_sync')), findsOneWidget);

    // Nobody could be asked whose settings to keep.
    await tester.tap(find.byKey(const Key('settings_sync_what')));
    await tester.pumpAndSettle();
    final hotkeys = tester.widget<SettingsSwitchTile>(
      find.byKey(const Key('settings_sync_hotkeys')),
    );
    expect(hotkeys.onChanged, isNull);
  });

  testWidgets('without the key the copy and the way back stay in reach', (
    tester,
  ) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(
          hasCopy: true,
          undo: (id: 1, group: null, off: false, elsewhere: false, back: false),
        ),
      ),
      status: _unverified,
    );
    await tester.pump();
    expect(find.byKey(const Key('settings_sync')), findsNothing);
    expect(find.byKey(const Key('settings_sync_verify')), findsOneWidget);
    expect(find.byKey(const Key('settings_sync_undo')), findsOneWidget);
    expect(find.byKey(const Key('settings_sync_delete')), findsOneWidget);
  });

  testWidgets('names what the session lacks', (tester) async {
    for (final (setUp, signed, action) in [
      (false, false, 'Set up encryption'),
      (true, true, 'Use recovery key'),
      (true, false, 'Verify'),
    ]) {
      await show(
        tester,
        _FakeSync(const SettingsSyncState()),
        status: EncryptionStatus(
          available: true,
          crossSigningEnabled: setUp,
          secretsCached: false,
          ownDeviceSigned: signed,
          keyBackupEnabled: false,
          hasRecoveryKey: setUp,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(action), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the question names only what goes, or is combined', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.chat},
        copies: {SyncGroup.chat, SyncGroup.appearance},
      ),
      different: true,
    );
    sync.joining = (
      here: {'preview_templates_v1/disabled'},
      there: {},
      added: {'theme_library_v1/entries'},
      taken: {},
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('templates you switched off'), findsOneWidget);
    expect(find.textContaining('chat backgrounds'), findsNothing);
    expect(find.textContaining('your own themes'), findsOneWidget);
    expect(find.textContaining('are removed there'), findsNothing);
  });

  testWidgets('an offer does nothing to another account', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_ask_yes')));
    await tester.pumpAndSettle();
    sync.session++;
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(sync.calls, ['on true']);
    expect(find.text('Another account is open now.'), findsOneWidget);
  });

  testWidgets('undo stays in the settings after the message is gone', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        undo: (id: 1, group: null, off: true, elsewhere: true, back: false),
      ),
    );
    await show(tester, sync);
    expect(
      find.textContaining(
        'turns sync off here. Your other computers go back too.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('settings_sync_undo')));
    await tester.pumpAndSettle();
    expect(sync.calls, ['undo']);
    expect(
      find.text(
        'The settings from before are back. Settings sync is off here.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('says what the homeserver made of it, not what it should', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.appearance, SyncGroup.people},
        copies: {SyncGroup.appearance, SyncGroup.people},
      ),
      different: true,
    )..problemAfter = SyncProblem.refused;
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('replace: Appearance, Pinned chats and people.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('settings_sync_ask_no')));
    await tester.pumpAndSettle();
    expect(find.textContaining('will follow this one'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('notice')),
        matching: find.text('Your homeserver did not accept the settings.'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a browser says what signing out does to the settings', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, ready: true, on: true),
    )..browser = true;
    await show(
      tester,
      sync,
      child: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () async {
            await const StoredSync(
              on: true,
              taken: {SyncGroup.chat},
            ).save(ref.read(prefsProvider), '@a:o');
            if (!context.mounted) return;
            await askSignOut(context, ref, userId: '@a:o');
          },
          child: const Text('out'),
        ),
      ),
    );
    await tester.tap(find.text('out'));
    await tester.pumpAndSettle();
    expect(find.textContaining('from before sync'), findsOneWidget);
    expect(find.textContaining('are lost'), findsOneWidget);
  });

  testWidgets('without encryption nobody is sent to verify', (tester) async {
    await show(tester, _FakeSync(const SettingsSyncState()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_sync_verify')), findsNothing);
    expect(find.textContaining('Encryption is unavailable'), findsOneWidget);
  });

  testWidgets('tells what is replaced from what is only added', (tester) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(
          verified: true,
          ready: true,
          groups: {SyncGroup.appearance, SyncGroup.privacy},
          copies: {SyncGroup.appearance},
        ),
        different: true,
      ),
    );
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('replace: Appearance.'), findsOneWidget);
    expect(
      find.textContaining('taken from this computer: Privacy.'),
      findsOneWidget,
    );
  });

  testWidgets('signing out waits for the last changes, and asks if they fail', (
    tester,
  ) async {
    SignOutChoice? choice;
    final sent = Completer<bool>();
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              choice = await confirmSignOut(context, send: () => sent.future),
          child: const Text('out'),
        ),
      ),
    );
    await tester.tap(find.text('out'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign_out_confirm')));
    await tester.pump();
    expect(find.textContaining('Saving to your homeserver'), findsOneWidget);
    sent.complete(false);
    await tester.pumpAndSettle();
    expect(choice, isNull);
    expect(find.textContaining('will not get them'), findsOneWidget);
    await tester.tap(find.text('Log out anyway'));
    await tester.pumpAndSettle();
    expect(choice, isNotNull);
  });

  testWidgets('signing out goes on when the changes cannot even be sent', (
    tester,
  ) async {
    SignOutChoice? choice;
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () async => choice = await confirmSignOut(
            context,
            send: () async => throw StateError('no session'),
          ),
          child: const Text('out'),
        ),
      ),
    );
    await tester.tap(find.text('out'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign_out_confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out anyway'));
    await tester.pumpAndSettle();
    expect(choice, isNotNull);
  });

  testWidgets('says why, even when what asked is gone', (tester) async {
    final there = ValueNotifier(true);
    addTearDown(there.dispose);
    final sync = _FakeSync(
      const SettingsSyncState(verified: true, problem: SyncProblem.outdated),
    )..flushes = Completer();
    await show(
      tester,
      sync,
      child: ValueListenableBuilder(
        valueListenable: there,
        builder: (context, here, _) => !here
            ? const SizedBox()
            : Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () =>
                      askSignOut(context, ref, userId: '@a:example.org'),
                  child: const Text('out'),
                ),
              ),
      ),
    );
    await const StoredSync(
      on: true,
    ).save(await SharedPreferences.getInstance(), '@a:example.org');
    await tester.tap(find.text('out'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign_out_confirm')));
    there.value = false;
    await tester.pump();
    sync.flushes!.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('Log out anyway'), findsOneWidget);
    expect(find.textContaining('need a newer Hardline'), findsOneWidget);
  });

  testWidgets('leaving an account the browser forgets waits, then asks', (
    tester,
  ) async {
    late Completer<bool> sent;
    final answers = <bool>[];
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            sent = Completer();
            answers.add(await sendBeforeLeaving(context, () => sent.future));
          },
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saving to your homeserver'), findsOneWidget);
    expect(find.textContaining('logs you out of it here'), findsOneWidget);
    sent.complete(true);
    await tester.pumpAndSettle();
    // Not by itself: somebody may still be reading.
    expect(answers, isEmpty);
    await tester.tap(find.byKey(const Key('leave_unsent')));
    await tester.pumpAndSettle();
    expect(answers, [true]);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('go'));
    sent.complete(false);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('and would be lost'), findsOneWidget);
    await tester.tap(find.byKey(const Key('leave_unsent')));
    await tester.pumpAndSettle();
    expect(answers, [true, true]);
  });

  testWidgets('leaving settings that go with the account is asked about', (
    tester,
  ) async {
    late Completer<bool> sent;
    final answers = <bool>[];
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            sent = Completer();
            answers.add(
              await sendBeforeLeaving(context, () => sent.future, resets: true),
            );
          },
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    sent.complete(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('from before sync'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(answers, [true]);

    // Cancelled just before it arrives: only the dialog goes.
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    sent.complete(true);
    await tester.pumpAndSettle();
    expect(answers, [true, false]);
    expect(find.text('go'), findsOneWidget);
  });

  testWidgets('says why sync did not go on', (tester) async {
    final sync = _FakeSync(const SettingsSyncState(verified: true, ready: true))
      ..onFails = Exception('disk full');
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('disk full'), findsOneWidget);
  });

  testWidgets('a running undo cannot be pressed again', (tester) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(
          verified: true,
          ready: true,
          on: true,
          undo: (id: 1, group: null, off: false, elsewhere: true, back: false),
          undoing: true,
        ),
      ),
    );
    final button = tester.widget<OutlinedButton>(
      find.byKey(const Key('settings_sync_undo')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('switching off says when changes have not arrived', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        groups: {SyncGroup.chat},
      ),
    )..arrives = false;
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('will not get them'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);

    await tester.tap(find.byKey(const Key('settings_sync_what')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_chat')));
    await tester.pumpAndSettle();
    expect(find.text('Stop syncing "Chat and notifications"?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_sync_off_anyway')));
    await tester.pumpAndSettle();
    expect(sync.calls, ['chat false true']);
  });

  testWidgets('says what does not follow the other account', (tester) async {
    Future<void> showGroups(Set<SyncGroup> groups) async {
      await tester.pumpWidget(const SizedBox());
      await show(
        tester,
        _FakeSync(
          SettingsSyncState(
            verified: true,
            ready: true,
            leader: '@a:example.org',
            leaderGroups: groups,
          ),
        ),
      );
    }

    await showGroups({SyncGroup.calls});
    expect(find.textContaining('push-to-talk stay here'), findsOneWidget);
    await showGroups({});
    expect(find.textContaining('does not sync the settings'), findsOneWidget);
    expect(find.textContaining('Synced through'), findsNothing);
  });

  testWidgets('where sync was on, the question has all three answers', (
    tester,
  ) async {
    Future<_FakeSync> answer(String button) async {
      await tester.pumpWidget(const SizedBox());
      final sync = _FakeSync(
        const SettingsSyncState(
          verified: true,
          ready: true,
          groups: {SyncGroup.chat},
          copies: {SyncGroup.chat},
          newKeys: true,
          again: true,
        ),
      );
      await show(
        tester,
        sync,
        child: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => askAboutSyncedSettings(context, ref),
            child: const Text('go'),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.textContaining('keys were renewed'), findsOneWidget);
      await tester.tap(find.byKey(Key('settings_sync_ask_$button')));
      await tester.pumpAndSettle();
      return sync;
    }

    expect((await answer('cancel')).calls, ['off']);
    expect((await answer('no')).calls, ['on false']);
    expect((await answer('yes')).calls, ['on true']);
  });

  testWidgets('with something chosen here, the question after signing in lets '
      'it win', (tester) async {
    for (final own in [false, true]) {
      await tester.pumpWidget(const SizedBox());
      final sync = _FakeSync(
        const SettingsSyncState(
          verified: true,
          ready: true,
          ask: true,
          groups: {SyncGroup.people},
          copies: {SyncGroup.people},
        ),
      )..own = own;
      await show(
        tester,
        sync,
        child: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => askAboutSyncedSettings(context, ref),
            child: const Text('go'),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Not on this computer'), findsOneWidget);
      expect(
        find.text("Use this computer's"),
        own ? findsOneWidget : findsNothing,
      );
      expect(find.text('Later'), own ? findsNothing : findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_sync_ask_no')));
      await tester.pumpAndSettle();
      expect(sync.calls, [own ? 'on false' : 'off']);
    }
  });

  testWidgets('does not say that equal settings are replaced', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        ask: true,
        groups: {SyncGroup.chat},
        copies: {SyncGroup.chat},
      ),
    )..same = true;
    await show(
      tester,
      sync,
      child: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => askAboutSyncedSettings(context, ref),
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the same as on this computer'), findsOne);
    expect(find.textContaining('they replace'), findsNothing);
    expect(find.textContaining('undo'), findsNothing);
  });

  testWidgets('an undo that still has to be sent says so', (tester) async {
    await show(
      tester,
      _FakeSync(
        const SettingsSyncState(
          verified: true,
          ready: true,
          undo: (id: 1, group: null, off: true, elsewhere: true, back: true),
        ),
      ),
    );
    expect(find.textContaining('not yet on your other'), findsOneWidget);
    expect(find.textContaining('Undo brings'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('deleting something synced says that it goes everywhere', (
    tester,
  ) async {
    for (final on in [true, false]) {
      await tester.pumpWidget(const SizedBox());
      bool? deletes;
      await show(
        tester,
        _FakeSync(
          SettingsSyncState(
            verified: true,
            ready: true,
            on: on,
            groups: const {SyncGroup.chat},
          ),
        ),
        child: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async => deletes = await confirmDeletedElsewhere(
              context,
              ref,
              SyncGroup.chat,
              'Mine',
            ),
            child: const Text('go'),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      if (on) {
        expect(find.text('Delete "Mine"?'), findsOneWidget);
        expect(deletes, isNull);
        await tester.tap(
          find.byKey(const Key('settings_sync_delete_elsewhere')),
        );
        await tester.pumpAndSettle();
      }
      expect(deletes, isTrue);
    }
  });

  test('names only the groups asked for', () {
    const sync = SettingsSyncState(
      on: true,
      groups: {SyncGroup.chat, SyncGroup.people},
    );
    expect(syncedGroupLabels(sync), contains('Pinned'));
    expect(
      syncedGroupLabels(sync, only: (group) => group != SyncGroup.people),
      isNot(contains('Pinned')),
    );
  });

  testWidgets('says when nothing is selected', (tester) async {
    await show(
      tester,
      _FakeSync(
        SettingsSyncState(
          verified: true,
          ready: true,
          on: true,
          changedAt: DateTime(2026),
        ),
      ),
    );
    expect(find.text('Nothing is selected below.'), findsOneWidget);
    expect(find.textContaining('Up to date'), findsNothing);
  });

  testWidgets('a browser says that off does not keep the settings', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        resetGroups: {SyncGroup.chat},
        groups: {SyncGroup.chat},
      ),
    );
    await show(tester, sync);
    // The same for one group.
    await tester.tap(find.byKey(const Key('settings_sync_what')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_chat')));
    await tester.pumpAndSettle();
    expect(find.textContaining('when you log out'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('when you log out'), findsOneWidget);
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(sync.calls, ['off']);
  });

  testWidgets('stays on when the settings close before one can be asked', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        groups: {SyncGroup.chat},
      ),
    )..flushes = Completer();
    final page = ValueNotifier(true);
    addTearDown(page.dispose);
    await show(
      tester,
      sync,
      child: ValueListenableBuilder(
        valueListenable: page,
        builder: (_, open, _) =>
            open ? const SettingsSyncSection() : const SizedBox(),
      ),
    );
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pump();
    page.value = false;
    await tester.pump();
    sync.flushes!.complete(false);
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
    expect(find.textContaining('Nothing was changed'), findsOneWidget);
  });

  testWidgets('says who syncs less without this account', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        leadsOthers: true,
        groups: {SyncGroup.chat},
      ),
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('other accounts here'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);
  });

  testWidgets('a dialog over the one that sends does not go instead', (
    tester,
  ) async {
    final sent = Completer<bool>();
    late BuildContext here;
    final answers = <bool>[];
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      child: Builder(
        builder: (context) {
          here = context;
          return const SizedBox();
        },
      ),
    );
    unawaited(sendBeforeLeaving(here, () => sent.future).then(answers.add));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(context: here, builder: (_) => const Text('over')),
    );
    await tester.pumpAndSettle();
    sent.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('over'), findsOneWidget);
    Navigator.of(here, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('without the recovery key there is another way', (tester) async {
    await show(
      tester,
      _FakeSync(const SettingsSyncState(ready: true)),
      status: const EncryptionStatus(
        available: true,
        crossSigningEnabled: true,
        secretsCached: false,
        ownDeviceSigned: true,
        keyBackupEnabled: true,
        hasRecoveryKey: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_sync_lost_key')), findsOneWidget);
  });

  testWidgets('promises nothing about a copy only a newer one can read', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.hotkeys},
        copies: {SyncGroup.hotkeys},
        newer: {SyncGroup.hotkeys},
      ),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(find.textContaining('newer Hardline'), findsOneWidget);
    expect(find.textContaining('replace'), findsNothing);
    expect(find.textContaining('undo'), findsNothing);
    expect(find.byKey(const Key('settings_sync_ask_no')), findsNothing);
  });

  testWidgets('says what each answer does to a copy of a newer one', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.chat, SyncGroup.calls},
        copies: {SyncGroup.chat, SyncGroup.calls},
        newer: {SyncGroup.chat},
      ),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('once this Hardline is updated: Chat'),
      findsOneWidget,
    );
  });

  testWidgets('says that hotkeys bring push-to-talk along', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.hotkeys},
        copies: {SyncGroup.hotkeys},
      ),
      different: true,
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('waits for a key or always sends'),
      findsOneWidget,
    );
  });

  testWidgets('the question fits a phone, and says what goes on both sides', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final all = SyncGroup.values.toSet();
    final sync = _FakeSync(
      SettingsSyncState(
        verified: true,
        ready: true,
        groups: all,
        copies: all,
        otherAccounts: true,
      ),
      different: true,
    );
    sync.joining = (
      here: {'voice_prefs_v1/users', 'security_prefs_v1/trustedSites'},
      there: {'pinned_dms_v1/entries'},
      added: {'theme_library_v1/entries'},
      taken: {'link_previews_v1/groups'},
    );
    await show(tester, sync);
    await tester.ensureVisible(find.byKey(const Key('settings_sync')));
    await tester.tap(find.byKey(const Key('settings_sync')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('are removed there'), findsOneWidget);
    expect(find.textContaining('other accounts here use them'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
  });

  testWidgets('settings that could not be kept are asked about', (
    tester,
  ) async {
    late BuildContext here;
    await show(
      tester,
      _FakeSync(const SettingsSyncState()),
      child: Builder(
        builder: (context) {
          here = context;
          return const SizedBox();
        },
      ),
    );
    final tries = <bool>[];
    unawaited(
      signOutKeeping(
        here,
        account: 'Me',
        keep: true,
        inCall: true,
        signOut: ({required keepSettings}) async {
          tries.add(keepSettings);
          return keepSettings
              ? SignOutResult.settingsNotKept
              : SignOutResult.done;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Your call has ended.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sign_out_again')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign_out_without')));
    await tester.pumpAndSettle();
    expect(tries, [true, true, false]);
    expect(find.byType(AlertDialog), findsNothing);

    // Trying again is no use once the session is over.
    unawaited(
      signOutKeeping(
        here,
        account: 'Me',
        keep: true,
        signOut: ({required keepSettings}) async =>
            keepSettings ? SignOutResult.sessionOver : SignOutResult.done,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('was ended elsewhere'), findsOneWidget);
    expect(find.byKey(const Key('sign_out_again')), findsNothing);
    await tester.tap(find.byKey(const Key('sign_out_without')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('going back from the question is no answer', (tester) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        groups: {SyncGroup.chat},
        copies: {SyncGroup.chat},
        again: true,
      ),
    );
    late NavigatorState navigator;
    await show(
      tester,
      sync,
      child: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () {
            navigator = Navigator.of(context);
            unawaited(askAboutSyncedSettings(context, ref));
          },
          child: const Text('go'),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await navigator.maybePop();
    await tester.pumpAndSettle();
    expect(sync.calls, isEmpty);

    // And without anything to undo it still says that it worked.
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_sync_ask_yes')));
    await tester.pumpAndSettle();
    expect(find.text('Synced settings in use.'), findsOneWidget);
  });

  testWidgets('what to sync can be chosen before taking the lead', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SettingsSyncState(
        verified: true,
        ready: true,
        on: true,
        peopleOnly: true,
        leader: 'Me',
        groups: {SyncGroup.privacy, SyncGroup.people},
        copies: {SyncGroup.privacy},
      ),
    );
    await show(tester, sync);
    await tester.tap(find.byKey(const Key('settings_sync_what')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Counts once'), findsWidgets);
    await tester.tap(find.byKey(const Key('settings_sync_privacy')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(sync.calls, hasLength(1));
  });
}
