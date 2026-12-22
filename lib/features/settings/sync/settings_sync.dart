// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Keeps the settings of one account the same on all its computers.
///
/// The copy lives in the account's data on its homeserver, one encrypted
/// piece per [SyncGroup]. The key is derived from the account's self-signing
/// key, which every verified session holds and the homeserver never sees, so
/// there is no other password to choose and a session nobody verified gets
/// nothing.
///
/// Account data has no "only if unchanged", so two computers writing at once
/// can overwrite each other. That heals itself: the one whose change was
/// lost sees the copy without it and writes it again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/login_state_provider.dart';
import '../../accounts/account_settings_store.dart' show openBytes, sealBytes;
import '../../accounts/account_windows.dart';
import '../encryption/encryption_status.dart';
import '../transfer/settings_transfer.dart';
import 'sync_items.dart';
import 'sync_merge.dart';
import 'sync_store.dart';

/// Says that the copy was deleted on purpose, so that the other computers
/// stop instead of writing it again.
const kSyncDeletedType = 'org.hardline.settings_sync.deleted';

/// What encrypts the copy, and the public key that tells which key it was.
@immutable
class SyncKey {
  const SyncKey(this.id, this.secret);

  final String id;
  final Uint8List secret;

  /// HKDF-SHA256 with [type] as its purpose: the signing key itself never
  /// encrypts anything, and each group has a key of its own.
  Uint8List forType(String type) {
    final extracted = Hmac(sha256, Uint8List(32)).convert(secret).bytes;
    return Uint8List.fromList(
      Hmac(sha256, extracted).convert([...utf8.encode(type), 1]).bytes,
    );
  }
}

/// The key of [Client]'s account; null in a session that is not verified.
Future<SyncKey?> _keyOf(Client client) async {
  final encryption = client.encryption;
  if (encryption == null || client.isUnknownSession) return null;
  final id = client.userDeviceKeys[client.userID]?.selfSigningKey?.publicKey;
  final secret = await encryption.ssss.getCached(
    EventTypes.CrossSigningSelfSigning,
  );
  if (id == null || secret == null) return null;
  return SyncKey(id, base64Decode(base64.normalize(secret)));
}

/// Where the key comes from, for a test to stand in for.
final settingsSyncKeyProvider = Provider<Future<SyncKey?> Function(Client)>(
  (ref) => _keyOf,
);

enum SyncProblem {
  /// The homeserver could not be reached; tried again by itself.
  waiting,

  /// The homeserver said no, for example because the copy is too large.
  refused,
}

@immutable
class SettingsSyncState {
  const SettingsSyncState({
    this.verified = false,
    this.on = false,
    this.groups = const {},
    this.peopleOnly,
    this.changedAt,
    this.changedBy,
    this.problem,
    this.ask = false,
  });

  /// Whether this session has the key at all.
  final bool verified;
  final bool on;
  final Set<SyncGroup> groups;

  /// The other account whose settings this computer follows. This one then
  /// syncs [SyncGroup.people] alone.
  final String? peopleOnly;

  final DateTime? changedAt;

  /// The name of the session that last wrote the copy.
  final String? changedBy;
  final SyncProblem? problem;

  /// There is a synced copy, and nobody has said yet whether to use it here.
  final bool ask;

  @override
  bool operator ==(Object other) =>
      other is SettingsSyncState &&
      other.verified == verified &&
      other.on == on &&
      setEquals(other.groups, groups) &&
      other.peopleOnly == peopleOnly &&
      other.changedAt == changedAt &&
      other.changedBy == changedBy &&
      other.problem == problem &&
      other.ask == ask;

  @override
  int get hashCode => Object.hash(
    verified,
    on,
    Object.hashAllUnordered(groups),
    peopleOnly,
    changedAt,
    changedBy,
    problem,
    ask,
  );
}

class SettingsSync extends Notifier<SettingsSyncState> {
  /// Long enough for a slider to come to rest.
  static const changeDelay = Duration(seconds: 3);
  static const _firstRetry = Duration(minutes: 1);
  static const _lastRetry = Duration(minutes: 30);

  final _listening = <ProviderSubscription<Object?>>[];
  Timer? _soon;
  Timer? _retry;
  Duration _retryIn = _firstRetry;

  /// Runs one at a time: each reads what the one before stored.
  Future<void> _queue = Future.value();

  /// This computer's settings from before the synced ones came, for undo.
  Map<String, Object?>? _before;

