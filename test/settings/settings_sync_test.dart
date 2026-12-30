// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/storage/counting_prefs.dart';
import 'package:hardline/core/storage/reload_prefs.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/core/providers/login_state_provider.dart';
import 'package:hardline/features/accounts/account_registry.dart';
import 'package:hardline/features/activity/activity_prefs_controller.dart';
import 'package:hardline/features/accounts/account_entry.dart';
import 'package:hardline/features/accounts/account_settings_store.dart';
import 'package:hardline/features/chat/chat_prefs.dart';
import 'package:hardline/features/chat/link_previews/builtin_templates.dart';
import 'package:hardline/features/chat/link_previews/link_preview_prefs.dart';
import 'package:hardline/features/chat/link_previews/site_groups.dart';
import 'package:hardline/features/settings/sync/settings_sync.dart';
import 'package:hardline/features/settings/sync/sync_items.dart';
import 'package:hardline/features/settings/sync/sync_merge.dart';
import 'package:hardline/features/settings/sync/sync_store.dart';
import 'package:hardline/features/settings/transfer/settings_file.dart';
import 'package:hardline/features/shell/floating/shell_prefs.dart';
import 'package:hardline/features/voice/call_controller_provider.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/voice_prefs_controller.dart';
import 'package:hardline/theme/theme_entry.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/fake_matrix.dart';

const _me = '@me:example.org';
const _work = '@work:example.org';

/// Gives each computer in a test its own preference store: the code under
/// test runs in the computer's zone, its timers included.
class _StorePerComputer extends SharedPreferencesStorePlatform {
  SharedPreferencesStorePlatform get _here =>
      Zone.current[#store] as SharedPreferencesStorePlatform;

  @override
  Future<bool> clear() => _here.clear();
  @override
  Future<Map<String, Object>> getAll() async {
    final all = await _here.getAll();
    await onRead?.call();
    return all;
  }

  /// Runs between reading the file and handing out what is in it.
  static Future<void> Function()? onRead;

  @override
  Future<bool> remove(String key) => _here.remove(key);
  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _here.setValue(valueType, key, value);
}

/// One account's data on its homeserver, shared by its computers.
class _Server {
  final data = <String, Map<String, Object?>>{};
  int writes = 0;
  Object? refuse;
  Completer<void>? slow;

  /// The type of account data it does not take, if any.
  String? refuseType;
}

class _Client extends FakeMatrixClient {
  _Client(this.server, {super.me = _me});

  static int _count = 0;

  @override
  final String deviceID = 'DEVICE${_count++}';

  final _Server server;
  bool started = true;

  @override
  String? get prevBatch => started ? 's1' : null;

  @override
  Future<void> setAccountData(
    String userId,
    String type,
    Map<String, Object?> body,
  ) async {
    await Future<void>.delayed(Duration.zero);
    await server.slow?.future;
    if (server.refuse case final error?) throw error;
    if (server.refuseType == type) {
      throw MatrixException.fromJson({'errcode': 'M_TOO_LARGE', 'error': ''});
    }
    server.writes++;
    server.data[type] = jsonDecode(jsonEncode(body)) as Map<String, Object?>;
  }

  @override
  Future<Map<String, Object?>> getAccountData(
    String userId,
    String type,
  ) async => server.data[type]!;

  /// What the homeserver has comes down.
  void syncDown() {
    for (final MapEntry(:key, :value) in server.data.entries) {
      accountData[key] = BasicEvent(type: key, content: value);
    }
  }
}

class _FakeCall extends Fake implements LiveKitCallController {
  @override
  bool isInCall = true;
  @override
  bool micMuted = false;

  @override
  Future<void> applySelfMute(bool muted) async => micMuted = muted;
}

class _Computer {
  _Computer._(this._zone, this.client, this.prefs, this.container);

  static Future<_Computer> start(
    _Server server, {
    Map<String, Object> settings = const {},
    String me = _me,
    bool verified = true,
    int key = 7,
    Zone? sharing,
    SharedPreferences? sharedPrefs,
    bool synced = true,
    bool Function()? hasKey,
    LiveKitCallController? call,
  }) {
    final zone =
        sharing ??
        Zone.current.fork(
          zoneValues: {
            #store: InMemorySharedPreferencesStore.withData({
              for (final e in settings.entries) 'flutter.${e.key}': e.value,
            }),
          },
        );
    return zone.run(() async {
      final SharedPreferences prefs;
      if (sharedPrefs == null) {
        SharedPreferences.resetStatic();
        prefs = await SharedPreferences.getInstance();
      } else {
        prefs = sharedPrefs;
      }
      final client = _Client(server, me: me)..syncDown();
      if (synced) client.synced();
      final container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
          isLoggedInProvider.overrideWithValue(true),
          if (call != null) callControllerProvider.overrideWithValue(call),
          settingsSyncKeyProvider.overrideWithValue(
            (_) async => hasKey?.call() ?? verified
                ? SyncKey('key$key', Uint8List(32)..fillRange(0, 32, key))
                : null,
          ),
        ],
      );
      final computer = _Computer._(zone, client, prefs, container);
      container.listen(settingsSyncProvider, (_, _) {});
      await computer.sync.refresh();
      return computer;
    });
  }

  final Zone _zone;
  final _Client client;
  final SharedPreferences prefs;
  final ProviderContainer container;

  SettingsSync get sync => container.read(settingsSyncProvider.notifier);
  SettingsSyncState get state => container.read(settingsSyncProvider);

  /// Runs [work], and waits for what it sends.
  Future<T> run<T>(Future<T> Function() work) => _zone.run(() async {
    try {
      return await work();
    } finally {
      await sync.sent;
    }
  });

  Future<void> turnOn({required bool useCopy}) =>
      run(() => sync.turnOn(useCopy: useCopy));

  Future<bool> undo() => run(() => sync.undo(state.undo!.id));

  /// Fetches from the homeserver and compares, as after a sync.
  Future<void> update() => run(() async {
    client.syncDown();
    await sync.refresh();
  });

  Future<void> chat(ChatPrefsState Function(ChatPrefsState) change) => run(
    () => prefs
        .setString(
          'chat_prefs_v1',
          jsonEncode(change(container.read(chatPrefsProvider)).toJson()),
        )
        .then((_) => container.invalidate(chatPrefsProvider)),
  );

  ChatPrefsState get chatPrefs =>
      _zone.run(() => container.read(chatPrefsProvider));

  void stop() => container.dispose();
}

