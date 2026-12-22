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
import 'package:flutter/widgets.dart' show AppLifecycleListener;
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

  /// A newer Hardline wrote settings this one cannot read.
  outdated,
}

@immutable
class SettingsSyncState {
  const SettingsSyncState({
    this.verified = false,
    this.on = false,
    this.groups = const {},
    this.peopleOnly = false,
    this.leader,
    this.hasCopy = false,
    this.changedAt,
    this.changedBy,
    this.problem,
    this.ask = false,
  });

  /// Whether this session has the key at all.
  final bool verified;
  final bool on;
  final Set<SyncGroup> groups;

  /// The settings all accounts here share do not follow this one, which
  /// syncs [SyncGroup.people] alone.
  final bool peopleOnly;

  /// The other account they follow, if any.
  final String? leader;

  /// Whether the homeserver has anything to delete, sync on or not.
  final bool hasCopy;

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
      other.leader == leader &&
      other.hasCopy == hasCopy &&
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
    leader,
    hasCopy,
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

  /// Takes back the last [turnOn] or [setGroup].
  Future<void> Function(SyncKey key)? _undo;

  /// Whether nothing had been chosen here when the account was opened. Not
  /// asked later: signing out forgets the choice a moment before the end.
  bool _mayAsk = false;

  /// Counts builds, so that work begun for another account stops.
  int _generation = 0;

  late Client _client;
  late SharedPreferences _prefs;