  /// Counts builds, so that work begun for another account stops.
  int _generation = 0;

  late Client _client;
  late SharedPreferences _prefs;

  @override
  SettingsSyncState build() {
    _generation++;
    _before = null;
    _client = ref.watch(clientProvider);
    _prefs = ref.watch(prefsProvider);
    ref.onDispose(() {
      _generation++;
      _soon?.cancel();
      _retry?.cancel();
      _stopListening();
    });
    if (!ref.watch(isLoggedInProvider) || _client.userID == null) {
      return const SettingsSyncState();
    }
    final syncs = _client.onSync.stream.listen((update) {
      final data = update.accountData ?? const <BasicEvent>[];
      if (data.any((e) => e.type.startsWith('org.hardline.settings_sync.'))) {
        _schedule();
      }
    });
    ref.onDispose(syncs.cancel);
    // The key arrives when the session is verified, long after the login.
    ref.listen(
      encryptionStatusProvider.select((s) => s.value?.isComplete ?? false),
      (_, _) => _schedule(),
    );
    _schedule(Duration.zero);
    return const SettingsSyncState();
  }

  String get _userId => _client.userID!;

  void _schedule([Duration delay = const Duration(milliseconds: 200)]) {
    _soon?.cancel();
    _soon = Timer(delay, () => unawaited(refresh()));
  }

  void _listenToSettings() {
    if (_listening.isNotEmpty) return;
    for (final reader in {
      for (final key in kSyncedKeys) ...settingReaders(key),
    }) {
      _listening.add(
        ref.listen(
          reader as ProviderListenable<Object?>,
          (_, _) => _schedule(changeDelay),
        ),
      );
    }
  }

  void _stopListening() {
    for (final subscription in _listening) {
      subscription.close();
    }
    _listening.clear();
  }

  /// Compares with the synced copy now and brings both sides up to date.
  Future<void> refresh() => _run((key) => _compare(key));

  /// Whether switching sync on needs an answer first: there is a copy, and
  /// it is not what this computer has.
  Future<bool> differs() async {
    final key = await ref.read(settingsSyncKeyProvider)(_client);
    if (key == null) return false;
    for (final group in _allowed(_defaultGroups)) {
      final copy = _readCopy(group, key)?.items ?? const {};
      final merge = mergeSettings(
        group: group,
        local: _local(group, copy.keys),
        known: const {},
        copy: copy,
        now: _now(),
      );
      if (merge.apply.isNotEmpty) return true;
    }
    return false;
  }

  /// Switches sync on here. With [useCopy] the synced settings replace this
  /// computer's, otherwise the other way round.
  Future<void> turnOn({required bool useCopy}) => _run((key) async {
    if (key == null) return;
    await _prefs.reload();
    if (readSyncOwner(_prefs) == null) await writeSyncOwner(_prefs, _userId);
    var stored = StoredSync(
      on: true,
      groups: _defaultGroups,
      seenDeletion: _deletion,
    );
    _before = useCopy ? _snapshot() : null;
    if (!useCopy) {
      final replaced = <SyncGroup, SyncMerge>{};
      for (final group in _allowed(stored.groups)) {
        final copy = _readCopy(group, key)?.items ?? const {};
        replaced[group] = replaceCopy(
          local: _local(group, copy.keys),
          copy: copy,
          now: _now(),
        );
      }
      stored = stored.copyWith(
        known: {for (final e in replaced.entries) e.key: e.value.known},
      );
      await stored.save(_prefs, _userId);
      for (final MapEntry(key: group, value: merge) in replaced.entries) {
        await _upload(group, merge.copy, key);
      }
    } else {
      await stored.save(_prefs, _userId);
    }
    await _compare(key);
  });

  /// Stops here; the copy and the other computers go on.
  Future<void> turnOff() => _run((key) async {
    await _stop();
    await _compare(key);
  });

  /// Takes back [turnOn] with the synced settings: this computer's own come
  /// back, and sync is off.
  Future<void> undo() => _run((key) async {
    final before = _before;
    if (before == null) return;
    await _stop();
    final file = <String>{};
    for (final MapEntry(key: name, :value) in before.entries) {
      if (_print(name) == fingerprint(value)) continue;
      writePref(_prefs, name, value);
      file.add(name);
    }
    reloadSettings(file, ref.invalidate);
    _before = null;
    await _compare(key);
  });

  bool get canUndo => _before != null;