void main() {
  late _Server server;
  final running = <_Computer>[];

  Future<_Computer> computer({
    Map<String, Object> settings = const {},
    String me = _me,
    bool verified = true,
    int key = 7,
    _Computer? sharing,
    bool synced = true,
    bool Function()? hasKey,
    LiveKitCallController? call,
  }) async {
    final c = await _Computer.start(
      server,
      settings: settings,
      me: me,
      verified: verified,
      key: key,
      sharing: sharing?._zone,
      sharedPrefs: sharing?.prefs,
      synced: synced,
      hasKey: hasKey,
      call: call,
    );
    running.add(c);
    return c;
  }

  setUp(() {
    SharedPreferencesStorePlatform.instance = CountingPrefsStore(
      _StorePerComputer(),
    );
    server = _Server();
  });
  tearDown(() {
    for (final c in running) {
      c.stop();
    }
    running.clear();
  });

  test('is off, and sends nothing, until it is switched on', () async {
    final a = await computer(settings: {'chat_prefs_v1': '{"notify":false}'});
    expect(a.state.on, isFalse);
    expect(a.state.verified, isTrue);
    expect(a.state.ask, isFalse);
    expect(server.writes, 0);
  });

  test('a second computer is asked, then takes the settings over', () async {
    final a = await computer(
      settings: {
        'chat_prefs_v1': '{"notify":false}',
        'emoji_skin_tone_v1': 3,
        'pinned_dms_v1:$_me': ['!dm:example.org'],
        'voice_prefs_v1:$_me':
            '{"micGainDb":9.0,"callSounds":false,'
            '"users":{"@a/b:example.org":{"muted":true,"devices":{}}}}',
      },
    );
    await a.turnOn(useCopy: true);
    expect(a.state.on, isTrue);

    final b = await computer(
      settings: {'chat_prefs_v1': '{"spellCheck":false}'},
    );
    expect(b.state.ask, isTrue);
    expect(b.chatPrefs.notify, isTrue, reason: 'nothing before the answer');

    await b.turnOn(useCopy: true);
    expect(b.state.ask, isFalse);
    expect(b.chatPrefs.notify, isFalse);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 3);
    expect(b.prefs.getStringList('pinned_dms_v1:$_me'), ['!dm:example.org']);
    final voice = b._zone.run(() => b.container.read(voicePrefsProvider));
    expect(voice.callSounds, isFalse);
    expect(voice.users['@a/b:example.org']?.locallyMuted, isTrue);
    expect(voice.micGainDb, 0, reason: "the other computer's microphone");
  });

  test('changes go both ways, and settle', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);

    await a.chat((p) => p.copyWith(notify: false));
    await a.update();
    await b.chat((p) => p.copyWith(use24HourClock: false));
    await b.update();
    await a.update();

    for (final c in [a, b]) {
      expect(c.chatPrefs.notify, isFalse);
      expect(c.chatPrefs.use24HourClock, isFalse);
    }
    final writes = server.writes;
    await b.update();
    await a.update();
    expect(server.writes, writes, reason: 'nothing left to say');
  });

  test('a write that was overwritten by another is written again', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);

    // Neither sees the other's before writing its own.
    await a.chat((p) => p.copyWith(notify: false));
    await a.run(a.sync.refresh);
    await b.chat((p) => p.copyWith(showDeleted: false));
    await b.run(b.sync.refresh);

    await a.update();
    await b.update();
    expect(a.chatPrefs.showDeleted, isFalse);
    expect(b.chatPrefs.notify, isFalse);
  });

  test('a removed entry is removed on the other computer', () async {
    final a = await computer(
      settings: {'security_prefs_v1': '{"trustedSites":{"a.org":1,"b.org":2}}'},
    );
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);

    await b.run(
      () => b.prefs.setString(
        'security_prefs_v1',
        '{"trustedSites":{"a.org":1}}',
      ),
    );
    await b.update();
    await a.update();
    final json = jsonDecode(a.prefs.getString('security_prefs_v1')!) as Map;
    expect(json['trustedSites'], {'a.org': 1});
  });

  test('"Use this computer\'s" wins over the copy', () async {
    final a = await computer(settings: {'chat_prefs_v1': '{"notify":false}'});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    expect(await b.run(b.sync.differs), isTrue);

    await b.turnOn(useCopy: false);
    await a.update();
    expect(b.chatPrefs.notify, isTrue);
    expect(a.chatPrefs.notify, isTrue);
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 2);
  });

  test('undo brings back what was here, and leaves the copy alone', () async {
    final a = await computer(settings: {'chat_prefs_v1': '{"notify":false}'});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: true);
    await b.undo();

    expect(b.state.on, isFalse);
    expect(b.state.ask, isFalse);
    expect(b.chatPrefs.notify, isTrue);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
    await a.update();
    expect(a.chatPrefs.notify, isFalse);
  });

  test('hotkeys stay here until they are switched on', () async {
    final a = await computer(settings: {'app_hotkeys_v1': '{"a":1}'});
    await a.turnOn(useCopy: true);
    expect(server.data.keys, isNot(contains(SyncGroup.hotkeys.type)));
    await a.run(() => a.sync.setGroup(SyncGroup.hotkeys, true));
    expect(server.data.keys, contains(SyncGroup.hotkeys.type));

    final b = await computer(settings: {'app_hotkeys_v1': '{"b":1}'});
    await b.turnOn(useCopy: true);
    expect(b.prefs.getString('app_hotkeys_v1'), '{"b":1}');
    await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true));
    expect(b.prefs.getString('app_hotkeys_v1'), '{"a":1}');
  });

  test('a picture as background neither leaves nor is replaced', () async {
    const picture =
        '{"global":{"kind":"image","image":"/home/me/a.png","dim":0.3},'
        '"overrides":{}}';
    final a = await computer(settings: {'chat_backgrounds_v1': picture});
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {'chat_backgrounds_v1': '{"global":{"kind":"dots","dim":0.1}}'},
    );
    await b.turnOn(useCopy: true);
    await a.update();
    expect(
      jsonDecode(a.prefs.getString('chat_backgrounds_v1')!),
      jsonDecode(picture),
    );
    expect(b.prefs.getString('chat_backgrounds_v1'), contains('dots'));
  });

  test('deleting the copy switches every computer off for good', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);

    await a.run(a.sync.deleteCopy);
    expect(a.state.on, isFalse);
    for (final group in SyncGroup.values) {
      expect(server.data[group.type] ?? const {}, isEmpty);
    }
    final writes = server.writes;
    await b.chat((p) => p.copyWith(notify: false));
    await b.update();
    expect(b.state.on, isFalse);
    expect(b.state.ask, isFalse);
    expect(server.writes, writes);
    // And it can be switched on again.
    await b.turnOn(useCopy: true);
    await b.update();
    expect(b.state.on, isTrue);
  });

  test('the homeserver sees no setting', () async {
    final a = await computer(
      settings: {'security_prefs_v1': '{"trustedSites":{"secret.org":1}}'},
    );
    await a.turnOn(useCopy: true);
    expect(jsonEncode(server.data), isNot(contains('secret')));
    expect(jsonEncode(server.data), isNot(contains('trustedSites')));
    expect(server.data[SyncGroup.chat.type]!.keys, {'v', 'key', 'data'});
  });

  test('a session nobody verified can neither ask nor switch on', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer(verified: false);
    expect(b.state.verified, isFalse);
    expect(b.state.ask, isFalse);
    await expectLater(b.turnOn(useCopy: true), throwsA(isA<SyncNeedsKey>()));
    expect(b.state.on, isFalse);
  });

  test('new account keys make a new copy of the old one', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer(key: 8, settings: {'emoji_skin_tone_v1': 4});
    expect(b.state.ask, isFalse, reason: 'nobody can read it any more');
    await b.turnOn(useCopy: true);
    expect(server.data[SyncGroup.chat.type]!['key'], 'key8');
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 4);
  });

  test('one group cannot be passed off as another', () async {
    final a = await computer(settings: {'chat_prefs_v1': '{"notify":false}'});
    await a.turnOn(useCopy: true);
    server.data[SyncGroup.appearance.type] = server.data[SyncGroup.chat.type]!;
    server.data.remove(SyncGroup.chat.type);
    final b = await computer();
    await b.turnOn(useCopy: true);
    expect(b.chatPrefs.notify, isTrue);
  });

  test('without the homeserver it waits, and keeps the change', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    server.refuse = Exception('offline');
    await a.chat((p) => p.copyWith(notify: false));
    await a.update();
    expect(a.state.on, isTrue);
    expect(a.state.problem, SyncProblem.waiting);

    server.refuse = null;
    await a.update();
    expect(a.state.problem, isNull);
    final b = await computer();
    await b.turnOn(useCopy: true);
    expect(b.chatPrefs.notify, isFalse);
  });

  test('a second account here syncs its chats and people alone', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    server = _Server();
    final work = await computer(me: _work, sharing: a);
    await work.turnOn(useCopy: true);
    expect(work.state.peopleOnly, isTrue);
    expect(work.state.leader, _me);
    expect(server.data.keys, [SyncGroup.people.type]);
  });

  test('signing out does not reset the other computers', () async {
    final a = await computer(
      settings: {
        'pinned_dms_v1:$_me': ['!dm:example.org'],
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);

    final writes = server.writes;
    await a.run(() => deleteAccountSettings(a.prefs, _me));
    await a.update();
    expect(server.writes, writes);
    expect(a.state.on, isFalse);
    expect(a.prefs.getString('settings_sync_owner_v1'), isNull);
    await b.update();
    expect(b.prefs.getStringList('pinned_dms_v1:$_me'), ['!dm:example.org']);
  });

  test('settings of a newer Hardline pass through untouched', () {
    final merge = mergeSettings(
      group: SyncGroup.chat,
      local: const {'emoji_skin_tone_v1': 2},
      known: const {},
      copy: const {
        'chat_prefs_v1/fromTheFuture': SyncEntry(true, 50),
        'emoji_skin_tone_v1': SyncEntry('three', 50),
      },
      now: 100,
    );
    expect(merge.copy['chat_prefs_v1/fromTheFuture']?.value, true);
    expect(merge.apply, isEmpty, reason: 'not a skin tone');
    expect(merge.upload, isFalse);
  });

  test('a clock that is behind still wins over what it has seen', () {
    final merge = mergeSettings(
      group: SyncGroup.chat,
      local: const {'emoji_skin_tone_v1': 2},
      known: {'emoji_skin_tone_v1': KnownItem(fingerprint(1), 5000)},
      copy: const {'emoji_skin_tone_v1': SyncEntry(1, 5000)},
      now: 100,
    );
    expect(merge.copy['emoji_skin_tone_v1']?.time, 5001);
  });

  test('every setting is synced or left here on purpose', () {
    final named = {for (final g in SyncGroup.values) ...itemNames(g)};
    for (final key in [
      ...kTransferableSettings.keys,
      ...kAccountSettings.keys,
    ]) {
      final fields = kSyncDefaults[key];
      if (fields == null) {
        expect(
          named.contains(key) != kNotSynced.containsKey(key),
          isTrue,
          reason: '$key: add it to sync_items.dart',
        );
        continue;
      }
      for (final field in fields.keys) {
        expect(
          named.contains('$key/$field') !=
              kNotSynced.containsKey('$key/$field'),
          isTrue,
          reason: '$key/$field: add it to sync_items.dart',
        );
      }
    }
    // No field is listed that the setting does not have.
    for (final name in named.where((n) => n.contains('/'))) {
      final [key, field] = name.split('/');
      expect(kSyncDefaults[key]!.keys, contains(field));
    }
  });

  test('forgetting an account that did not lead keeps the leader', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    await a.run(() => forgetSync(a.prefs, _work));
    expect(a.prefs.getString('settings_sync_owner_v1'), _me);
  });

  test('a group the homeserver refuses does not hold up the others', () async {
    server.refuseType = SyncGroup.appearance.type;
    final a = await computer(settings: {'emoji_skin_tone_v1': 3});
    await a.turnOn(useCopy: true);
    expect(a.state.problem, SyncProblem.refused);
    expect(server.data.keys, contains(SyncGroup.chat.type));
    expect(server.data.keys, contains(SyncGroup.people.type));
    // Only what did not arrive still waits.
    expect(await a.run(() => a.sync.flush(group: SyncGroup.chat)), isTrue);
    expect(await a.run(a.sync.flush), isFalse);
    expect(StoredSync.read(a.prefs, _me)!.pending, {SyncGroup.appearance});
  });

  test('another account takes the lead only when told to', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    server = _Server();
    final work = await computer(me: _work, sharing: a);
    await work.turnOn(useCopy: true);

    await a.run(() => deleteAccountSettings(a.prefs, _me));
    await work.update();
    expect(work.state.peopleOnly, isTrue);
    expect(work.state.leader, isNull);
    expect(server.data.keys, [SyncGroup.people.type]);

    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    expect(work.state.peopleOnly, isFalse);
    expect(server.data.keys, contains(SyncGroup.chat.type));
  });

  test('taking the lead leaves what was synced already as it is', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    server = _Server();
    final work = await computer(me: _work, sharing: a);
    await work.turnOn(useCopy: true);
    server.refuseType = SyncGroup.people.type;
    await work.run(
      () => work.container.read(activityPrefsProvider.notifier).follow('@x:o'),
    );
    await work.run(work.sync.refresh);
    bool follows() => work._zone.run(
      () =>
          work.container.read(activityPrefsProvider).following.contains('@x:o'),
    );
    expect(follows(), isTrue);
    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    expect(work.state.peopleOnly, isFalse);
    expect(follows(), isTrue);
  });

  test('a group that is left out stays when taking the lead', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    server = _Server();
    final work = await computer(me: _work, sharing: a);
    await work.turnOn(useCopy: true);
    final undo = await work.run(
      () => work.sync.setGroup(SyncGroup.chat, false),
    );
    expect(undo, isNull);
    expect(work.state.peopleOnly, isTrue);
    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    expect(server.data.keys, contains(SyncGroup.appearance.type));
    expect(server.data.keys, isNot(contains(SyncGroup.chat.type)));
  });

  test('an account that lost the lead does not take it back', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final work = await computer(me: _work, sharing: a);
    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    await work.run(work.sync.turnOff);
    await a.update();
    expect(a.state.on, isTrue);
    expect(a.state.peopleOnly, isTrue);
  });

  test('a stale controller does not bring an old value back', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    expect(a.chatPrefs.notify, isTrue);
    // What another window stored, unknown to this one's controller.
    await a.run(
      () => SharedPreferencesStorePlatform.instance.setValue(
        'String',
        'flutter.chat_prefs_v1',
        jsonEncode({...a.chatPrefs.toJson(), 'notify': false}),
      ),
    );
    await a.run(a.sync.refresh);
    expect(a.chatPrefs.notify, isFalse);
  });

  test('sends nothing from what was stored before the first sync', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final settings = {for (final k in a.prefs.getKeys()) k: a.prefs.get(k)!};
    a.stop();
    running.remove(a);

    final again = await computer(
      settings: {...settings, 'emoji_skin_tone_v1': 5},
      synced: false,
    );
    final writes = server.writes;
    await again.run(again.sync.refresh);
    expect(server.writes, writes);
    expect(again.state.problem, SyncProblem.waiting);
    again.client.synced();
    await again.update();
    expect(server.writes, greaterThan(writes));
    expect(again.state.problem, isNull);
  });

  test('joining hands nothing of its own to the other computers', () async {
    final a = await computer(
      settings: {'security_prefs_v1': '{"trustedSites":{"a.org":1}}'},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'security_prefs_v1': '{"trustedSites":{"c.org":1}}',
        'emoji_skin_tone_v1': 2,
        'pinned_dms_v1:$_me': ['!dm:example.org'],
      },
    );
    expect(await b.run(b.sync.differs), isTrue);
    await b.turnOn(useCopy: true);
    await a.update();
    for (final c in [a, b]) {
      final json = jsonDecode(c.prefs.getString('security_prefs_v1')!) as Map;
      expect(json['trustedSites'], {'a.org': 1});
      expect(c.prefs.getInt('emoji_skin_tone_v1'), isNull);
      expect(c.prefs.getStringList('pinned_dms_v1:$_me'), isNull);
    }
    await b.undo();
    expect(b.prefs.getString('security_prefs_v1'), contains('c.org'));
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
    expect(b.prefs.getStringList('pinned_dms_v1:$_me'), ['!dm:example.org']);
  });

  test('"Use this computer\'s" can be taken back everywhere', () async {
    final a = await computer(
      settings: {
        'chat_prefs_v1': '{"notify":false}',
        'security_prefs_v1': '{"trustedSites":{"a.org":1}}',
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'emoji_skin_tone_v1': 2,
        'security_prefs_v1': '{"trustedSites":{"c.org":1}}',
      },
    );
    await b.turnOn(useCopy: false);
    await a.update();
    expect(a.prefs.getString('security_prefs_v1'), contains('c.org'));
    expect(a.prefs.getString('security_prefs_v1'), isNot(contains('a.org')));

    server.refuse = Exception('offline');
    await expectLater(b.undo(), throwsException);
    expect(b.sync.canUndo, isTrue);
    expect(b.state.on, isFalse, reason: 'here it is undone already');
    server.refuse = null;
    await b.undo();
    await a.update();
    expect(b.state.on, isFalse);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
    expect(a.chatPrefs.notify, isFalse);
    expect(a.prefs.getInt('emoji_skin_tone_v1'), isNull);
    expect(a.prefs.getString('security_prefs_v1'), contains('a.org'));
    expect(a.prefs.getString('security_prefs_v1'), isNot(contains('c.org')));
  });

  test('a group switched on can be undone alone', () async {
    final a = await computer(settings: {'app_hotkeys_v1': '{"a":1}'});
    await a.turnOn(useCopy: true);
    await a.run(() => a.sync.setGroup(SyncGroup.hotkeys, true));
    expect(a.sync.canUndo, isFalse, reason: 'nothing was replaced');

    final b = await computer(settings: {'app_hotkeys_v1': '{"b":1}'});
    await b.turnOn(useCopy: true);
    await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true));
    await b.undo();
    expect(b.prefs.getString('app_hotkeys_v1'), '{"b":1}');
    expect(b.state.on, isTrue);
    expect(b.state.groups, isNot(contains(SyncGroup.hotkeys)));
  });

  test('what to sync is remembered while sync is off', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    await a.run(() => a.sync.setGroup(SyncGroup.appearance, false));
    await a.run(a.sync.turnOff);
    await a.turnOn(useCopy: true);
    expect(a.state.groups, isNot(contains(SyncGroup.appearance)));
  });

  test('a deletion that failed halfway can be tried again', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    server.refuseType = SyncGroup.chat.type;
    await expectLater(a.run(a.sync.deleteCopy), throwsA(isA<SyncCopyLeft>()));
    expect(a.state.on, isFalse);
    expect(a.state.hasCopy, isTrue);
    // What is left is not offered to a computer that signs in now.
    final b = await computer(settings: {'emoji_skin_tone_v1': 4});
    expect(b.state.ask, isFalse);
    expect(await b.run(b.sync.differs), isFalse);
    b.stop();
    running.remove(b);
    server.refuseType = null;
    await a.run(a.sync.deleteCopy);
    expect(a.state.hasCopy, isFalse);
  });

  test('a background chosen after a picture travels, without its path', () {
    final items = {
      'dots': {'kind': 'dots', 'image': '/home/me/a.png', 'dim': 0.1},
      'image': {'kind': 'image', 'image': '/home/me/a.png', 'dim': 0.1},
    };
    SharedPreferences.setMockInitialValues({});
    return SharedPreferences.getInstance().then((prefs) async {
      await prefs.setString(
        'chat_backgrounds_v1',
        jsonEncode({'overrides': items}),
      );
      final read = readSyncItems(prefs, SyncGroup.appearance, _me);
      expect(read['chat_backgrounds_v1/overrides/dots'], {
        'kind': 'dots',
        'dim': 0.1,
      });
      expect(read['chat_backgrounds_v1/overrides/image'], kStaysHere);
    });
  });

  test('two computers that began at the same time agree in the end', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await a.turnOn(useCopy: true);
    await b.turnOn(useCopy: true);
    for (var i = 0; i < 2; i++) {
      await a.update();
      await b.update();
    }
    final writes = server.writes;
    await a.update();
    await b.update();
    expect(
      a.prefs.getInt('emoji_skin_tone_v1'),
      b.prefs.getInt('emoji_skin_tone_v1'),
    );
    expect(server.writes, writes);
  });

  test('a value stored differently here is not fought over', () {
    const copy = {'emoji_skin_tone_v1': SyncEntry(3, 50)};
    for (final here in [2, 4]) {
      final merge = mergeSettings(
        group: SyncGroup.chat,
        local: {'emoji_skin_tone_v1': here},
        known: {
          'emoji_skin_tone_v1': KnownItem(
            fingerprint(here),
            50,
            fingerprint(3),
          ),
        },
        copy: copy,
        now: 100,
      );
      expect(merge.apply, isEmpty);
      expect(merge.upload, isFalse);
    }
  });

  test('a browser forgets the settings even with sync off by then', () async {
    final a = await computer(
      settings: {'security_prefs_v1': '{"trustedSites":{"a.org":1}}'},
    );
    await a.turnOn(useCopy: true);
    await a.run(a.sync.turnOff);
    await a.run(() => forgetSync(a.prefs, _me, browser: true));
    expect(a.prefs.getString('security_prefs_v1'), isNot(contains('a.org')));
  });

  test('what a newer Hardline wrote is not replaced', () async {
    final newer = {'v': 2, 'key': 'key7', 'more': true};
    server.data[SyncGroup.chat.type] = newer;
    final a = await computer();
    await a.turnOn(useCopy: false);
    expect(server.data[SyncGroup.chat.type], newer);
    expect(a.state.problem, SyncProblem.outdated);
  });

  Map<String, Object?> theme(String id, String name) => {
    'id': id,
    'name': name,
    'colors': <String, Object?>{},
  };
  List<Object?> themes(_Computer c) => [
    for (final entry
        in (jsonDecode(c.prefs.getString('theme_library_v1')!)
                as Map)['entries']
            as List)
      if (entry case {'id': final String id} when id.startsWith('mine')) id,
  ];
  String library(List<Object?> entries) =>
      jsonEncode({'version': 2, 'entries': entries});

  test('themes made on two computers are all kept', () async {
    final a = await computer(
      settings: {
        'theme_library_v1': library([theme('mine-a', 'A')]),
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'theme_library_v1': library([theme('mine-b', 'B')]),
      },
    );
    await b.turnOn(useCopy: true);
    await a.update();
    expect(themes(a), unorderedEquals(['mine-a', 'mine-b']));
    expect(themes(b), unorderedEquals(['mine-a', 'mine-b']));

    // "Use this computer's" keeps them as well.
    final c = await computer(
      settings: {
        'theme_library_v1': library([theme('mine-c', 'C')]),
      },
    );
    await c.turnOn(useCopy: false);
    await a.update();
    for (final one in [a, c]) {
      expect(themes(one), unorderedEquals(['mine-a', 'mine-b', 'mine-c']));
    }

    // Deleting one deletes it everywhere.
    final json = jsonDecode(a.prefs.getString('theme_library_v1')!) as Map;
    (json['entries'] as List).removeWhere((e) => (e as Map)['id'] == 'mine-b');
    await a.run(() => a.prefs.setString('theme_library_v1', jsonEncode(json)));
    await a.update();
    await c.update();
    expect(themes(c), unorderedEquals(['mine-a', 'mine-c']));
  });

  test('the built-in themes are not sent', () async {
    final a = await computer(
      settings: {
        'theme_library_v1': jsonEncode(ThemeLibraryState.seeded().toJson()),
      },
    );
    expect(
      readSyncItems(
        a.prefs,
        SyncGroup.appearance,
        _me,
      ).keys.where((id) => id.startsWith('theme_library_v1')),
      isEmpty,
    );
  });

  test(
    'a change made before the first sync has the time it was made',
    () async {
      final a = await computer(settings: {'emoji_skin_tone_v1': 1});
      await a.turnOn(useCopy: true);
      final settings = {for (final k in a.prefs.getKeys()) k: a.prefs.get(k)!};
      final b = await computer();
      await b.turnOn(useCopy: true);
      a.stop();
      running.remove(a);

      final again = await computer(
        settings: {...settings, 'emoji_skin_tone_v1': 2},
        synced: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await b.run(() => b.prefs.setInt('emoji_skin_tone_v1', 3));
      await b.update();
      again.client.synced();
      await again.update();
      await b.update();
      expect(again.prefs.getInt('emoji_skin_tone_v1'), 3);
      expect(b.prefs.getInt('emoji_skin_tone_v1'), 3);
    },
  );

  test('a change made with another account open is noted at once', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final before = StoredSync.read(a.prefs, _me)!;
    server = _Server();
    final work = await computer(me: _work, sharing: a);
    await work.run(() => work.prefs.setInt('emoji_skin_tone_v1', 2));
    await work.update();
    final after = StoredSync.read(a.prefs, _me)!;
    KnownItem tone(StoredSync s) =>
        s.known[SyncGroup.chat]!['emoji_skin_tone_v1']!;
    expect(tone(after).time, greaterThan(tone(before).time));
    expect(tone(after).print, fingerprint(2));
  });

  test('undo needs no homeserver when it never got the change', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    server.refuse = Exception('offline');
    await b.turnOn(useCopy: false);
    expect(b.sync.problem, SyncProblem.waiting);
    await b.undo();
    expect(b.state.on, isFalse);
    server.refuse = null;
    await b.update();
    await a.update();
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);
  });

  test('one group can take over the settings from here', () async {
    final a = await computer(settings: {'app_hotkeys_v1': '{"a":1}'});
    await a.turnOn(useCopy: true);
    await a.run(() => a.sync.setGroup(SyncGroup.hotkeys, true));
    final b = await computer(settings: {'app_hotkeys_v1': '{"b":1}'});
    await b.turnOn(useCopy: true);
    expect(await b.run(() => b.sync.differs(group: SyncGroup.hotkeys)), isTrue);
    await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true, useCopy: false));
    await a.update();
    expect(a.prefs.getString('app_hotkeys_v1'), '{"b":1}');
    await b.undo();
    await a.update();
    expect(a.prefs.getString('app_hotkeys_v1'), '{"a":1}');
    expect(b.prefs.getString('app_hotkeys_v1'), '{"b":1}');
  });

  test('a browser forgets only what was synced', () async {
    final a = await computer(
      settings: {'app_hotkeys_v1': '{"a":1}', 'emoji_skin_tone_v1': 1},
    );
    await a.turnOn(useCopy: true);
    final before = syncedSettingsRemoved.value;
    await a.run(() => forgetSync(a.prefs, _me, browser: true));
    expect(a.prefs.getInt('emoji_skin_tone_v1'), isNull);
    expect(a.prefs.getString('app_hotkeys_v1'), '{"a":1}');
    expect(syncedSettingsRemoved.value, before + 1);
  });

  test('undo takes back what was added for the other computers', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'theme_library_v1': library([theme('mine-b', 'B')]),
      },
    );
    await b.turnOn(useCopy: true);
    await a.update();
    expect(themes(a), ['mine-b']);
    await b.undo();
    await a.update();
    expect(themes(a), isEmpty);
    expect(themes(b), ['mine-b']);
  });

  test('undo leaves alone what sync did not change', () async {
    final a = await computer(
      settings: {'voice_prefs_v1:$_me': '{"callSounds":false}'},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {'voice_prefs_v1:$_me': '{"selfMuted":false}'},
    );
    await b.turnOn(useCopy: true);
    Map<String, Object?> voice() =>
        jsonDecode(b.prefs.getString('voice_prefs_v1:$_me')!)
            as Map<String, Object?>;
    expect(voice()['callSounds'], isFalse);
    await b.run(
      () => b.prefs.setString(
        'voice_prefs_v1:$_me',
        jsonEncode({...voice(), 'selfMuted': true}),
      ),
    );
    await b.undo();
    expect(voice()['callSounds'], isTrue);
    expect(voice()['selfMuted'], isTrue);
  });

  test('chats pinned on two computers at once are both kept', () async {
    const key = 'pinned_dms_v1:$_me';
    final a = await computer(
      settings: {
        key: ['!x:o'],
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.run(() => a.prefs.setStringList(key, ['!x:o', '!anna:o']));
    await b.run(() => b.prefs.setStringList(key, ['!bob:o', '!x:o']));
    await a.run(a.sync.refresh);
    await b.run(b.sync.refresh);
    for (var i = 0; i < 2; i++) {
      await a.update();
      await b.update();
    }
    expect(
      a.prefs.getStringList(key),
      unorderedEquals(['!x:o', '!anna:o', '!bob:o']),
    );
    expect(a.prefs.getStringList(key), b.prefs.getStringList(key));
    final writes = server.writes;
    await a.update();
    await b.update();
    expect(server.writes, writes);

    // Sorting alone travels as well, and so does unpinning.
    await a.run(() => a.prefs.setStringList(key, ['!anna:o', '!x:o']));
    await a.update();
    await b.update();
    expect(b.prefs.getStringList(key), ['!anna:o', '!x:o']);
  });

  test('chats put into the dock on two computers at once both stay', () async {
    const order = 'space_order_v1:$_me';
    const chats = 'dock_chats_v1:$_me';
    final a = await computer(
      settings: {
        order: ['!s:o'],
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    for (final (c, chat) in [(a, '!anna:o'), (b, '!bob:o')]) {
      await c.run(() async {
        await c.prefs.setStringList(order, ['!s:o', chat]);
        await c.prefs.setStringList(chats, [chat]);
      });
    }
    await a.run(a.sync.refresh);
    await b.run(b.sync.refresh);
    for (var i = 0; i < 2; i++) {
      await a.update();
      await b.update();
    }
    for (final c in [a, b]) {
      expect(
        c.prefs.getStringList(chats),
        unorderedEquals(['!anna:o', '!bob:o']),
      );
    }

    // Taking one out travels as well.
    await a.run(() => a.prefs.setStringList(chats, ['!bob:o']));
    await a.update();
    await b.update();
    expect(b.prefs.getStringList(chats), ['!bob:o']);
  });

  test('a default does not reset an order of spaces found elsewhere', () {
    const key = 'space_order_v1';
    // Both have just updated from a version without the setting.
    const known = {'activity_prefs_v1/showVoice': KnownItem('x', 1)};
    SyncMerge merge(
      Object? local,
      Map<String, SyncEntry> copy, [
      Map<String, KnownItem> known = known,
    ]) => mergeSettings(
      group: SyncGroup.people,
      local: {key: local},
      known: known,
      copy: copy,
      now: 100,
    );

    // Which of the two won was down to their fingerprints: try a few.
    for (final id in ['!s1:o', '!s2:o', '!s3:o', '!s4:o']) {
      final order = [id, '!z:o'];
      final nothing = merge(null, const {});

      // The one without an order was first.
      final second = merge(order, nothing.copy);
      expect(second.apply, isEmpty);
      expect(second.copy[key]?.value, order);
      expect(merge(null, second.copy, nothing.known).apply, {key: order});

      // Both at once, and the one without an order overwrote the other.
      final atOnce = merge(order, const {});
      final again = merge(order, nothing.copy, atOnce.known);
      expect(again.apply, isEmpty);
      expect(again.copy[key]?.value, order);
      expect(merge(null, again.copy, nothing.known).apply, {key: order});
    }
  });

  test('the text size stays, the theme travels', () async {
    final a = await computer(
      settings: {'app_theme_v1': '{"presetId":"light","textScale":1.4}'},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {'app_theme_v1': '{"presetId":"dark","textScale":1.1}'},
    );
    await b.turnOn(useCopy: true);
    final json = jsonDecode(b.prefs.getString('app_theme_v1')!) as Map;
    expect(json['presetId'], 'light');
    expect(json['textScale'], 1.1);
  });

  test('a new entry has the time it was made', () {
    final noted = noteChanges(
      local: const {
        'voice_prefs_v1/users/@bob:o': {'volume': 2},
      },
      known: const {'activity_prefs_v1/showVoice': KnownItem('x', 1)},
      now: 100,
    );
    expect(noted['voice_prefs_v1/users/@bob:o']?.time, 100);
    expect(noted['activity_prefs_v1/showVoice']?.time, 1);
  });

  test('says when another computer deleted the copy', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.run(a.sync.deleteCopy);
    await b.update();
    expect(a.state.deletedElsewhere, isFalse);
    expect(b.state.deletedElsewhere, isTrue);
    await b.turnOn(useCopy: true);
    expect(b.state.deletedElsewhere, isFalse);
  });

  test('a slow homeserver holds nobody up', () async {
    final a = await computer();
    final answer = server.slow = Completer<void>();
    await a._zone.run(() => a.sync.turnOn(useCopy: true));
    expect(a.state.on, isTrue);
    expect(a.state.sending, isTrue);
    await a._zone.run(a.sync.turnOff);
    expect(a.state.on, isFalse);
    answer.complete();
    await a.sync.sent;
    expect(a.state.on, isFalse);
    expect(a.state.sending, isFalse);
  });

  test('a copy written after the deletion is emptied again', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.run(a.sync.deleteCopy);
    // Not heard of yet.
    await b.chat((p) => p.copyWith(notify: false));
    await b.run(b.sync.refresh);
    expect(server.data[SyncGroup.chat.type], isNotEmpty);
    await b.update();
    expect(b.state.on, isFalse);
    expect(server.data[SyncGroup.chat.type], isEmpty);
  });

  test('signing out during a comparison removes nothing elsewhere', () async {
    const key = 'pinned_dms_v1:$_me';
    final a = await computer(
      settings: {
        key: ['!x:o'],
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    for (var pause = 0; pause < 12; pause++) {
      if (!b.state.on) await b.turnOn(useCopy: true);
      await b.run(() async {
        final comparing = b.sync.refresh();
        for (var i = 0; i < pause; i++) {
          await Future<void>.value();
        }
        await deleteAccountSettings(b.prefs, _me);
        await comparing;
      });
      expect(StoredSync.read(b.prefs, _me)?.on ?? false, isFalse);
      await b.update();
      await a.update();
      expect(a.prefs.getStringList(key), ['!x:o']);
    }
  });

  test('settings kept at sign-out do not replace synced ones', () async {
    const key = 'pinned_dms_v1:$_me';
    final a = await computer(
      settings: {
        key: ['!old:o'],
      },
    );
    await a.run(() => keepAccountSettings(a.prefs, a.client, _me));
    await a.turnOn(useCopy: true);
    await a.run(() => a.prefs.setStringList(key, ['!new:o']));
    await a.run(() => restoreAccountSettings(a.prefs, a.client, _me));
    expect(a.prefs.getStringList(key), ['!new:o']);
  });

  test('a late undo leaves what other computers changed since', () async {
    final a = await computer(
      settings: {'chat_prefs_v1': '{"notify":false}', 'emoji_skin_tone_v1': 1},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: false);
    await a.update();
    await a.chat((p) => p.copyWith(showDeleted: false));
    await a.update();
    await b.update();
    await b.undo();
    await a.update();
    expect(a.chatPrefs.showDeleted, isFalse, reason: 'changed since');
    expect(a.chatPrefs.notify, isFalse, reason: 'taken back');
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);
  });

  test('undo leaves alone what was changed here since', () async {
    final a = await computer(
      settings: {'chat_prefs_v1': '{"notify":false}', 'emoji_skin_tone_v1': 1},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: true);
    await b.run(() => b.prefs.setInt('emoji_skin_tone_v1', 5));
    expect(b.state.canUndo, isTrue);
    await b.undo();
    expect(b.state.canUndo, isFalse);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 5);
    expect(b.chatPrefs.notify, isTrue);
  });

  test('undo does not bring back an account that signed out', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final work = await computer(me: _work, sharing: a);
    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    await work.run(() => deleteAccountSettings(a.prefs, _me));
    await work.undo();
    expect(StoredSync.read(a.prefs, _me), isNull);
    expect(readSyncOwner(a.prefs), isNull);
  });

  test('taking the lead says when it failed', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final work = await computer(me: _work, sharing: a);
    await work.turnOn(useCopy: true);
    expect(work.state.peopleOnly, isTrue);
    _StorePerComputer.onRead = () => throw StateError('full');
    addTearDown(() => _StorePerComputer.onRead = null);
    await expectLater(
      work.run(() => work.sync.turnOn(useCopy: true, lead: true)),
      throwsStateError,
    );
    expect(readSyncOwner(a.prefs), _me);
  });

  test('a leader whose session is gone does not count', () async {
    final a = await computer(
      settings: {
        'accounts_v1': jsonEncode(
          AccountsState(
            entries: const [
              AccountEntry(
                storageKey: 'one',
                userId: _work,
                homeserver: 'example.org',
              ),
            ],
          ).toJson(),
        ),
        'settings_sync_owner_v1': _me,
      },
    );
    final work = await computer(me: _work, sharing: a);
    expect(work.state.leader, isNull);
    await work.turnOn(useCopy: true);
    expect(work.state.peopleOnly, isFalse);
  });

  test('clearing up after a deletion is tried again', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.run(a.sync.deleteCopy);
    await b.chat((p) => p.copyWith(notify: false));
    await b.run(b.sync.refresh);
    server.refuse = Exception('offline');
    await b.update();
    server.refuse = null;
    await b.update();
    expect(b.state.on, isFalse);
    expect(server.data[SyncGroup.chat.type], isEmpty);
  });

  test('says which group the homeserver refused', () async {
    server.refuseType = SyncGroup.appearance.type;
    final a = await computer();
    await a.turnOn(useCopy: true);
    expect(a.state.problemWith, SyncGroup.appearance);
  });

  test('settings kept at sign-out bring back what is not synced', () async {
    const key = 'voice_prefs_v1:$_me';
    final a = await computer(
      settings: {key: '{"inputDevice":"mic","callSounds":false}'},
    );
    await a.run(() => keepAccountSettings(a.prefs, a.client, _me));
    await a.turnOn(useCopy: true);
    await a.run(() => restoreAccountSettings(a.prefs, a.client, _me));
    final json = jsonDecode(a.prefs.getString(key)!) as Map;
    expect(json['inputDevice'], 'mic');
    expect(json['callSounds'], isNot(false));
  });

  test('a browser keeps what never leaves the computer', () async {
    final a = await computer(
      settings: {'app_theme_v1': '{"presetId":"light","textScale":1.4}'},
    );
    await a.turnOn(useCopy: true);
    await a.run(() => forgetSync(a.prefs, _me, browser: true));
    final json = jsonDecode(a.prefs.getString('app_theme_v1')!) as Map;
    expect(json['presetId'], isNull);
    expect(json['textScale'], 1.4);
  });

  test('the first computer has nothing to undo, and resets nobody', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    expect(a.state.canUndo, isFalse);

    // An account that takes the lead has: the one before. Another computer
    // has joined by the time it goes back.
    server.data.clear();
    final alone = await computer(me: _work, sharing: a);
    await alone.run(() => alone.sync.turnOn(useCopy: true, lead: true));
    expect(alone.state.canUndo, isTrue);
    final other = await computer(me: _work);
    await other.turnOn(useCopy: true);
    expect(other.prefs.getInt('emoji_skin_tone_v1'), 1);
    await alone.undo();
    await other.update();
    expect(other.prefs.getInt('emoji_skin_tone_v1'), 1);
    expect(alone.state.on, isFalse);
  });

  test('the way back outlives switching off and deleting the copy', () async {
    for (final end in [
      (_Computer c) => c.sync.turnOff(),
      (_Computer c) => c.sync.setGroup(SyncGroup.people, false),
      (_Computer c) => c.sync.deleteCopy(),
    ]) {
      server.data.clear();
      final a = await computer(settings: {'emoji_skin_tone_v1': 1});
      await a.turnOn(useCopy: true);
      final b = await computer(settings: {'emoji_skin_tone_v1': 2});
      await b.turnOn(useCopy: true);
      expect(b.prefs.getInt('emoji_skin_tone_v1'), 1);
      await b.run(() => end(b));
      expect(b.state.canUndo, isTrue);
      await b.undo();
      expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
      expect(b.state.on, isFalse);
      expect(b.state.canUndo, isFalse);
    }
  });

  test('two changes are taken back one after the other', () async {
    final a = await computer(
      settings: {'emoji_skin_tone_v1': 1, 'app_hotkeys_v1': '{"a":1}'},
    );
    await a.turnOn(useCopy: true);
    await a.run(() => a.sync.setGroup(SyncGroup.hotkeys, true));
    final b = await computer(
      settings: {'emoji_skin_tone_v1': 2, 'app_hotkeys_v1': '{"b":1}'},
    );
    await b.turnOn(useCopy: false);
    await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true));
    expect(b.prefs.getString('app_hotkeys_v1'), '{"a":1}');
    await b.undo();
    expect(b.prefs.getString('app_hotkeys_v1'), '{"b":1}');
    expect(b.state.on, isTrue);
    await b.undo();
    expect(b.state.on, isFalse);
    await a.update();
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);
  });

  test('a version that is missing stays missing', () async {
    final a = await computer(
      settings: {'voice_prefs_v1:$_me': '{"callSounds":false}'},
    );
    a._zone.run(
      () =>
          writeSyncItems(a.prefs, {'voice_prefs_v1/controlSounds': false}, _me),
    );
    expect(jsonDecode(a.prefs.getString('voice_prefs_v1:$_me')!), {
      'callSounds': false,
      'controlSounds': false,
    });
  });

  test('site groups are synced one by one', () async {
    List<Object?> groups(_Computer c) => c._zone.run(
      () => [
        for (final g in c.container.read(linkPreviewPrefsProvider).groups)
          if (!g.builtIn) g.id else if (!g.enabled) 'no ${g.id}',
      ],
    );
    Future<void> site(_Computer c, String domain) => c.run(() async {
      c.container
          .read(linkPreviewPrefsProvider.notifier)
          .addSite(domain, allow: true);
    });
    String group(String id) => jsonEncode({
      'groups': [
        {
          'id': id,
          'name': id,
          'allow': ['$id.org'],
        },
      ],
      'hidden': ['\$$id'],
    });

    final a = await computer(settings: {'link_previews_v1': group('user-a')});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'link_previews_v1': group('user-b')});
    await b.turnOn(useCopy: true);
    await a.update();
    expect(groups(a), unorderedEquals(['user-a', 'user-b', 'no social']));
    expect(groups(b), unorderedEquals(['user-a', 'user-b', 'no social']));

    // Both change something before they hear of each other.
    await site(a, 'mine.org');
    await b.run(() async {
      b.container
          .read(linkPreviewPrefsProvider.notifier)
          .toggleGroup('news', false);
    });
    await a.run(a.sync.refresh);
    await b.run(b.sync.refresh);
    for (var i = 0; i < 2; i++) {
      await a.update();
      await b.update();
    }
    expect(groups(a), groups(b));
    expect(groups(a).first, 'my-sites');
    expect(groups(a), containsAll(['user-a', 'user-b', 'no news']));
    expect(a.container.read(linkPreviewPrefsProvider).hidden, {r'$user-a'});
    final writes = server.writes;
    await a.update();
    await b.update();
    expect(server.writes, writes);
  });

  test('undo knows a setting the app stored in its own way', () async {
    final a = await computer(
      settings: {
        'theme_library_v1': library([theme('mine-a', 'A')]),
        'app_theme_v1': '{"presetId":"mine-a"}',
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'app_theme_v1': '{"presetId":"dark"}'});
    await b.turnOn(useCopy: true);
    await b.undo();
    final json = jsonDecode(b.prefs.getString('app_theme_v1')!) as Map;
    expect(json['presetId'], 'dark');
  });

  test('sites blocked on two computers at once are both kept', () async {
    Future<void> site(_Computer c, String domain, {bool allow = false}) =>
        c.run(() async {
          c.container
              .read(linkPreviewPrefsProvider.notifier)
              .addSite(domain, allow: allow);
        });
    Map<String, List<String>> mine(_Computer c) => c._zone.run(() {
      final group = c.container
          .read(linkPreviewPrefsProvider)
          .groups
          .firstWhere((g) => g.id == 'my-sites');
      return {'allow': group.allow, 'block': group.block};
    });

    final a = await computer();
    await site(a, 'first.org');
    await a.turnOn(useCopy: true);
    final b = await computer();
    // Its own are added to those of the other, not lost.
    await site(b, 'own.org');
    await b.turnOn(useCopy: true);
    await a.update();
    await site(a, 'tracker.org');
    await site(b, 'other.org');
    await site(b, 'first.org', allow: true);
    await a.run(a.sync.refresh);
    await b.run(b.sync.refresh);
    for (var i = 0; i < 2; i++) {
      await a.update();
      await b.update();
    }
    for (final c in [a, b]) {
      expect(mine(c)['allow'], ['first.org']);
      expect(
        mine(c)['block'],
        unorderedEquals(['own.org', 'tracker.org', 'other.org']),
      );
    }
    final writes = server.writes;
    await a.update();
    await b.update();
    expect(server.writes, writes);
  });

  test('a change made while the settings are read again is kept', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.chat((p) => p.copyWith(notify: false));
    await a.run(a.sync.refresh);

    var reads = 0;
    _StorePerComputer.onRead = () async {
      if (++reads != 2) return;
      await b.container.read(chatPrefsProvider.notifier).setShowDeleted(false);
    };
    addTearDown(() => _StorePerComputer.onRead = null);
    await b.update();
    _StorePerComputer.onRead = null;
    expect(reads, greaterThan(2));
    expect(b.chatPrefs.notify, isFalse);
    expect(b.chatPrefs.showDeleted, isFalse);
  });

  test(
    '"Use this computer\'s" holds for what a newer Hardline wrote',
    () async {
      server.data[SyncGroup.chat.type] = {'v': 2, 'key': 'key7', 'data': 'x'};
      final a = await computer(settings: {'chat_prefs_v1': '{"notify":false}'});
      expect(await a.run(a.sync.differs), isTrue);
      await a.turnOn(useCopy: false);
      final known = StoredSync.read(a.prefs, _me)!.known[SyncGroup.chat]!;
      expect(known['chat_prefs_v1/notify']?.time, greaterThan(1000));
      expect(server.data[SyncGroup.chat.type]!['v'], 2);
    },
  );

  test('a browser goes back to its settings from before', () async {
    final a = await computer(
      settings: {
        'emoji_skin_tone_v1': 1,
        'theme_library_v1': library([theme('mine-a', 'A')]),
      },
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'emoji_skin_tone_v1': 2,
        'theme_library_v1': library([theme('mine-b', 'B')]),
      },
    );
    b.sync.browser = true;
    await b.turnOn(useCopy: true);
    // Off and on again, or by another account: still the ones from before.
    await b.run(b.sync.turnOff);
    await b.turnOn(useCopy: true);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 1);
    await b.run(() => forgetSync(b.prefs, _me, browser: true));
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
    expect(themes(b), ['mine-b']);
    expect(b.prefs.getString('settings_sync_before_v1'), isNull);
  });

  test('an undo that cannot reach the others says so', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    var verified = true;
    final b = await computer(
      settings: {'emoji_skin_tone_v1': 2},
      hasKey: () => verified,
    );
    await b.turnOn(useCopy: false);
    expect(b.state.undo?.elsewhere, isTrue);
    verified = false;
    await expectLater(b.undo(), throwsA(isA<SyncNeedsKey>()));
    expect(b.state.on, isFalse);
    verified = true;
    await b.undo();
    await a.update();
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);

    // Nor does it promise anything once there is no copy.
    await b.turnOn(useCopy: false);
    await b.run(b.sync.deleteCopy);
    expect(b.state.undo?.elsewhere, isFalse);
  });

  test('only the undo that was offered is done', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    final first = await b.run(() => b.sync.turnOn(useCopy: true));
    expect(first, isNotNull);
    server.data[SyncGroup.hotkeys.type] = {'v': 2, 'key': 'key7', 'data': 'x'};
    await b.update();
    final second = await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true));
    expect(second, isNull);
    expect(await b.run(() => b.sync.undo(first! + 1)), isFalse);
    expect(b.state.on, isTrue);
  });

  test('tells a refusal from a homeserver in trouble', () async {
    for (final (error, big, problem) in [
      (Exception('http error response'), false, SyncProblem.waiting),
      (Exception('http error response'), true, SyncProblem.refused),
      (Exception('offline'), true, SyncProblem.waiting),
      (
        MatrixException.fromJson({'errcode': 'M_UNRECOGNIZED', 'error': ''}),
        false,
        SyncProblem.refused,
      ),
      (
        MatrixException.fromJson({'errcode': 'M_LIMIT_EXCEEDED', 'error': ''}),
        false,
        SyncProblem.waiting,
      ),
    ]) {
      server = _Server()..refuse = error;
      final a = await computer(
        settings: {
          'security_prefs_v1': jsonEncode({
            'trustedSites': {
              for (var i = 0; i < (big ? 3000 : 1); i++)
                'a-rather-long-name-$i.example.org': 1,
            },
          }),
        },
      );
      await a.turnOn(useCopy: true);
      expect(a.state.problem, problem, reason: '$error, big: $big');
    }
  });

  test('nothing is said to be done when another account came first', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    server.slow = Completer();
    final deleting = a._zone.run(a.sync.deleteCopy);
    final said = expectLater(deleting, throwsA(isA<SyncInterrupted>()));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    a._zone.run(() {
      a.container.invalidate(settingsSyncProvider);
      a.container.read(settingsSyncProvider);
    });
    server.slow!.complete();
    server.slow = null;
    await said;
    expect(server.data[SyncGroup.chat.type], isNotEmpty);
  });

  test('undo reaches the others only once the copy is known', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: false);
    // It just woke up.
    b.client.started = false;
    expect(b.state.undo!.back, isFalse);
    await expectLater(b.undo(), throwsA(isA<SyncNotReady>()));
    expect(b.state.undo!.back, isTrue);
    final writes = server.writes;
    b.client.started = true;
    expect(await b.undo(), isTrue);
    expect(server.writes, greaterThan(writes));
    await a.update();
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);
  });

  test('sync is not said to be on when another account came first', () async {
    final a = await computer();
    // Still at it when the other account comes.
    final turningOn = a._zone.run(() {
      unawaited(a.sync.refresh());
      return a.sync.turnOn(useCopy: true);
    });
    final said = expectLater(turningOn, throwsA(isA<SyncInterrupted>()));
    a._zone.run(() {
      a.container.invalidate(settingsSyncProvider);
      a.container.read(settingsSyncProvider);
    });
    await said;
    expect(StoredSync.read(a.prefs, _me)?.on ?? false, isFalse);
  });

  test('a browser gives back a group switched off before the rest', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    b.sync.browser = true;
    await b.turnOn(useCopy: true);
    await b.run(() => b.sync.setGroup(SyncGroup.chat, false));
    await b.run(b.sync.turnOff);
    await b.turnOn(useCopy: true);
    // Also when another account led in between.
    final work = await computer(me: _work, sharing: b);
    work.sync.browser = true;
    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    await b.run(() => forgetSync(b.prefs, _me, browser: true));
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 1);
    await b.run(() => forgetSync(b.prefs, _work, browser: true));
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
  });

  test('undo brings back what came later as well', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: true);
    await a.chat((p) => p.copyWith(notify: false));
    await a.run(() => a.prefs.setInt('emoji_skin_tone_v1', 3));
    await a.update();
    await b.update();
    expect(b.chatPrefs.notify, isFalse);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 3);
    await b.undo();
    expect(b.chatPrefs.notify, isTrue);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
  });

  test('letting go of a slider counts as a change', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    await a.run(() async {
      final voice = a.container.read(voicePrefsProvider.notifier);
      await voice.setUserMicVolume('@x:o', 'D', 0.5, commit: false);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      KnownItem? known() => StoredSync.read(
        a.prefs,
        _me,
      )!.known[SyncGroup.people]!['voice_prefs_v1/users/@x:o'];
      expect(known(), isNull);
      await voice.setUserMicVolume('@x:o', 'D', 0.5);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(known(), isNotNull);
    });
  });

  test('undo leaves later changes with the other computers', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: true);
    await b.chat((p) => p.copyWith(notify: false));
    await b.run(b.sync.refresh);
    await a.update();
    expect(a.chatPrefs.notify, isFalse);
    await b.undo();
    await a.update();
    expect(a.chatPrefs.notify, isFalse);
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
  });

  test('that goes for undoing the settings of this computer, too', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: false);
    await b.chat((p) => p.copyWith(notify: false));
    await b.run(b.sync.refresh);
    await a.update();
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 2);
    expect(a.chatPrefs.notify, isFalse);
    await b.undo();
    await a.update();
    expect(a.prefs.getInt('emoji_skin_tone_v1'), 1);
    expect(a.chatPrefs.notify, isFalse);
  });

  test('push-to-talk that goes off elsewhere mutes a call here', () async {
    final a = await computer(
      settings: {
        'voice_prefs_v1:$_me': '{"pushToTalk":true,"pushToTalkKey":65}',
      },
    );
    await a.turnOn(useCopy: true);
    await a.run(() => a.sync.setGroup(SyncGroup.hotkeys, true));
    final call = _FakeCall();
    final b = await computer(call: call);
    await b.turnOn(useCopy: true);
    await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true, useCopy: true));
    await b.update();
    bool active(_Computer c) => c._zone.run(
      () => c.container.read(voicePrefsProvider).pushToTalkActive,
    );
    expect(active(b), isTrue);
    expect(call.micMuted, isFalse);
    expect(b.state.voiceChanges, 1);
    await a.run(
      () => a.container.read(voicePrefsProvider.notifier).setPushToTalk(false),
    );
    await a.run(a.sync.refresh);
    await b.update();
    expect(active(b), isFalse);
    expect(call.micMuted, isTrue);
    final told = b.state.voiceChanges;
    // Switched on again: without the key nobody hears them either.
    await a.run(
      () => a.container.read(voicePrefsProvider.notifier).setPushToTalk(true),
    );
    await a.run(a.sync.refresh);
    await b.update();
    expect(b.state.voiceChanges, told + 1);
    expect(call.micMuted, isFalse);
    // Not in a call, the next one starts muted.
    call.isInCall = false;
    bool muted() =>
        b._zone.run(() => b.container.read(voicePrefsProvider).selfMuted);
    expect(muted(), isFalse);
    await a.run(
      () => a.container.read(voicePrefsProvider.notifier).setPushToTalk(false),
    );
    await a.run(a.sync.refresh);
    await b.update();
    expect(muted(), isTrue);
    expect(b.state.voiceChanges, told + 2);
    // It may be on its way into one.
    expect(call.micMuted, isTrue);
    // Nobody may have read it: said again in the next call, once, also when
    // Hardline was restarted before.
    expect(readVoiceUnseen(b.prefs, _me), isFalse);
    expect(b._zone.run(b.sync.takeVoiceUnseen), isTrue);
    expect(b._zone.run(b.sync.takeVoiceUnseen), isFalse);
    // Unmuted and muted by hand since: that stays.
    final voice = b.container.read(voicePrefsProvider.notifier);
    await b.run(() => voice.setSelfMuted(false));
    await b.run(() => voice.setSelfMuted(true));
    await a.run(
      () => a.container.read(voicePrefsProvider.notifier).setPushToTalk(true),
    );
    await a.run(a.sync.refresh);
    await b.update();
    expect(active(b), isTrue);
    expect(muted(), isTrue);
    // Switched off here since: that is not what sync did.
    await b.run(() => voice.setPushToTalk(false));
    expect(b._zone.run(b.sync.takeVoiceUnseen), isFalse);
  });

  test('a browser leaves the synced hotkeys alone', () async {
    final a = await computer(settings: {'app_hotkeys_v1': '{"x":1}'});
    await a.turnOn(useCopy: true);
    await a.run(() => a.sync.setGroup(SyncGroup.hotkeys, true));
    final copy = jsonEncode(server.data[SyncGroup.hotkeys.type]);
    final b = await computer();
    b.sync.browser = true;
    await b.turnOn(useCopy: true);
    expect(b.state.hasHotkeys, isFalse);
    await b.run(() => b.sync.setGroup(SyncGroup.hotkeys, true, useCopy: false));
    await b.update();
    expect(jsonEncode(server.data[SyncGroup.hotkeys.type]), copy);
  });

  test('a site group an older copy lacks stays switched off', () {
    final id = 'link_previews_v1/builtInGroups/${builtInSiteGroups.first.id}';
    final merge = mergeSettings(
      group: SyncGroup.privacy,
      local: {id: false, 'security_prefs_v1/trustedSites/a.org': 1},
      known: {},
      copy: {'link_previews_v1/normal': const SyncEntry(true, 5)},
      now: 10,
    );
    expect(merge.apply, {'security_prefs_v1/trustedSites/a.org': null});
    expect(merge.copy[id]!.value, isFalse);
  });

  test('what only a newer Hardline knows is not replaced', () {
    final copy = {
      'call_view_v1/layout': const SyncEntry('holodeck', 5000),
      'call_view_v1/hideBars': const SyncEntry(true, 5000),
    };
    final normal = kSyncDefaults['call_view_v1']!['layout'];
    final merge = mergeSettings(
      group: SyncGroup.calls,
      local: {'call_view_v1/layout': normal, 'call_view_v1/hideBars': false},
      known: const {},
      copy: copy,
      now: 9000,
    );
    expect(merge.apply, {'call_view_v1/hideBars': true});
    // Everything is written with the next change here.
    final later = mergeSettings(
      group: SyncGroup.calls,
      local: {'call_view_v1/layout': normal, 'call_view_v1/hideBars': false},
      known: merge.known,
      copy: copy,
      now: 9000,
    );
    expect(later.copy['call_view_v1/layout'], copy['call_view_v1/layout']);
    expect(later.copy['call_view_v1/hideBars']?.time, 9000);
  });

  test('every default reads as itself', () {
    for (final MapEntry(:key, value: fields) in kSyncDefaults.entries) {
      for (final MapEntry(key: field, :value) in fields.entries) {
        final id = '$key/$field';
        if (!SyncGroup.values.any((g) => itemNames(g).contains(id))) continue;
        if (isMapField(id)) continue;
        expect(fingerprint(asRead(id, value)), fingerprint(value), reason: id);
      }
    }
  });

  test('what to sync can be chosen before', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    expect(b.state.groups, SyncGroup.defaults);
    await b.run(() => b.sync.setGroup(SyncGroup.chat, false));
    expect(b.state.on, isFalse);
    expect(b.state.groups, isNot(contains(SyncGroup.chat)));
    await b.turnOn(useCopy: true);
    expect(b.prefs.getInt('emoji_skin_tone_v1'), 2);
  });

  test('says before signing out whether everything arrived', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    await a.chat((p) => p.copyWith(notify: false));
    expect(await a.run(a.sync.flush), isTrue);
    await a.chat((p) => p.copyWith(notify: true));
    server.refuse = Exception('offline');
    expect(await a.run(a.sync.flush), isFalse);
  });

  test('knows what the copy does not have yet', () async {
    bool pending(_Computer c, String user) =>
        StoredSync.read(c.prefs, user)!.pending.isNotEmpty;
    final a = await computer();
    await a.turnOn(useCopy: true);
    await a.run(a.sync.refresh);
    expect(pending(a, _me), isFalse);
    server.refuse = Exception('offline');
    await a.chat((p) => p.copyWith(notify: false));
    await a.run(a.sync.refresh);
    expect(pending(a, _me), isTrue);
    server.refuse = null;
    await a.run(a.sync.refresh);
    expect(pending(a, _me), isFalse);

    // Changed while another account is open.
    a.stop();
    running.remove(a);
    final work = await computer(me: _work, sharing: a);
    await work.chat((p) => p.copyWith(notify: true));
    await work.run(work.sync.refresh);
    expect(pending(work, _me), isTrue);
    expect(work.state.leaderGroups, contains(SyncGroup.privacy));
    expect(work.state.leaderGroups, isNot(contains(SyncGroup.people)));
    expect(work.state.leaderUnsent, isTrue);

    // They are the other account's to send from now on.
    await work.run(() => work.sync.turnOn(useCopy: true, lead: true));
    expect(pending(work, _me), isFalse);
  });

  test('a template switched off stays off when a computer joins', () async {
    String templates(String id, List<String> disabled) => jsonEncode({
      'order': [id],
      'disabled': disabled,
      'imported': [
        {'id': id, 'text': builtInTemplateSources.values.first},
      ],
    });
    final a = await computer(
      settings: {'preview_templates_v1': templates('imported-1', [])},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'preview_templates_v1': templates('imported-2', [
          'imported-2',
          builtInTemplateSources.keys.first,
        ]),
      },
    );
    await b.turnOn(useCopy: true);
    await a.update();
    for (final c in [a, b]) {
      final json = jsonDecode(c.prefs.getString('preview_templates_v1')!);
      expect((json as Map)['disabled'], ['imported-2']);
      expect(json['imported'], hasLength(2));
    }
  });

  test('a problem keeps what there is a copy of', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    server.refuse = Exception('offline');
    await a.chat((p) => p.copyWith(notify: false));
    await a.run(a.sync.refresh);
    expect(a.state.problem, SyncProblem.waiting);
    expect(a.state.copies, contains(SyncGroup.chat));
  });

  test('a message on its way out is no answer from the homeserver', () async {
    final a = await computer(synced: false);
    a._zone.run(() => a.client.onSync.add(SyncUpdate(nextBatch: '')));
    await a.run(a.sync.refresh);
    expect(a.state.ready, isFalse);
    a._zone.run(a.client.synced);
    await a.run(a.sync.refresh);
    expect(a.state.ready, isTrue);
  });

  test('warns of unsent changes only when there are some', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    await a.run(a.sync.flush);
    server.refuse = Exception('offline');
    expect(await a.run(a.sync.flush), isTrue);
    server.refuse = null;

    // One more change while the one before is still on its way.
    server.slow = Completer();
    await a._zone.run(() async {
      final chat = a.container.read(chatPrefsProvider.notifier);
      await chat.setNotify(false);
      await a.sync.refresh();
      await chat.setShowDeleted(false);
      final all = a.sync.flush();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      server.slow!.complete();
      server.slow = null;
      expect(await all, isTrue);
    });
    final b = await computer();
    await b.turnOn(useCopy: true);
    expect(b.chatPrefs.showDeleted, isFalse);
  });

  test('undo keeps what was chosen to sync since', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: true);
    await b.run(() => b.sync.setGroup(SyncGroup.privacy, false));
    await b.undo();
    expect(b.state.on, isFalse);
    expect(b.state.groups, isNot(contains(SyncGroup.privacy)));
  });

  test('a template or preview source nobody here can read is left alone', () {
    for (final (id, value) in [
      (
        'preview_templates_v1/imported/x',
        {'id': 'x', 'text': '{"hardline_preview":9}'},
      ),
      ('link_previews_v1/builtInGroups/future', true),
    ]) {
      expect(asRead(id, value), isNull, reason: id);
    }
    expect(asRead('link_previews_v1/normal', 'telepathy'), 'homeserver');
    expect(asRead('link_previews_v1/mySites/a.org', 'block'), 'block');
  });

  test('a copy of nothing that is synced here is not asked about', () async {
    final a = await computer();
    for (final group in SyncGroup.values) {
      await a.run(() => a.sync.setGroup(group, group == SyncGroup.hotkeys));
    }
    await a.turnOn(useCopy: true);
    expect(server.data.keys, [SyncGroup.hotkeys.type]);
    final b = await computer();
    await b.update();
    expect(b.state.hasCopy, isTrue);
    expect(b.state.ask, isFalse);
  });

  test('an undo waiting for the homeserver is in sight', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 2});
    await b.turnOn(useCopy: false);
    await b._zone.run(() async {
      final undo = b.sync.undo(b.state.undo!.id);
      expect(b.state.undoing, isTrue);
      expect(await undo, isTrue);
    });
    expect(b.state.undoing, isFalse);
    expect(b.state.canUndo, isFalse);
  });

  test(
    'the account that led is gone from the settings once signed out',
    () async {
      final a = await computer();
      await a.turnOn(useCopy: true);
      final work = await computer(me: _work, sharing: a);
      final registry = work.container.read(accountRegistryProvider.notifier);
      await work.run(() async {
        for (final user in [_me, _work]) {
          await registry.upsert(
            AccountEntry(storageKey: user, userId: user, homeserver: ''),
          );
        }
      });
      await work.run(work.sync.refresh);
      expect(work.state.leader, _me);
      await work.run(() async {
        await deleteAccountSettings(work.prefs, _me);
        await registry.remove(_me);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      expect(work.state.leader, isNull);
    },
  );

  test('after new account keys the other settings are asked about', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 2});
    await a.turnOn(useCopy: true);
    a.stop();
    running.remove(a);
    final b = await computer(key: 8, settings: {'emoji_skin_tone_v1': 4});
    await b.turnOn(useCopy: true);

    final again = await computer(key: 8, sharing: a);
    expect(again.prefs.getInt('emoji_skin_tone_v1'), 2);
    expect(again.state.on, isFalse);
    expect(again.state.ask, isTrue);
    expect(again.state.newKeys, isTrue);
    await again.run(() => again.sync.turnOn(useCopy: true, asked: true));
    expect(again.prefs.getInt('emoji_skin_tone_v1'), 4);
    expect(again.state.ask, isFalse);
    await again.undo();
    expect(again.prefs.getInt('emoji_skin_tone_v1'), 2);
    expect(again.state.ask, isFalse);
  });

  test('the first with new account keys goes on as before', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 2});
    await a.turnOn(useCopy: true);
    a.stop();
    running.remove(a);
    final again = await computer(key: 8, sharing: a);
    await again.run(again.sync.refresh);
    expect(again.state.on, isTrue);
    expect(server.data[SyncGroup.chat.type]!['key'], 'key8');
  });

  test('a copy deleted while it was asked about is not made again', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 4});
    expect(b.state.ask, isTrue);
    await a.run(a.sync.deleteCopy);
    await b.update();
    await expectLater(
      b.run(() => b.sync.turnOn(useCopy: true, asked: true)),
      throwsA(isA<SyncCopyGone>()),
    );
    expect(b.state.on, isFalse);
    expect(b.state.hasCopy, isFalse);
  });

  test('a new copy after a deletion is asked about', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.run(a.sync.deleteCopy);
    await b.update();
    expect(b.state.stopped, isTrue);
    expect(b.state.ask, isFalse);
    expect(a.state.stopped, isFalse);

    await a.run(() => a.prefs.setInt('emoji_skin_tone_v1', 3));
    await a.turnOn(useCopy: true);
    await b.update();
    expect(b.state.ask, isTrue);
    expect(b.state.again, isTrue);
    // No is an answer.
    await b.run(b.sync.turnOff);
    await b.update();
    expect(b.state.ask, isFalse);

    // Switched off by hand later, it did not end by itself.
    await b.turnOn(useCopy: true);
    await b.run(b.sync.turnOff);
    expect(b.state.stopped, isFalse);
  });

  test('the last change is one of what is synced here', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    expect(b.state.changedAt, isNotNull);
    for (final group in SyncGroup.values) {
      await b.run(() => b.sync.setGroup(group, false));
    }
    expect(b.state.changedAt, isNull);
  });

  test('knows what joining removes and combines', () async {
    Map<String, Object> pinned(String room, String theme) => {
      'pinned_dms_v1:$_me': [room],
      'theme_library_v1': jsonEncode({
        'entries': [
          {'id': theme, 'name': theme},
        ],
      }),
    };
    final a = await computer(settings: pinned('!a:o', 'a'));
    await a.turnOn(useCopy: true);
    final fresh = await computer();
    await fresh.run(fresh.sync.differs);
    final all = SyncGroup.values.toSet();
    final none = fresh.sync.joins(all);
    expect(none.here, isEmpty);
    expect(none.added, isEmpty);
    expect(none.there, {'pinned_dms_v1/entries'});
    expect(none.taken, {'theme_library_v1/entries'});
    expect(fresh.sync.replacesOwn(all), isFalse);
    expect(fresh.sync.replaces(all), {SyncGroup.people});
    // A picture of its own stays here, and is not said to go.
    final d = await computer(
      settings: {
        'chat_backgrounds_v1': jsonEncode({
          'overrides': {
            '!x:o': {'kind': 'image', 'image': '/home/me/x.png'},
          },
        }),
      },
    );
    await d.run(d.sync.differs);
    expect(d.sync.joins(all).here, isEmpty);
    // The same but for a theme of its own: that goes to the others.
    final c = await computer(settings: pinned('!a:o', 'a'));
    expect(await c.run(c.sync.differs), isFalse);
    await c.run(
      () => c.prefs.setString(
        'theme_library_v1',
        jsonEncode({
          'entries': [
            {'id': 'a', 'name': 'a'},
            {'id': 'c', 'name': 'c'},
          ],
        }),
      ),
    );
    expect(await c.run(c.sync.differs), isTrue);
    final b = await computer(settings: pinned('!b:o', 'b'));
    await b.run(b.sync.differs);
    final some = b.sync.joins(all);
    expect(some.here, {'pinned_dms_v1/entries'});
    expect(b.sync.replacesOwn(all), isTrue);
    expect(b.sync.replacesOwn({SyncGroup.appearance}), isFalse);
    expect(some.added, {'theme_library_v1/entries'});
    expect(b.sync.joins({SyncGroup.chat}).here, isEmpty);
  });

  test('nothing stored while the settings are read goes missing', () async {
    final a = await computer();
    _StorePerComputer.onRead = () async {
      _StorePerComputer.onRead = null;
      await a.prefs.setString('quiet_hours_claim_v1', 'online');
    };
    addTearDown(() => _StorePerComputer.onRead = null);
    await a.run(a.sync.refresh);
    expect(a.prefs.getString('quiet_hours_claim_v1'), 'online');
  });

  test('hearing of a deletion and the next copy at once asks', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer();
    await b.turnOn(useCopy: true);
    await a.run(a.sync.deleteCopy);
    await a.turnOn(useCopy: true);
    await b.update();
    expect(b.state.on, isFalse);
    expect(b.state.ask, isTrue);
  });

  test('an entry only a newer Hardline can read is left alone', () {
    const id = 'security_prefs_v1/trustedSites/a.org';
    const copy = {
      id: SyncEntry({'since': 1}, 5),
    };
    var merge = mergeSettings(
      group: SyncGroup.privacy,
      local: const {id: 1},
      known: const {},
      copy: copy,
      now: 9,
    );
    merge = mergeSettings(
      group: SyncGroup.privacy,
      local: const {id: 1},
      known: noteChanges(local: const {id: 1}, known: merge.known, now: 10),
      copy: copy,
      now: 11,
    );
    expect(merge.upload, isFalse);
    expect(merge.apply, isEmpty);
  });

  test('joining again keeps what somebody made and deleted elsewhere', () {
    const id = 'theme_library_v1/entries/mine';
    final theme = {'id': 'mine', 'name': 'Mine'};
    final merge = mergeSettings(
      group: SyncGroup.appearance,
      local: {id: theme},
      known: const {},
      copy: const {id: SyncEntry(null, 5)},
      now: 9,
    );
    expect(merge.apply, isEmpty);
    expect(merge.copy[id]?.value, theme);
    expect(merge.copy[id]?.time, 9);
  });

  test('choosing what to sync is no answer to whether', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 4});
    await b.run(() => b.sync.setGroup(SyncGroup.privacy, false));
    expect(b.state.ask, isTrue);
    b.stop();
    running.remove(b);
    final later = await computer(sharing: b);
    expect(later.state.ask, isTrue);
    expect(later.state.groups, isNot(contains(SyncGroup.privacy)));
    await later.run(later.sync.turnOff);
    expect(later.state.ask, isFalse);
  });

  test('a list of accounts read again leaves no old setting behind', () async {
    final a = await computer();
    expect(a.chatPrefs.notify, isTrue);
    await a.run(() async {
      // Another window, straight into the file.
      await SharedPreferencesStorePlatform.instance.setValue(
        'String',
        'flutter.chat_prefs_v1',
        jsonEncode({'notify': false}),
      );
      await reloadPrefs(a.prefs);
      await Future<void>.delayed(Duration.zero);
    });
    expect(a.chatPrefs.notify, isFalse);
  });

  test('a window in front takes in what another one stored', () async {
    final a = await computer();
    expect(a.chatPrefs.notify, isTrue);
    await a.run(() async {
      await SharedPreferencesStorePlatform.instance.setValue(
        'String',
        'flutter.chat_prefs_v1',
        jsonEncode({'notify': false}),
      );
      await a.sync.takeInElsewhere();
    });
    expect(a.chatPrefs.notify, isFalse);
  });

  test('what is open in one window stays so in the other', () async {
    final a = await computer();
    final shell = a.container.listen(shellPrefsProvider, (_, _) {});
    expect(shell.read().sideCardOpen, isFalse);
    expect(shell.read().showForYou, isTrue);
    await a.run(() async {
      await SharedPreferencesStorePlatform.instance.setValue(
        'String',
        'flutter.shell_prefs_v1',
        jsonEncode({'sideCardOpen': true, 'showForYou': false}),
      );
      await a.sync.takeInElsewhere();
    });
    expect(shell.read().sideCardOpen, isFalse);
    expect(shell.read().showForYou, isFalse);
  });

  test('what joining adds elsewhere can be taken back', () async {
    final a = await computer();
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {
        'link_previews_v1': jsonEncode({
          'groups': [
            {
              'id': 'mine',
              'name': 'Mine',
              'enabled': true,
              'allow': ['a.org'],
            },
          ],
        }),
      },
    );
    await b.turnOn(useCopy: true);
    await a.update();
    expect(a.prefs.getString('link_previews_v1'), contains('a.org'));
    expect(b.state.canUndo, isTrue);
    await b.undo();
    await a.update();
    expect(
      a.prefs.getString('link_previews_v1') ?? '',
      isNot(contains('a.org')),
    );
  });

  test('a change nobody got round to noting counts as not sent', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(settings: {'emoji_skin_tone_v1': 1});
    await b.turnOn(useCopy: true);
    await b.run(() => b.sync.setGroup(SyncGroup.chat, false));
    await b.run(
      () => b.container.read(chatPrefsProvider.notifier).setNotify(false),
    );
    final undo = await b.run(
      () => b.sync.setGroup(SyncGroup.chat, true, useCopy: false),
    );
    await b._zone.run(() async {
      final answer = server.slow = Completer();
      // Holds up everything after it.
      final undoing = b.sync.undo(undo!);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await b.container.read(voicePrefsProvider.notifier).setCallSounds(false);
      final sent = await b.sync.flush();
      answer.complete();
      server.slow = null;
      await undoing;
      expect(sent, isFalse);
      expect(await b.sync.flush(), isTrue);
    });
  });

  test('a site group that comes with an update is nobody\'s change', () {
    final id = 'link_previews_v1/builtInGroups/${builtInSiteGroups.first.id}';
    final known = {'x': KnownItem(fingerprint(1), 5)};
    Map<String, KnownItem> note(bool on) =>
        noteChanges(local: {'x': 1, id: on}, known: known, now: 100);
    expect(note(builtInSiteGroups.first.enabled), known);
    // Switched since.
    expect(note(!builtInSiteGroups.first.enabled)[id]?.time, 100);
  });

  test('the order of site groups leaves out what is in its place', () async {
    Future<Object?> order(List<SiteGroup> groups) async {
      SharedPreferences.setMockInitialValues({
        'link_previews_v1': jsonEncode(
          LinkPreviewPrefs(groups: groups).toJson(),
        ),
      });
      SharedPreferences.resetStatic();
      return readSyncItems(
        await SharedPreferences.getInstance(),
        SyncGroup.privacy,
        _me,
      )['link_previews_v1/groupOrder'];
    }

    const mine = SiteGroup(id: 'mine', name: 'Mine');
    final [first, second, ...rest] = builtInSiteGroups;
    expect(await order(builtInSiteGroups), isEmpty);
    expect(await order([mine, ...builtInSiteGroups]), ['mine']);
    // One that is not stored yet goes last: the same as before the update.
    expect(await order([mine, first, second]), ['mine']);
    expect(await order([second, first, ...rest]), [second.id]);
  });

  test('undo leaves an account alone that stopped syncing since', () async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
    final prefs = await SharedPreferences.getInstance();
    const other = '@other:x';
    final known = {
      SyncGroup.chat: {'x': const KnownItem('1', 1)},
    };
    final before = StoredSync(
      on: true,
      groups: const {SyncGroup.chat},
      leads: true,
      taken: const {SyncGroup.chat},
      known: known,
    );
    await before.save(prefs, other);
    await writeSyncOwner(prefs, other);
    final memory = readSyncMemory(prefs);

    await takeSyncLead(prefs, _me);
    restoreSyncMemory(prefs, memory, _me);
    expect(readSyncOwner(prefs), other);
    expect(StoredSync.read(prefs, other)?.known[SyncGroup.chat], isNotEmpty);
    expect(StoredSync.read(prefs, other)?.leads, isTrue);

    await takeSyncLead(prefs, _me);
    await StoredSync.read(prefs, other)!.copyWith(on: false).save(prefs, other);
    restoreSyncMemory(prefs, memory, _me);
    expect(readSyncOwner(prefs), isNull);
    expect(StoredSync.read(prefs, other)?.on, isFalse);
  });

  test('entries arrive where the field was left out for being empty', () async {
    final a = await computer(
      settings: {'security_prefs_v1': '{"trustedSites":{"a.org":1}}'},
    );
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {'security_prefs_v1': '{"confirmLinks":true}'},
    );
    await b.turnOn(useCopy: true);
    expect(b.state.problem, isNull);
    expect(b.prefs.getString('security_prefs_v1'), contains('a.org'));
  });

  test('settings that replace the copy without a connection wait', () async {
    final a = await computer(settings: {'emoji_skin_tone_v1': 1});
    await a.turnOn(useCopy: true);
    final b = await computer(
      settings: {'emoji_skin_tone_v1': 2},
      synced: false,
    );
    // Whether there is a copy is not known before the homeserver answers.
    final waits = throwsA(isA<SyncNotReady>());
    await expectLater(b.run(b.sync.differs), waits);
    await expectLater(b.turnOn(useCopy: true), waits);
    expect(b.state.on, isFalse);
    b.client.synced();
    server.refuse = Exception('offline');
    await b.turnOn(useCopy: false);
    expect(b.state.problem, SyncProblem.waiting);
    expect(await b.run(b.sync.flush), isFalse);
    server.refuse = null;
    expect(await b.run(b.sync.flush), isTrue);
  });
}