  @override
  SettingsSyncState build() {
    _generation++;
    _undo = null;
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
    _mayAsk = StoredSync.read(_prefs, _userId) == null;
    var fresh = _isFresh;
    final syncs = _client.onSync.stream.listen((update) {
      final data = update.accountData ?? const <BasicEvent>[];
      if (!fresh ||
          data.any((e) => e.type.startsWith('org.hardline.settings_sync.'))) {
        _schedule();
      }
      fresh = _isFresh;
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

  /// Whether the account data is from this session. What was stored at the
  /// end of the last one can be long out of date, and writing back from it
  /// would undo what other computers did since, a deletion included.
  bool get _isFresh =>
      _client.prevBatch != null && _client.onSync.value != null;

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
  /// it is not what this computer has. [lead] as for [turnOn].
  Future<bool> differs({bool lead = false}) async {
    final key = await ref.read(settingsSyncKeyProvider)(_client);
    if (key == null) return false;
    return _allowed(
      _groups,
      lead: lead,
    ).any((group) => _joining(group, key).apply.isNotEmpty);
  }

  /// What starting to sync [group] with its copy comes to.
  SyncMerge _joining(SyncGroup group, SyncKey key) {
    final copy = _tooNew(group) ? null : _readCopy(group, key)?.items;
    return mergeSettings(
      group: group,
      local: copy == null ? const {} : _local(group, copy.keys),
      known: const {},
      copy: copy ?? const {},
      now: _now(),
    );
  }

  /// Switches sync on here. With [useCopy] the synced settings replace this
  /// computer's, otherwise the other way round. With [lead] the settings all
  /// accounts here share follow this account even if they followed another.
  Future<void> turnOn({required bool useCopy, bool lead = false}) => _run((
    key,
  ) async {
    if (key == null) return;
    await _reload();
    final memory = readSyncMemory(_prefs);
    final settings = _snapshot();
    final groups = _groups;
    final copies = {
      if (!useCopy)
        for (final group in _allowed(groups, lead: lead))
          if (!_tooNew(group)) group: _readCopy(group, key)?.items ?? const {},
    };
    final leads = lead || readSyncOwner(_prefs) == null;
    if (leads) await takeSyncLead(_prefs, _userId);
    await StoredSync(
      on: true,
      groups: groups,
      leads: leads,
      seenDeletion: _deletion,
      known: {
        for (final MapEntry(key: group, value: copy) in copies.entries)
          group: claimSettings(
            local: _local(group, copy.keys),
            copy: copy,
            now: _now(),
          ),
      },
    ).save(_prefs, _userId);
    _undo = (key) async {
      for (final MapEntry(key: group, value: old) in copies.entries) {
        final current = _readCopy(group, key)?.items ?? const {};
        if (old.isEmpty || current.isEmpty) continue;
        await _upload(
          group,
          restoreCopy(old: old, current: current, now: _now()),
          key,
        );
      }
      _putBack(settings, memory);
    };
    _show(verified: true, key: key);
    await _compare(key);
  });

  /// Stops here; the copy and the other computers go on.
  Future<void> turnOff() => _run((key) async {
    _undo = null;
    await _stop();
    await _compare(key);
  });

  bool get canUndo => _undo != null;

  /// Takes back the last [turnOn], on the other computers too where it
  /// changed them, or the last [setGroup]. Throws when the homeserver has to
  /// know and cannot be reached.
  Future<void> undo() => _orThrow((key) async {
    final undo = _undo;
    if (undo == null || key == null) return;
    await undo(key);
    _undo = null;
  });

  void _putBack(Map<String, Object?> settings, Map<String, Object?> memory) {
    _stopListening();
    final changed = <String>{};
    for (final MapEntry(key: name, :value) in settings.entries) {
      if (fingerprint(_prefs.get(name)) == fingerprint(value)) continue;
      writePref(_prefs, name, value);
      changed.add(name);
    }
    restoreSyncMemory(_prefs, memory);
    if (StoredSync.read(_prefs, _userId) == null) {
      // Not asked again: the answer was no after all.
      unawaited(
        StoredSync(
          on: false,
          groups: SyncGroup.defaults,
          seenDeletion: _deletion,
        ).save(_prefs, _userId),
      );
    }
    reloadSettings(changed, ref.invalidate);
  }

  /// Switches one group on or off here. Joining in starts from the copy, so
  /// that can be undone.
  Future<void> setGroup(SyncGroup group, bool on) => _run((key) async {
    _undo = null;
    await _reload();
    final stored = StoredSync.read(_prefs, _userId);
    if (stored == null || !stored.on) return;
    if (on && key != null && _joining(group, key).apply.isNotEmpty) {
      final memory = readSyncMemory(_prefs);
      final settings = _snapshot();
      _undo = (_) async => _putBack(settings, memory);
    }
    await stored
        .copyWith(
          groups: on
              ? {...stored.groups, group}
              : stored.groups.difference({group}),
          // Forgotten either way: joining in again starts from the copy.
          known: {...stored.known}..remove(group),
        )
        .save(_prefs, _userId);
    _show(verified: key != null, key: key);
    await _compare(key);
  });

  /// Deletes the copy from the homeserver and switches sync off on every
  /// computer. Throws when the homeserver does not take it.
  Future<void> deleteCopy() => _orThrow((key) async {
    final id = List.generate(
      4,
      (_) => Random.secure().nextInt(1 << 30).toRadixString(36),
    ).join();
    _undo = null;
    // The notice first, so that nobody writes the copy back meanwhile.
    await _put(kSyncDeletedType, {'id': id});
    await _stop();
    for (final group in SyncGroup.values) {
      if (_hasCopy(group)) await _put(group.type, {});
    }
  });

  /// [_run] for what somebody waits for: a failure is theirs to hear about,
  /// and is not tried again by itself.
  Future<void> _orThrow(Future<void> Function(SyncKey? key) work) async {
    Object? failure;
    await _run((key) async {
      try {
        await work(key);
      } catch (error) {
        failure = error;
      }
      await _compare(key);
    });
    if (failure case final error?) throw error;
  }

  /// One at a time. Never fails: the next in line has to run all the same.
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
        debugPrint('Could not sync the settings: $error');
        // The session can end in the middle of it.
        if (generation != _generation || _client.userID == null) return;
        final refused =
            error is MatrixException &&
            const {
              'M_TOO_LARGE',
              'M_FORBIDDEN',
              'M_BAD_JSON',
            }.contains(error.errcode);
        _show(
          problem: refused ? SyncProblem.refused : SyncProblem.waiting,
          verified: state.verified,
        );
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

  /// Takes in what another window stored. The controllers here have to read
  /// it too: they write their preference whole, and would put back, as if it
  /// were a new change, every field they still had the old value of.
  Future<void> _reload() async {
    final before = _snapshot();
    await _prefs.reload();
    // Something stored here while the first was reading is in the second.
    await _prefs.reload();
    reloadSettings([
      for (final MapEntry(:key, :value) in before.entries)
        if (fingerprint(_prefs.get(key)) != fingerprint(value)) key,
    ], ref.invalidate);
  }

  Future<void> _compare(SyncKey? key) async {
    final generation = _generation;
    await _reload();
    if (generation != _generation) return;
    // Read again every time: signing out removes it, and with it any say
    // over what the other computers show.
    var stored = StoredSync.read(_prefs, _userId);
    if (stored != null &&
        stored.on &&
        _isFresh &&
        _deletion != stored.seenDeletion) {
      await _stop();
      stored = StoredSync.read(_prefs, _userId);
    }
    if (stored == null || !stored.on || key == null) {
      _stopListening();
      _show(verified: key != null, key: key);
      return;
    }
    if (stored.leads && readSyncOwner(_prefs) == null) {
      await writeSyncOwner(_prefs, _userId);
    }
    _listenToSettings();
    if (!_isFresh) {
      _show(verified: true, key: key, problem: SyncProblem.waiting);
      return;
    }
    var current = stored;
    var outdated = false;
    Object? failure;
    for (final group in _allowed(stored.groups)) {
      if (_tooNew(group)) {
        outdated = true;
        continue;
      }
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
        nextKnown = await _settle(group, merge, written);
        if (generation != _generation) return;
      }
      current = current.copyWith(known: {...current.known, group: nextKnown});
      // Before the upload: should it fail, the times stay as they are now.
      await current.save(_prefs, _userId);
      if (generation != _generation) return;
      try {
        if (merge.upload) await _upload(group, merge.copy, key);
      } catch (error) {
        // One group the homeserver does not take must not hold up the rest.
        failure ??= error;
      }
      if (generation != _generation) return;
      // Signed out or switched off while the request was on its way.
      if (!(StoredSync.read(_prefs, _userId)?.on ?? false)) return;
    }
    if (failure != null) throw failure;
    _show(
      verified: true,
      key: key,
      problem: outdated ? SyncProblem.outdated : null,
    );
  }

  /// Lets the controllers read what was [written]. One may store it in its
  /// own way, a theme library with this version's built-in themes for one,
  /// and correct another setting to match. That is not a change to send back.
  Future<Map<String, KnownItem>> _settle(
    SyncGroup group,
    SyncMerge merge,
    Set<String> written,
  ) async {
    for (final key in written) {
      for (final reader in settingReaders(key)) {
        ref.read(reader as ProviderListenable<Object?>);
      }
    }
    // Some store it only after they were built.
    await Future<void>.delayed(Duration.zero);
    final settled = _local(group, merge.known.keys);
    return {
      for (final MapEntry(key: id, :value) in merge.known.entries)
        id: settled.containsKey(id) && fingerprint(settled[id]) != value.print
            ? KnownItem(
                fingerprint(settled[id]),
                value.time,
                fingerprint(merge.copy[id]?.value),
              )
            : value,
    };
  }

  void _show({required bool verified, SyncKey? key, SyncProblem? problem}) {
    final stored = StoredSync.read(_prefs, _userId);
    final owner = readSyncOwner(_prefs);
    final others = owner != null && owner != _userId;
    final on = stored?.on ?? false;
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
      on: on,
      groups: stored?.groups ?? const {},
      peopleOnly: on && owner != _userId,
      leader: others ? owner : null,
      hasCopy: SyncGroup.values.any(_hasCopy),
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
          _mayAsk &&
          _isFresh &&
          stored == null &&
          latest != null &&
          !others &&
          !ref.read(isAccountWindowProvider),
    );
  }

  Future<void> _stop() async {
    _stopListening();
    await StoredSync(
      on: false,
      groups: _groups,
      leads: StoredSync.read(_prefs, _userId)?.leads ?? false,
      seenDeletion: _deletion,
    ).save(_prefs, _userId);
    if (readSyncOwner(_prefs) == _userId) await writeSyncOwner(_prefs, null);
  }

  /// What to sync, as chosen here before or as it is by default.
  Set<SyncGroup> get _groups =>
      StoredSync.read(_prefs, _userId)?.groups ?? SyncGroup.defaults;

  /// The [groups] this account has a say over here. With no leader, an
  /// account that is on already does not become it unasked: that would
  /// replace this computer's settings.
  Set<SyncGroup> _allowed(Set<SyncGroup> groups, {bool lead = false}) {
    final owner = readSyncOwner(_prefs);
    final on = StoredSync.read(_prefs, _userId)?.on ?? false;
    return lead || owner == _userId || (owner == null && !on)
        ? groups
        : groups.intersection({SyncGroup.people});
  }

  /// Whether a newer Hardline wrote [group] in a way this one cannot read,
  /// and so must not replace.
  bool _tooNew(SyncGroup group) {
    final version = _client.accountData[group.type]?.content['v'];
    return version is int && version > 1;
  }

  bool _hasCopy(SyncGroup group) =>
      _client.accountData[group.type]?.content.isNotEmpty ?? false;

  Map<String, Object?> _local(SyncGroup group, Iterable<String> ids) =>
      readSyncItems(_prefs, group, _userId, alsoEntries: ids);

  Map<String, Object?> _snapshot() => {
    for (final key in kSyncedKeys)
      storedKey(key, _userId): _prefs.get(storedKey(key, _userId)),
  };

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

/// Compares when the window comes to the front, before anything can be
/// changed in it: another window may have changed settings meanwhile.
final settingsSyncOnResumeProvider = Provider<void>((ref) {
  final listener = AppLifecycleListener(
    onResume: () {
      if (ref.read(isAccountWindowProvider) ||
          readSyncOwner(ref.read(prefsProvider)) != null) {
        unawaited(ref.read(settingsSyncProvider.notifier).refresh());
      }
    },
  );
  ref.onDispose(listener.dispose);
});

final settingsSyncProvider = NotifierProvider<SettingsSync, SettingsSyncState>(
  SettingsSync.new,
);