  Future<void> setGroup(SyncGroup group, bool on) => _run((key) async {
    final stored = StoredSync.read(_prefs, _userId);
    if (stored == null || !stored.on) return;
    await stored
        .copyWith(
          groups: on
              ? {...stored.groups, group}
              : stored.groups.difference({group}),
          // Forgotten either way: joining in again starts from the copy.
          known: {...stored.known}..remove(group),
        )
        .save(_prefs, _userId);
    await _compare(key);
  });

  /// Deletes the copy from the homeserver and switches sync off on every
  /// computer. Throws when the homeserver does not take it.
  Future<void> deleteCopy() async {
    Object? failure;
    await _run((key) async {
      final id = List.generate(
        4,
        (_) => Random.secure().nextInt(1 << 30).toRadixString(36),
      ).join();
      try {
        // The notice first, so that nobody writes the copy back meanwhile.
        await _put(kSyncDeletedType, {'id': id});
        await _stop();
        for (final group in SyncGroup.values) {
          if (_client.accountData[group.type]?.content.isNotEmpty ?? false) {
            await _put(group.type, {});
          }
        }
      } catch (error) {
        failure = error;
      }
      await _compare(key);
    });
    if (failure case final error?) throw error;
  }

  Future<void> _run(Future<void> Function(SyncKey? key) work) {
    final generation = _generation;
    return _queue = _queue.then((_) async {
      if (generation != _generation) return;
      try {
        final key = await ref.read(settingsSyncKeyProvider)(_client);
        if (generation != _generation) return;
        await work(key);
        _retry?.cancel();
        _retryIn = _firstRetry;
      } catch (error) {
        if (generation != _generation) return;
        debugPrint('Could not sync the settings: $error');
        final problem =
            error is MatrixException &&
                const {
                  'M_TOO_LARGE',
                  'M_FORBIDDEN',
                  'M_BAD_JSON',
                }.contains(error.errcode)
            ? SyncProblem.refused
            : SyncProblem.waiting;
        _show(problem: problem, verified: state.verified);
        _retry?.cancel();
        _retry = Timer(_retryIn, () => unawaited(refresh()));
        _retryIn = Duration(
          microseconds: min(
            _retryIn.inMicroseconds * 2,
            _lastRetry.inMicroseconds,
          ),
        );
      }
    });
  }

  Future<void> _compare(SyncKey? key) async {
    final generation = _generation;
    // Another window may have changed something.
    await _prefs.reload();
    if (generation != _generation) return;
    // Read again every time: signing out removes it, and with it any say
    // over what the other computers show.
    var stored = StoredSync.read(_prefs, _userId);
    if (stored != null && stored.on && _deletion != stored.seenDeletion) {
      await _stop();
      stored = StoredSync.read(_prefs, _userId);
    }
    if (stored == null || !stored.on || key == null) {
      _stopListening();
      _show(verified: key != null, key: key);
      return;
    }
    _listenToSettings();
    var current = stored;
    for (final group in _allowed(stored.groups)) {
      final content = _client.accountData[group.type]?.content;
      // Written by a newer Hardline in a way this one cannot read.
      if (content?['v'] case final int v when v > 1) continue;
      final copy = _readCopy(group, key)?.items ?? const {};
      final known = current.known[group] ?? const {};
      final merge = mergeSettings(
        group: group,
        local: _local(group, [...copy.keys, ...known.keys]),
        known: known,
        copy: copy,
        now: _now(),
      );
      var nextKnown = merge.known;
      if (merge.apply.isNotEmpty) {
        final written = writeSyncItems(_prefs, merge.apply, _userId);
        reloadSettings(written, ref.invalidate);
        // A controller may store what it read in its own way, a theme
        // library with this version's built-in themes for one. That is not
        // a change to send back.
        for (final key in written) {
          for (final reader in settingReaders(key)) {
            ref.read(reader as ProviderListenable<Object?>);
          }
        }
        final settled = _local(group, nextKnown.keys);
        nextKnown = {
          for (final MapEntry(key: id, :value) in nextKnown.entries)
            id: merge.apply.containsKey(id) && settled.containsKey(id)
                ? KnownItem(fingerprint(settled[id]), value.time)
                : value,
        };
      }
      current = current.copyWith(known: {...current.known, group: nextKnown});
      // Before the upload: should it fail, the times stay as they are now.
      await current.save(_prefs, _userId);
      if (generation != _generation) return;
      if (merge.upload) await _upload(group, merge.copy, key);
      if (generation != _generation) return;
      // Signed out or switched off while the request was on its way.
      if (!(StoredSync.read(_prefs, _userId)?.on ?? false)) return;
    }
    _show(verified: true, key: key);
  }

  void _show({required bool verified, SyncKey? key, SyncProblem? problem}) {
    final stored = StoredSync.read(_prefs, _userId);
    final owner = readSyncOwner(_prefs);
    final others = owner != null && owner != _userId;
    SyncedCopy? latest;
    if (key != null) {
      for (final group in SyncGroup.values) {
        final copy = _readCopy(group, key);
        if (copy != null && copy.at > (latest?.at ?? 0)) latest = copy;
      }
    }
    final device = latest?.device;
    state = SettingsSyncState(
      verified: verified,
      on: stored?.on ?? false,
      groups: stored?.groups ?? const {},
      peopleOnly: others ? owner : null,
      changedAt: latest == null
          ? (problem == null ? null : state.changedAt)
          : DateTime.fromMillisecondsSinceEpoch(latest.at),
      changedBy: latest == null
          ? (problem == null ? null : state.changedBy)
          : _client
                .userDeviceKeys[_userId]
                ?.deviceKeys[device]
                ?.deviceDisplayName,
      problem: problem,
      ask:
          verified &&
          stored == null &&
          latest != null &&
          !others &&
          !ref.read(isAccountWindowProvider),
    );
  }

  Future<void> _stop() async {
    _stopListening();
    await StoredSync(on: false, seenDeletion: _deletion).save(_prefs, _userId);
    if (readSyncOwner(_prefs) == _userId) await writeSyncOwner(_prefs, null);
  }

  static final _defaultGroups = {
    for (final group in SyncGroup.values)
      if (group.onByDefault) group,
  };

  Set<SyncGroup> _allowed(Set<SyncGroup> groups) {
    final owner = readSyncOwner(_prefs);
    return owner == null || owner == _userId
        ? groups
        : groups.intersection({SyncGroup.people});
  }

  Map<String, Object?> _local(SyncGroup group, Iterable<String> ids) =>
      readSyncItems(_prefs, group, _userId, alsoEntries: ids);

  Map<String, Object?> _snapshot() => {
    for (final key in kSyncedKeys)
      storedKey(key, _userId): _prefs.get(storedKey(key, _userId)),
  };

  String _print(String name) => fingerprint(_prefs.get(name));

  String? get _deletion =>
      _client.accountData[kSyncDeletedType]?.content.tryGet<String>('id');

  int _now() => DateTime.now().millisecondsSinceEpoch;

  final _decrypted = <SyncGroup, (Map<String, Object?>, String, SyncedCopy?)>{};

  /// Null when there is none, or none this key opens: after the account's
  /// keys were made anew, the old copy is of no use to anybody.
  SyncedCopy? _readCopy(SyncGroup group, SyncKey key) {
    final content = _client.accountData[group.type]?.content;
    if (content == null || content['key'] != key.id) return null;
    if (_decrypted[group] case (
      final seen,
      final id,
      final copy,
    ) when identical(seen, content) && id == key.id) {
      return copy;
    }
    SyncedCopy? copy;
    try {
      final sealed = base64Decode(content['data']! as String);
      copy = decodeCopy(
        utf8.decode(openBytes(key.forType(group.type), sealed)),
      );
    } catch (error) {
      debugPrint('Ignoring an unreadable synced copy: $error');
    }
    _decrypted[group] = (content, key.id, copy);
    return copy;
  }

  Future<void> _upload(
    SyncGroup group,
    Map<String, SyncEntry> items,
    SyncKey key,
  ) async {
    final text = encodeCopy(items, at: _now(), device: _client.deviceID);
    await _put(group.type, {
      'v': 1,
      'key': key.id,
      'data': base64Encode(
        sealBytes(key.forType(group.type), utf8.encode(text)),
      ),
    });
  }

  Future<void> _put(String type, Map<String, Object?> content) async {
    final client = _client;
    await client.setAccountData(client.userID!, type, content);
    // Until it comes back down sync, so that the next comparison does not
    // find the old copy and send the same again.
    client.accountData[type] = BasicEvent(type: type, content: content);
  }
}

final settingsSyncProvider = NotifierProvider<SettingsSync, SettingsSyncState>(
  SettingsSync.new,
);
