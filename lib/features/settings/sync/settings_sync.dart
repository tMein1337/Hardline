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
import '../../../core/storage/counting_prefs.dart';
import '../../../core/storage/reload_prefs.dart';
import '../../../core/storage/setting_stored.dart';
import '../../../core/providers/login_state_provider.dart';
import '../../accounts/account_registry.dart';
import '../../accounts/account_settings_store.dart' show openBytes, sealBytes;
import '../../accounts/account_windows.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/voice_prefs_state.dart';
import '../../voice/voice_prefs_controller.dart';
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
    this.ready = false,
    this.on = false,
    this.groups = const {},
    this.peopleOnly = false,
    this.leader,
    this.leaderGroups = const {},
    this.leaderUnsent = false,
    this.copies = const {},
    this.hasCopy = false,
    this.changedAt,
    this.changedBy,
    this.problem,
    this.problemWith,
    this.undo,
    this.undoing = false,
    this.sending = false,
    this.deletedElsewhere = false,
    this.newKeys = false,
    this.again = false,
    this.stopped = false,
    this.voiceChanges = 0,
    this.resetGroups = const {},
    this.leadsOthers = false,
    this.otherAccounts = false,
    this.newer = const {},
    this.hasHotkeys = true,
    this.ask = false,
  });

  /// Whether this session has the key at all.
  final bool verified;

  /// Whether the homeserver was heard from since the start. Before that
  /// nobody knows whether there is a copy, or what is in it.
  final bool ready;
  final bool on;
  final Set<SyncGroup> groups;

  /// The settings all accounts here share do not follow this one, which
  /// syncs [SyncGroup.people] alone.
  final bool peopleOnly;

  /// The other account they follow, if any.
  final String? leader;

  /// The groups of shared settings that follow [leader].
  final Set<SyncGroup> leaderGroups;

  /// Whether the copy of [leader] lacks some of them as they are now.
  final bool leaderUnsent;

  /// The groups there is a synced copy of. The others start with what the
  /// first computer to sync them has.
  final Set<SyncGroup> copies;

  /// Whether the homeserver has anything to delete, sync on or not.
  final bool hasCopy;

  final DateTime? changedAt;

  /// The name of the session that last wrote the copy.
  final String? changedBy;
  final SyncProblem? problem;
  final SyncGroup? problemWith;

  /// What taking back the last [SettingsSync.turnOn] or
  /// [SettingsSync.setGroup] does, while that is possible.
  final SyncUndo? undo;

  bool get canUndo => undo != null;

  /// Whether that is happening right now.
  final bool undoing;

  /// Whether the homeserver is being told something right now.
  final bool sending;

  /// Off because the copy was deleted on another computer.
  final bool deletedElsewhere;

  /// Off because the account's keys were made anew, and another computer made
  /// the first copy with them.
  final bool newKeys;

  /// Off for one of those reasons, and there is a copy made since.
  final bool again;

  /// Whether sync ended for one of them since the account was opened.
  final bool stopped;

  /// How often sync switched push-to-talk on or off during a call.
  final int voiceChanges;

  /// Whether this browser goes back to its settings from before sync when the
  /// account goes, sync still on or not.
  bool get resets => resetGroups.isNotEmpty;

  /// The groups it goes back with, also those switched off since.
  final Set<SyncGroup> resetGroups;

  /// Whether other accounts here sync less once this one does not sync.
  final bool leadsOthers;

  /// Whether other accounts are signed in here, which use the shared settings
  /// too.
  final bool otherAccounts;

  /// The groups whose copy only a newer Hardline can read.
  final Set<SyncGroup> newer;

  /// Whether there are hotkeys here: a browser leaves the synced ones alone.
  final bool hasHotkeys;

  /// There is a synced copy, and nobody has said yet whether to use it here.
  final bool ask;

  @override
  bool operator ==(Object other) =>
      other is SettingsSyncState &&
      other.verified == verified &&
      other.ready == ready &&
      other.on == on &&
      setEquals(other.groups, groups) &&
      other.peopleOnly == peopleOnly &&
      other.leader == leader &&
      setEquals(other.leaderGroups, leaderGroups) &&
      other.leaderUnsent == leaderUnsent &&
      setEquals(other.copies, copies) &&
      other.hasCopy == hasCopy &&
      other.changedAt == changedAt &&
      other.changedBy == changedBy &&
      other.problem == problem &&
      other.undoing == undoing &&
      other.problemWith == problemWith &&
      other.undo == undo &&
      other.sending == sending &&
      other.deletedElsewhere == deletedElsewhere &&
      other.newKeys == newKeys &&
      other.again == again &&
      other.stopped == stopped &&
      other.voiceChanges == voiceChanges &&
      setEquals(other.resetGroups, resetGroups) &&
      other.leadsOthers == leadsOthers &&
      other.otherAccounts == otherAccounts &&
      setEquals(other.newer, newer) &&
      other.hasHotkeys == hasHotkeys &&
      other.ask == ask;

  @override
  int get hashCode => Object.hash(
    verified,
    ready,
    on,
    Object.hashAllUnordered(groups),
    peopleOnly,
    leader,
    Object.hashAllUnordered(leaderGroups),
    Object.hashAllUnordered(copies),
    hasCopy,
    changedAt,
    changedBy,
    problem,
    problemWith,
    undo,
    sending,
    deletedElsewhere,
    ask,
  );
}

/// What an undo does besides bringing the settings back: it switches sync
/// [off] here, or only the one [group], and it reaches the other computers
/// ([elsewhere]) when they had taken over the settings from here.
/// The [id] is what [SettingsSync.undo] takes.
///
/// With `back` it is done here, but the other computers do not know yet.
typedef SyncUndo = ({
  int id,
  SyncGroup? group,
  bool off,
  bool elsewhere,
  bool back,
});

/// What [SettingsSync.undo] throws when only a session with the key can take
/// it back on the other computers. Here it is done.
class SyncNeedsKey implements Exception {
  const SyncNeedsKey();
}

/// What joining in comes to, by the kinds of entries, see [entryKind].
typedef SyncJoin = ({
  /// Removed here when the copy is used, since it lacks them.
  Set<String> here,

  /// Removed from the copy when it is replaced, since this computer lacks
  /// them.
  Set<String> there,

  /// Made here, and added to the copy even when that one is used.
  Set<String> added,

  /// Made there, and added here even when the copy is replaced.
  Set<String> taken,
});

/// What switching on throws while it is not known what the copy is now, for
/// example right after the computer woke up: nobody could be asked about it.
class SyncNotReady implements Exception {
  const SyncNotReady();
}

/// What [SettingsSync.turnOn] throws when the copy somebody chose was deleted
/// while they were asked. Sync stays off, as for the one who deleted it.
class SyncCopyGone implements Exception {
  const SyncCopyGone();
}

/// What [SettingsSync.deleteCopy] throws when sync is off everywhere, but the
/// homeserver did not take all of the rest.
class SyncCopyLeft implements Exception {
  const SyncCopyLeft(this.cause);

  final Object cause;

  @override
  String toString() => '$cause';
}

/// What they throw when another account was opened before it was done.
class SyncInterrupted implements Exception {
  const SyncInterrupted();
}

/// The homeserver answered, and will not take it the next time either.
class _Refused implements Exception {
  const _Refused(this.cause);

  final Object cause;

  @override
  String toString() => '$cause';
}

/// The way back from a change that replaced settings.
class _Undo {
  _Undo({
    required this.id,
    required this.group,
    required this.turnsOff,
    required this.elsewhere,
    required this.groups,
  });

  final int id;

  /// The one group that was switched on; null for sync itself.
  final SyncGroup? group;
  final bool turnsOff;

  /// Not any more once the copy is deleted: nothing reaches them then.
  bool elsewhere;
  final Set<SyncGroup> groups;

  late final Future<void> Function(SyncKey? key) run;

  /// Whether [run] got as far as bringing back what was here.
  bool isBack = false;

  /// What was written to the copies since, with its time: what other
  /// computers changed after that is not taken back.
  final wrote = <SyncGroup, Map<String, int>>{};

  /// The settings that came here since: what each was before, and the
  /// fingerprint of what came, as the app stored it.
  final came = <String, ({Object? before, String print})>{};

  /// By group, what joining in wrote to a copy that was there.
  /// Only that is taken back there: what somebody changes later, on purpose,
  /// stays with the other computers.
  final added = <SyncGroup, Set<String>>{};
}

class SettingsSync extends Notifier<SettingsSyncState> {
  /// Long enough for a slider to come to rest.
  static const changeDelay = Duration(seconds: 3);
  static const _noteDelay = Duration(milliseconds: 100);

  /// An idle homeserver answers every 30 seconds.
  static const _freshFor = Duration(seconds: 90);
  static const _firstRetry = Duration(minutes: 1);
  static const _lastRetry = Duration(minutes: 30);

  final _listening = <ProviderSubscription<Object?>>[];
  Timer? _soon;
  Timer? _retry;
  Duration _retryIn = _firstRetry;

  /// Runs one at a time: each reads what the one before stored.
  Future<void> _queue = Future.value();

  /// What goes to the homeserver, apart from [_queue]: with a slow one
  /// nobody should have to wait before the next change. [_sending] is set
  /// while it runs, [_again] when there was something to compare meanwhile.
  Future<void> _sent = Future.value();
  bool _sending = false;
  bool _again = false;

  Timer? _note;

  /// When the homeserver last answered a sync, and what runs when it has not
  /// for too long.
  DateTime? _heardAt;
  Timer? _silence;

  /// What takes back each [turnOn] and [setGroup] that replaced settings, the
  /// last one last.
  final _undos = <_Undo>[];

  /// The key as last read, for what is shown without reading it again.
  SyncKey? _key;
  int _undoCount = 0;
  bool _undoing = false;
  bool _stopped = false;
  int _voiceChanges = 0;
  DateTime? _voiceChangedAt;

  /// Muted here because push-to-talk went off, and by nobody.
  /// Closed as soon as somebody unmutes: what comes after is their doing.
  ProviderSubscription<bool>? _mutedForVoice;

  /// Whether push-to-talk was switched during a call just now: whatever is
  /// said next must not take the place of that.
  bool get voiceJustChanged {
    final at = _voiceChangedAt;
    return at != null &&
        DateTime.now().difference(at).abs() < const Duration(seconds: 10);
  }

  /// Whether nothing had been chosen here when the account was opened. Not
  /// asked later: signing out forgets the choice a moment before the end.
  bool _mayAsk = false;

  /// Counts builds, so that work begun for another account stops.
  int _generation = 0;

  /// Another one once another account is open. For what is offered on screen
  /// and still there by then.
  int get session => _generation;

  /// Counts changes the controllers here report.
  int _changes = 0;

  late Client _client;
  late SharedPreferences _prefs;

  @override
  SettingsSyncState build() {
    _generation++;
    _key = null;
    _undos.clear();
    _sending = _again = _undoing = _stopped = false;
    _voiceChanges = 0;
    _voiceChangedAt = null;
    _mutedForVoice = null;
    _client = ref.watch(clientProvider);
    _prefs = ref.watch(prefsProvider);
    ref.onDispose(() {
      _generation++;
      _soon?.cancel();
      _note?.cancel();
      _silence?.cancel();
      _retry?.cancel();
      _stopListening();
    });
    final elsewhere = prefsChangedElsewhere.listen(_readAgain);
    ref.onDispose(elsewhere.cancel);
    if (!ref.watch(isLoggedInProvider) || _client.userID == null) {
      return const SettingsSyncState();
    }
    _mayAsk = StoredSync.read(_prefs, _userId)?.undecided ?? true;
    _heardAt = null;
    if (_client.onSync.value case final last?) _heard(last);
    final syncs = _client.onSync.stream.listen((update) {
      final data = update.accountData ?? const <BasicEvent>[];
      if (!_isFresh ||
          data.any((e) => e.type.startsWith('org.hardline.settings_sync.'))) {
        _schedule();
      }
      _heard(update);
    });
    ref.onDispose(syncs.cancel);
    // The key arrives when the session is verified, long after the login.
    ref.listen(
      encryptionStatusProvider.select((s) => s.value?.isComplete ?? false),
      (_, _) => _schedule(),
    );
    // Another account may have led, and be gone now.
    ref.listen(
      accountRegistryProvider.select(
        (accounts) => [for (final a in accounts.entries) a.userId].join(' '),
      ),
      (_, _) => _schedule(Duration.zero),
    );
    _schedule(Duration.zero);
    return const SettingsSyncState();
  }

  String get _userId => _client.userID!;

  /// Whether the account data is up to date. What was stored when the app was
  /// last closed, or from before the computer slept, can be long out of date,
  /// and writing back from it would undo what other computers did since, a
  /// deletion included.
  bool get _isFresh {
    final heardAt = _heardAt;
    return heardAt != null &&
        _client.prevBatch != null &&
        DateTime.now().difference(heardAt).abs() < _freshFor;
  }

  void _heard(SyncUpdate update) {
    // Made up by the SDK, for a message on its way out for one.
    if (update.nextBatch.isEmpty) return;
    _heardAt = DateTime.now();
    _silence?.cancel();
    _silence = Timer(_freshFor, () => _schedule(Duration.zero));
  }

  void _schedule([Duration delay = const Duration(milliseconds: 200)]) {
    _soon?.cancel();
    _soon = Timer(delay, () => unawaited(refresh()));
  }

  void _listenToSettings() {
    if (_listening.isNotEmpty) return;
    settingStored.addListener(_settingChanged);
    for (final reader in {
      for (final key in kSyncedKeys) ...settingReaders(key),
    }) {
      _listening.add(
        ref.listen(
          reader as ProviderListenable<Object?>,
          (_, _) => _settingChanged(),
        ),
      );
    }
  }

  void _settingChanged() {
    _changes++;
    _schedule(changeDelay);
    // The time of the change does not wait that long: the app may be closed
    // before.
    _note?.cancel();
    _note = Timer(_noteDelay, () => unawaited(_noteNow()));
  }

  void _stopListening() {
    settingStored.removeListener(_settingChanged);
    for (final subscription in _listening) {
      subscription.close();
    }
    _listening.clear();
  }

  /// Compares with the synced copy now and brings both sides up to date.
  Future<void> refresh() => _run((key) => _compare(key));

  /// Takes in what another window has stored, so that the next change here
  /// does not write the old settings back.
  Future<void> takeInElsewhere() {
    final generation = _generation;
    return _queue = _queue.then((_) async {
      if (generation != _generation || _client.userID == null) return;
      try {
        await _reload();
      } catch (error) {
        debugPrint('Could not read what another window stored: $error');
      }
    });
  }

  /// Whether switching sync on needs an answer first: there is a copy, and
  /// it is not what this computer has. [lead] as for [turnOn].
  /// Or it lacks something made here, which joining hands to the others.
  /// Only the one [group] if given. A copy only a newer Hardline can read
  /// counts as different: it takes over once this one is updated.
  Future<bool> differs({bool lead = false, SyncGroup? group}) async {
    // What is asked next speaks of how things are now, another window's
    // changes included.
    await refresh();
    final key = await ref.read(settingsSyncKeyProvider)(_client);
    if (key == null) return false;
    if (!_isFresh) throw const SyncNotReady();
    final groups = group == null
        ? _allowed(_groups, lead: lead).difference(_joined)
        : {group};
    return groups.any(
      (group) =>
          _tooNew(group) ||
          _joining(group, key).apply.isNotEmpty ||
          joins({group}).added.isNotEmpty,
    );
  }

  /// The groups that are compared already, and go on as they are when this
  /// account takes the lead.
  Set<SyncGroup> get _joined {
    final stored = StoredSync.read(_prefs, _userId);
    return {
      if (stored != null && stored.on)
        for (final group in _allowed(stored.groups))
          if (stored.known.containsKey(group)) group,
    };
  }

  SyncProblem? get problem => state.problem;
  SettingsSyncState get now => state;
  bool get isSending => _sending;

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

  /// Those of [groups] in which something here changes when their copies are
  /// used. What is only added, see [SyncJoin.taken], replaces nothing. After
  /// [differs].
  Set<SyncGroup> replaces(Set<SyncGroup> groups) {
    final key = _key;
    if (key == null) return const {};
    return groups.where((group) {
      final comes = _joining(group, key).apply.keys;
      final local = _local(group, comes);
      return comes.any((id) => !isCreation(id) || local[id] != null);
    }).toSet();
  }

  /// What the session still has to do before it can sync.
  EncryptionStatus? get encryption => ref.read(encryptionStatusProvider).value;

  /// Whether starting to sync [groups] with their copies would replace
  /// anything somebody chose here, not only what Hardline came with. After
  /// [differs].
  bool replacesOwn(Set<SyncGroup> groups) {
    final key = _key;
    if (key == null) return false;
    return groups.any((group) {
      final gone = _joining(group, key).apply.keys;
      final local = _local(group, gone);
      return gone.any((id) => !isUntouched(id, local[id]));
    });
  }

  /// What starting to sync [groups] with their copies comes to, for the
  /// question about it. After [differs].
  SyncJoin joins(Set<SyncGroup> groups) {
    final join = (
      here: <String>{},
      there: <String>{},
      added: <String>{},
      taken: <String>{},
    );
    for (final group in groups) {
      final key = _key;
      final copy = key == null || _tooNew(group)
          ? null
          : _readCopy(group, key)?.items;
      if (copy == null) continue;
      final local = _local(group, copy.keys);
      for (final id in {...local.keys, ...copy.keys}) {
        final mine = local[id] != null;
        if (!isMapEntry(id) || isBuiltIn(id) || local[id] == kStaysHere) {
          continue;
        }
        if (mine == (copy[id]?.value != null)) continue;
        final made = isCreation(id);
        (mine
                ? (made ? join.added : join.here)
                : (made ? join.taken : join.there))
            .add(entryKind(id));
      }
    }
    return join;
  }

  /// Switches sync on here. With [useCopy] the synced settings replace this
  /// computer's, otherwise the other way round. With [lead] the settings all
  /// accounts here share follow this account even if they followed another.
  ///
  /// Returns what [undo] takes to bring back what this replaced, if anything.
  /// Throws when sync is not on afterwards. When somebody was [asked] and chose
  /// the copy, there has to be one.
  Future<int?> turnOn({
    required bool useCopy,
    bool lead = false,
    bool asked = false,
  }) async {
    int? undo;
    var gone = false;
    var hasKey = true;
    await _changeTo(() => _isOn && (!lead || _owner == _userId), (key) async {
      hasKey = key != null;
      if (key == null) return;
      if (!_isFresh) throw const SyncNotReady();
      _stopped = false;
      await _reload();
      final groups = _groups;
      final before = StoredSync.read(_prefs, _userId);
      final joined = _joined;
      final allowed = _allowed(groups, lead: lead).difference(joined);
      gone =
          asked &&
          useCopy &&
          !allowed.any((g) => _tooNew(g) || _readCopy(g, key) != null);
      if (gone) return _done(key);
      undo = _rememberFor(allowed, key, useCopy: useCopy, lead: lead)?.id;
      final leads = lead || _owner == null;
      var taken = syncedSettingsHere(_prefs, _userId);
      if (leads) {
        await _keepBefore(allowed);
        taken = await takeSyncLead(_prefs, _userId);
      }
      await StoredSync(
        on: true,
        groups: groups,
        leads: leads,
        taken: taken,
        seenDeletion: _deletion,
        key: key.id,
        known: {
          for (final group in joined) group: before!.known[group]!,
          if (!useCopy)
            for (final group in allowed) group: _claim(group, key),
        },
        pending: {
          ...?before?.pending.intersection(joined),
          for (final group in allowed)
            if (!useCopy || !_hasCopy(group)) group,
        },
      ).save(_prefs, _userId);
      _show(verified: true, key: key);
      await _compare(key);
    });
    if (!hasKey) throw const SyncNeedsKey();
    if (gone) throw const SyncCopyGone();
    return undo;
  }

  /// A browser gives its settings back when the account goes.
  Future<void> _keepBefore(Set<SyncGroup> groups) async {
    if (browser) await keepSettingsBefore(_prefs, groups, _userId);
  }

  /// Whether this is a browser; set by tests alone.
  bool browser = kIsWeb;

  Map<String, KnownItem> _claim(SyncGroup group, SyncKey key) {
    final copy = _tooNew(group) ? null : _readCopy(group, key)?.items;
    return claimSettings(
      local: _local(group, copy?.keys ?? const []),
      copy: copy ?? const {},
      now: _now(),
    );
  }

  /// Keeps the way back from what is about to happen: [groups] ([only] one,
  /// with sync on already) join in, and take over the copy ([useCopy]) or
  /// replace it. Only what sync itself changes: what somebody changes here
  /// meanwhile, a microphone they mute, stays. Nothing is kept when nothing
  /// is replaced.
  _Undo? _rememberFor(
    Set<SyncGroup> groups,
    SyncKey key, {
    required bool useCopy,
    bool lead = false,
    SyncGroup? only,
  }) {
    final memory = readSyncMemory(_prefs);
    final copies = <SyncGroup, Map<String, SyncEntry>?>{};
    final added = <SyncGroup, Set<String>>{};
    var replaces = false;
    for (final group in groups) {
      if (_tooNew(group)) continue;
      final copy = copies[group] = _readCopy(group, key)?.items;
      if (copy == null) continue;
      final joining = _joining(group, key);
      if (!useCopy || joining.apply.isNotEmpty) replaces = true;
      if (!useCopy) {
        added[group] = _claim(group, key).keys.toSet();
      } else {
        added[group] = {
          for (final MapEntry(key: id, :value) in joining.copy.entries)
            if (copy[id]?.time != value.time) id,
        };
        // Nothing changes here, but the other computers get them.
        if (added[group]!.any(isCreation)) replaces = true;
      }
    }
    final owner = _owner;
    if (!replaces && !(lead && owner != null && owner != _userId)) return null;
    final undo = _Undo(
      id: ++_undoCount,
      group: only,
      turnsOff: only == null && !_isOn,
      elsewhere: !useCopy || added.values.any((ids) => ids.any(isCreation)),
      groups: groups,
    )..added.addAll(added);
    undo.run = (key) async {
      final generation = _generation;
      // What is here comes back at once, whatever the homeserver says.
      if (!undo.isBack) {
        final back = {
          for (final group in groups)
            for (final MapEntry(key: id, value: now) in _local(
              group,
              undo.came.keys,
            ).entries)
              // Unless it was changed again since.
              if (undo.came[id] case (
                :final before,
                :final print,
              ) when print == fingerprint(now))
                id: before,
        };
        _putBack(back);
        for (final earlier in _undos) {
          for (final MapEntry(key: id, :value) in back.entries) {
            if (earlier.came[id] case final came?) {
              earlier.came[id] = (
                before: came.before,
                print: fingerprint(value),
              );
            }
          }
        }
        if (only == null) {
          await _forgetAnswer(memory);
        } else if (StoredSync.read(_prefs, _userId) case final stored?) {
          await stored.without(only).save(_prefs, _userId);
        }
      }
      undo.isBack = true;
      // Nothing may arrive there after this.
      await _sent;
      if (key == null) {
        if (undo.elsewhere) throw const SyncNeedsKey();
        return;
      }
      // What is known of the copy may be old, and would replace what others
      // changed since.
      if (undo.elsewhere && !_isFresh) throw const SyncNotReady();
      for (final MapEntry(key: group, value: old) in copies.entries) {
        if (generation != _generation) throw const SyncInterrupted();
        final current = _readCopy(group, key)?.items;
        final wrote = undo.wrote[group];
        if (current == null || wrote == null || _tooNew(group)) continue;
        if (old == null) {
          // There was none. One that others use by now is theirs: it only
          // goes if nobody else wrote to it, and never resets anything.
          if (current.entries.every((e) => e.value.time == wrote[e.key])) {
            await _put(group.type, {});
          }
          continue;
        }
        final restored = restoreCopy(
          old: old,
          current: current,
          wrote: wrote,
          now: _now(),
        );
        if (sameCopy(restored, current)) continue;
        await _upload(group, restored, key);
        // An earlier undo may still have to take back what this one restored.
        for (final earlier in _undos) {
          final mine = earlier.wrote[group];
          if (earlier == undo || mine == null) continue;
          for (final id in wrote.keys) {
            if (old[id] case final entry? when entry.time == mine[id]) {
              mine[id] = restored[id]?.time ?? entry.time;
            }
          }
        }
      }
    };
    _undos.add(undo);
    return undo;
  }

  /// Stops here; the copy and the other computers go on. The settings that
  /// were replaced can still be brought back.
  Future<void> turnOff() => _changeTo(() => !_isOn, (key) async {
    _stopped = false;
    await _stop();
    await _compare(key);
  });

  bool get canUndo => _undos.isNotEmpty;

  /// Takes back the [turnOn] or [setGroup] that returned [id], on the other
  /// computers too where it changed them. False when it can no longer be, or
  /// another came after it. Throws when the homeserver has to know and cannot
  /// be told; here it is done by then.
  Future<bool> undo(int id) async {
    final generation = _generation;
    void show({bool sending = false}) {
      if (generation != _generation || _client.userID == null) return;
      _undoing = sending;
      _show(
        verified: state.verified,
        key: _key,
        problem: state.problem,
        problemWith: state.problemWith,
        sending: sending,
      );
    }

    var done = false;
    // It may have to wait for its turn, and then for the homeserver.
    show(sending: true);
    try {
      await _orThrow((key) async {
        final undo = _undos.lastOrNull;
        if (undo?.id != id) return;
        await undo!.run(key);
        _undos.remove(undo);
        done = true;
      });
    } finally {
      show();
    }
    return done;
  }

  /// Whether the microphone waits for the push-to-talk key.
  bool get waitsForKey => ref.read(voicePrefsProvider).pushToTalkActive;

  /// Whether to say so again in the call that has just begun. Once, and not
  /// when somebody changed it or unmuted since.
  bool takeVoiceUnseen() {
    if (_client.userID == null) return false;
    final unseen = readVoiceUnseen(_prefs, _userId);
    if (unseen == null) return false;
    unawaited(writeVoiceUnseen(_prefs, _userId, null));
    return unseen == waitsForKey && (waitsForKey || voice.selfMuted);
  }

  VoicePrefsState get voice => ref.read(voicePrefsProvider);

  /// Has the app read the [written] preferences. Push-to-talk that goes off
  /// with them must not open the microphone, neither in the middle of a call
  /// nor in the next one: it is muted then, for whoever sits here to open.
  /// Either way they are told: nobody hears them any more.
  void _useWritten(Iterable<String> written) {
    final voice = written.any((key) => key.startsWith('voice_prefs_v1'));
    final waited = voice && waitsForKey;
    _readAgain(written);
    if (!voice || waited == waitsForKey) return;
    _voiceChanges++;
    _voiceChangedAt = DateTime.now();
    final inCall = ref.read(callControllerProvider).isInCall;
    unawaited(writeVoiceUnseen(_prefs, _userId, inCall ? null : waitsForKey));
    // With push-to-talk back on, the key does it again.
    final mute = waited
        ? !ref.read(voicePrefsProvider).selfMuted
        : _mutedForVoice != null;
    _mutedForVoice?.close();
    _mutedForVoice = null;
    if (!mute) return;
    unawaited(ref.read(voicePrefsProvider.notifier).setSelfMuted(waited));
    if (waited) {
      _mutedForVoice = ref.listen(
        voicePrefsProvider.select((voice) => voice.selfMuted),
        (_, muted) {
          if (muted) return;
          _mutedForVoice?.close();
          _mutedForVoice = null;
          // Muting it again later is their own doing.
          unawaited(writeVoiceUnseen(_prefs, _userId, null));
        },
      );
    }
    final call = ref.read(callControllerProvider);
    // Muted also while joining: the microphone is there already.
    if (waited || call.isInCall) unawaited(call.applySelfMute(waited));
  }

  void _putBack(Map<String, Object?> settings) {
    _stopListening();
    _useWritten(writeSyncItems(_prefs, settings, _userId));
  }

  /// Back to [memory], but for having been asked: the answer was no after
  /// all. Sync that was switched off since stays off.
  Future<void> _forgetAnswer(Map<String, Object?> memory) async {
    final wasOn = _isOn;
    // Chosen since, and not a part of what is taken back.
    final groups = _groups;
    restoreSyncMemory(_prefs, memory, _userId);
    final stored = StoredSync.read(_prefs, _userId);
    if (stored != null && (wasOn || !stored.on)) {
      return stored.copyWith(groups: groups, asked: true).save(_prefs, _userId);
    }
    await StoredSync(
      on: false,
      groups: groups,
      taken: stored?.taken ?? const {},
      seenDeletion: _deletion,
    ).save(_prefs, _userId);
  }

  /// Switches one group on or off here, with sync off for when it is switched
  /// on. When switching on, [useCopy] is as
  /// for [turnOn], and so is what it returns.
  Future<int?> setGroup(SyncGroup group, bool on, {bool useCopy = true}) async {
    int? undo;
    await _changeTo(() => _groups.contains(group) == on, (key) async {
      await _reload();
      final stored = StoredSync.read(_prefs, _userId);
      if (stored == null || !stored.on) {
        await StoredSync(
          on: false,
          groups: on ? {..._groups, group} : _groups.difference({group}),
          taken: stored?.taken ?? const {},
          seenDeletion: stored == null ? _deletion : stored.seenDeletion,
          deletedElsewhere: stored?.deletedElsewhere ?? false,
          askAgain: stored?.askAgain ?? false,
          undecided: stored?.undecided ?? true,
        ).save(_prefs, _userId);
        await _compare(key);
        return;
      }
      if (_allowed({group}).isEmpty) {
        // Only a choice for when this account takes the lead.
        await stored
            .copyWith(
              groups: on
                  ? {...stored.groups, group}
                  : stored.groups.difference({group}),
            )
            .save(_prefs, _userId);
        await _compare(key);
        return;
      }
      if (on && key != null && !_isFresh) throw const SyncNotReady();
      final replace = on && !useCopy && key != null;
      if (on && key != null) {
        undo = _rememberFor({group}, key, useCopy: useCopy, only: group)?.id;
      }
      if (on && _owner == _userId) await _keepBefore({group});
      await stored
          .copyWith(
            groups: on
                ? {...stored.groups, group}
                : stored.groups.difference({group}),
            // Forgotten either way: joining in again starts from the copy.
            known: {
              for (final MapEntry(key: other, :value) in stored.known.entries)
                if (other != group) other: value,
              if (replace) group: _claim(group, key),
            },
            pending: {
              ...stored.pending.difference({group}),
              if (replace || on && !_hasCopy(group)) group,
            },
          )
          .save(_prefs, _userId);
      _show(verified: key != null, key: key);
      await _compare(key);
    });
    return undo;
  }

  /// Deletes the copy from the homeserver and switches sync off on every
  /// computer. Throws when the homeserver does not take it, [SyncCopyLeft]
  /// when it only took the switching off.
  Future<void> deleteCopy() => _orThrow((key) async {
    final id = List.generate(
      4,
      (_) => Random.secure().nextInt(1 << 30).toRadixString(36),
    ).join();
    final generation = _generation;
    // The notice first, so that nobody writes the copy back meanwhile.
    await _sent;
    if (generation != _generation) throw const SyncInterrupted();
    await _put(kSyncDeletedType, {'id': id});
    if (generation != _generation) throw const SyncInterrupted();
    _elsewhereGone();
    await _stop();
    Object? left;
    for (final group in SyncGroup.values) {
      if (generation != _generation) throw const SyncInterrupted();
      if (!_hasCopy(group)) continue;
      try {
        await _put(group.type, {});
      } catch (error) {
        left = error;
      }
    }
    if (left != null) throw SyncCopyLeft(left);
  });

  /// [_run] for what somebody waits for: a failure is theirs to hear about,
  /// and is not tried again by itself.
  Future<void> _orThrow(Future<void> Function(SyncKey? key) work) async {
    final generation = _generation;
    Object? failure = const SyncInterrupted();
    await _run(
      (key) async {
        _show(verified: key != null, key: key, sending: true);
        try {
          await work(key);
          failure = null;
        } catch (error) {
          failure = error;
        }
        // Another account is open by now.
        if (generation != _generation) return;
        await _compare(key);
      },
      onError: (error) {
        // Not even begun; a failure after it is not this one's.
        if (failure is SyncInterrupted) failure = error;
      },
    );
    if (failure case final error?) throw error;
  }

  /// [_run] for a switch somebody pressed. Throws when it did not come to
  /// what [isSo] checks; what fails after that is shown and tried again.
  /// Throws [SyncInterrupted] when another account was opened first.
  Future<void> _changeTo(
    bool Function() isSo,
    Future<void> Function(SyncKey? key) work,
  ) async {
    final generation = _generation;
    Object? failure = const SyncInterrupted();
    await _run(
      (key) async {
        await work(key);
        if (generation == _generation) failure = null;
      },
      onError: (error) {
        failure = _client.userID != null && !isSo() ? error : null;
      },
    );
    if (failure case final error?) throw error;
  }

  /// One at a time. Never fails: the next in line has to run all the same.
  Future<void> _run(
    Future<void> Function(SyncKey? key) work, {
    void Function(Object error)? onError,
  }) {
    final generation = _generation;
    return _queue = _queue.then((_) async {
      if (generation != _generation) return;
      try {
        final key = await ref.read(settingsSyncKeyProvider)(_client);
        if (generation != _generation) return;
        _key = key;
        await work(key);
      } catch (error) {
        if (generation != _generation) return;
        onError?.call(error);
        _failed(error);
      }
    });
  }

  void _failed(Object error, [SyncGroup? group]) {
    debugPrint('Could not sync the settings: $error');
    // The session can end in the middle of it.
    if (_client.userID == null) return;
    final refused = error is _Refused || _refuses(error);
    _show(
      problem: refused ? SyncProblem.refused : SyncProblem.waiting,
      problemWith: group,
      verified: state.verified,
      key: _key,
    );
    _retry?.cancel();
    _retry = Timer(_retryIn, () => unawaited(refresh()));
    _retryIn = Duration(
      microseconds: min(_retryIn.inMicroseconds * 2, _lastRetry.inMicroseconds),
    );
  }

  /// Whether [error] is an answer that will be the same next time.
  bool _refuses(Object error, {int size = 0}) => switch (error) {
    MatrixException() => !const {
      'M_LIMIT_EXCEEDED',
      'M_UNKNOWN_TOKEN',
      'M_MISSING_TOKEN',
      'M_USER_LOCKED',
      // What a homeserver in trouble says.
      'M_UNKNOWN',
    }.contains(error.errcode),
    EventTooLarge() => true,
    // The SDK's words for an answer that is not from the homeserver, but from
    // a proxy in front of it. With this much to send it is likely the size.
    _ => size > 60000 && '$error'.contains('http error response'),
  };

  /// Sends [copies] without anybody waiting for it. One the homeserver does
  /// not take does not hold up the others.
  void _send(
    Map<SyncGroup, Map<String, SyncEntry>> copies,
    SyncKey key, {
    SyncProblem? problem,
  }) {
    final generation = _generation;
    _sending = true;
    _show(verified: true, key: key);
    _sent = () async {
      (Object, SyncGroup)? failure;
      final arrived = copies.keys.toSet();
      await Future.wait([
        for (final MapEntry(key: group, value: items) in copies.entries)
          _upload(group, items, key).catchError((Object error) {
            arrived.remove(group);
            // The one somebody can do something about, if any.
            if (failure == null || error is _Refused) failure = (error, group);
          }),
      ]);
      if (generation != _generation) return;
      _sending = false;
      if (_client.userID == null) return;
      final again = _again;
      _again = false;
      final stored = StoredSync.read(_prefs, _userId);
      if (!again &&
          stored != null &&
          stored.pending.intersection(arrived).isNotEmpty) {
        try {
          await stored
              .copyWith(pending: stored.pending.difference(arrived))
              .save(_prefs, _userId);
        } catch (error) {
          // Compared again, it is found out then.
          debugPrint('Could not store that the settings arrived: $error');
        }
        if (generation != _generation) return;
      }
      if (failure case (final error, final group)?) {
        _failed(error, group);
      } else {
        _done(key, problem);
      }
      if (again) _schedule();
    }();
  }

  void _done(SyncKey? key, [SyncProblem? problem]) {
    _retry?.cancel();
    _retryIn = _firstRetry;
    _show(verified: key != null, key: key, problem: problem);
  }

  /// Done when the homeserver has answered what was sent so far.
  Future<void> get sent => _sent;

  /// Sends what is still to be sent. Whether the copy has everything then:
  /// false when the homeserver does not answer soon, or refuses. With [group]
  /// only that one counts.
  Future<bool> flush({SyncGroup? group}) async {
    // The homeserver has ended the session: nothing can be sent any more.
    if (_client.userID == null) return false;
    final generation = _generation;
    bool pending() {
      // Ended meanwhile, for example because the account is gone.
      if (_client.userID == null) return true;
      final stored = StoredSync.read(_prefs, _userId);
      if (stored == null) return false;
      // What was changed may still wait for its turn to be noted.
      final pending = {...stored.pending, ..._changed(stored, _userId).keys};
      return group == null ? pending.isNotEmpty : pending.contains(group);
    }

    if (!_isOn) return true;
    final until = DateTime.now().add(const Duration(seconds: 3));
    do {
      final left = until.difference(DateTime.now());
      if (left.isNegative) return false;
      try {
        await refresh().then((_) => _sent).timeout(left);
      } catch (_) {
        // Too slow, or it did not even get that far.
        return generation == _generation && !pending();
      }
      if (generation != _generation || _client.userID == null) return false;
      // Without a problem, something was changed while the rest was sent.
    } while (pending() && state.verified && state.problem == null);
    return !pending();
  }

  /// Takes in what another window stored. The controllers here have to read
  /// it too: they write their preference whole, and would put back, as if it
  /// were a new change, every field they still had the old value of.
  Future<void> _reload() async {
    if (_isOn) _listenToSettings();
    final before = _snapshot();
    await _prefs.reload();
    // Something stored here while one was reading is only in the next: a
    // changed setting, or an account forgotten meanwhile that must not come
    // back.
    int forgets, changes, writes;
    do {
      (forgets, changes, writes) = (
        syncForgets,
        _changes,
        CountingPrefsStore.writes,
      );
      await _prefs.reload();
    } while (forgets != syncForgets ||
        changes != _changes ||
        writes != CountingPrefsStore.writes);
    _readAgain([
      for (final MapEntry(:key, :value) in before.entries)
        if (fingerprint(_prefs.get(key)) != fingerprint(value)) key,
    ]);
  }

  /// Has the controllers read the preferences under [keys] again.
  void _readAgain(Iterable<String> keys) {
    final windows = keys.contains('shell_prefs_v1');
    if (windows) ref.read(shellPrefsProvider.notifier).takeIn();
    reloadSettings(
      windows ? keys.where((key) => key != 'shell_prefs_v1') : keys,
      ref.invalidate,
    );
  }

  /// Stores when settings were changed here, for this account and for the
  /// one the shared settings follow while another is open.
  Future<void> _noteChanges() async {
    final owner = _owner;
    for (final userId in {
      _userId,
      // In a window of its own, the main one does that.
      if (owner != null && !ref.read(isAccountWindowProvider)) owner,
    }) {
      final stored = StoredSync.read(_prefs, userId);
      if (stored == null || !stored.on) continue;
      final changed = _changed(stored, userId);
      if (changed.isNotEmpty) {
        await stored
            .copyWith(
              known: {...stored.known, ...changed},
              pending: {...stored.pending, ...changed.keys},
            )
            .save(_prefs, userId);
      }
    }
  }

  /// The groups with settings that are not as [stored] for [userId] knows
  /// them, with the changes noted.
  Map<SyncGroup, Map<String, KnownItem>> _changed(
    StoredSync stored,
    String userId,
  ) {
    final changed = <SyncGroup, Map<String, KnownItem>>{};
    for (final MapEntry(key: group, value: items) in stored.known.entries) {
      if (userId != _userId && group == SyncGroup.people) continue;
      final noted = noteChanges(
        local: readSyncItems(_prefs, group, userId, alsoEntries: items.keys),
        known: items,
        now: _now(),
      );
      if (noted.keys.every((id) => noted[id] == items[id])) continue;
      changed[group] = noted;
    }
    return changed;
  }

  Future<void> _noteNow() {
    final generation = _generation;
    return _queue = _queue.then((_) async {
      if (generation != _generation) return;
      try {
        await _noteChanges();
      } catch (error) {
        debugPrint('Could not note a changed setting: $error');
      }
    });
  }

  Future<void> _compare(SyncKey? key) async {
    final generation = _generation;
    await _reload();
    if (generation != _generation) return;
    await _noteChanges();
    if (generation != _generation) return;
    // Read again every time: signing out removes it, and with it any say
    // over what the other computers show.
    var stored = StoredSync.read(_prefs, _userId);
    if (stored != null &&
        stored.on &&
        _isFresh &&
        _deletion != stored.seenDeletion) {
      // First, so that it is tried again should it fail.
      if (key != null) await _clearOwnCopies(key);
      if (generation != _generation || !_isOn) return;
      _elsewhereGone();
      await _stop(deletedElsewhere: true, askAgain: true);
      _stopped = true;
      stored = StoredSync.read(_prefs, _userId);
    }
    if (stored == null || !stored.on || key == null) {
      // Changes count for the account the settings follow, open or not.
      _owner == null ? _stopListening() : _listenToSettings();
      _done(key);
      return;
    }
    if (stored.leads && _owner == null) {
      await writeSyncOwner(_prefs, _userId);
    }
    _listenToSettings();
    if (!_isFresh) {
      _show(verified: true, key: key, problem: SyncProblem.waiting);
      return;
    }
    final groups = _allowed(stored.groups);
    if (stored.key != key.id) {
      if (stored.key != null &&
          groups.any((g) => _joining(g, key).apply.isNotEmpty)) {
        // The account's keys were made anew, and another computer was first
        // with them. What is known here is about the copy before that.
        await _stop(askAgain: true);
        _stopped = true;
        _done(key);
        return;
      }
      stored = stored.copyWith(key: key.id);
      await stored.save(_prefs, _userId);
      if (generation != _generation) return;
    }
    var current = _owner == _userId
        ? stored.copyWith(taken: {...stored.taken, ...groups})
        : stored;
    // What is waiting in one only a newer Hardline can read stays so.
    final outdated = groups.where(_tooNew).toSet();
    final uploads = <SyncGroup, Map<String, SyncEntry>>{};
    for (final group in groups) {
      if (outdated.contains(group)) continue;
      final copy = _readCopy(group, key)?.items ?? const {};
      final known = current.known[group] ?? const {};
      final local = _local(group, [...copy.keys, ...known.keys]);
      final merge = mergeSettings(
        group: group,
        local: local,
        known: known,
        copy: copy,
        now: _now(),
      );
      // Signing out forgets the state while this runs. Stored again, it would
      // take the settings that go next for ones somebody removed.
      if (!_isOn) return;
      var nextKnown = merge.known;
      if (merge.apply.isNotEmpty) {
        final written = writeSyncItems(_prefs, merge.apply, _userId);
        _useWritten(written);
        nextKnown = await _settle(group, merge, written);
        if (generation != _generation || !_isOn) return;
        for (final undo in _undos) {
          if (!undo.groups.contains(group)) continue;
          for (final id in merge.apply.keys) {
            // Changed by somebody here since: that is what comes back then.
            final came = undo.came[id];
            final now = local[id];
            undo.came[id] = (
              before: came == null || came.print != fingerprint(now)
                  ? now
                  : came.before,
              print: nextKnown[id]!.print,
            );
          }
        }
      }
      current = current.copyWith(known: {...current.known, group: nextKnown});
      // Before the upload: should it fail, the times stay as they are now.
      await current.save(_prefs, _userId);
      if (generation != _generation) return;
      if (merge.upload) {
        uploads[group] = merge.copy;
        for (final undo in _undos) {
          final wrote = undo.wrote[group] ??= {};
          for (final MapEntry(key: id, value: entry) in merge.copy.entries) {
            if (entry.time == copy[id]?.time) continue;
            if (undo.added[group] case final added?) {
              if (added.contains(id)) wrote.putIfAbsent(id, () => entry.time);
            } else {
              wrote[id] = entry.time;
            }
          }
        }
      }
    }
    if (!_isOn) return;
    final pending = {
      ...uploads.keys,
      ...current.pending.intersection(outdated),
    };
    if (!setEquals(current.pending, pending)) {
      current = current.copyWith(pending: pending);
      await current.save(_prefs, _userId);
      if (generation != _generation) return;
    }
    final problem = outdated.isEmpty ? null : SyncProblem.outdated;
    if (_sending) {
      // Compared again once that has arrived.
      _again = true;
      _show(verified: true, key: key);
    } else if (uploads.isEmpty) {
      _done(key, problem);
    } else {
      _send(uploads, key, problem: problem);
    }
  }

  bool get _isOn => StoredSync.read(_prefs, _userId)?.on ?? false;

  /// Empties what this computer still wrote after another had deleted the
  /// copy, before it heard of that.
  Future<void> _clearOwnCopies(SyncKey key) async {
    final generation = _generation;
    await _sent;
    for (final group in SyncGroup.values) {
      if (generation != _generation) return;
      if (_readCopy(group, key, deleted: true)?.device == _client.deviceID) {
        await _put(group.type, {});
      }
    }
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
                fingerprint(asRead(id, merge.copy[id]?.value)),
              )
            : value,
    };
  }

  void _show({
    required bool verified,
    SyncKey? key,
    SyncProblem? problem,
    SyncGroup? problemWith,
    bool sending = false,
  }) {
    final stored = StoredSync.read(_prefs, _userId);
    final owner = _owner;
    final others = owner != null && owner != _userId;
    final on = stored?.on ?? false;
    SyncedCopy? latest;
    if (key != null) {
      for (final group in _allowed(_groups)) {
        final copy = _readCopy(group, key);
        if (copy != null && copy.at > (latest?.at ?? 0)) latest = copy;
      }
    }
    final device = latest?.device;
    final askAgain = !on && (stored?.askAgain ?? false);
    final again =
        askAgain &&
        key != null &&
        _allowed(_groups).any((g) => _readCopy(g, key) != null);
    final leader = others ? StoredSync.read(_prefs, owner) : null;
    final copies = {
      for (final group in SyncGroup.values)
        if (key != null)
          if (_tooNew(group) || _readCopy(group, key) != null) group,
    };
    state = SettingsSyncState(
      verified: verified,
      ready: _isFresh,
      on: on,
      groups: _groups,
      peopleOnly: on && owner != _userId,
      leader: others ? owner : null,
      leaderGroups: leader?.groups.difference({SyncGroup.people}) ?? const {},
      leaderUnsent:
          leader?.pending.difference({SyncGroup.people}).isNotEmpty ?? false,
      copies: copies,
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
      problemWith: problemWith,
      undo: _undos.isEmpty
          ? null
          : (
              group: stored?.groups.contains(_undos.last.group) ?? false
                  ? _undos.last.group
                  : null,
              id: _undos.last.id,
              off: on && _undos.last.turnsOff,
              elsewhere: _undos.last.elsewhere,
              back: _undos.last.isBack,
            ),
      undoing: _undoing,
      sending: sending || _sending,
      deletedElsewhere: stored?.deletedElsewhere ?? false,
      newKeys: askAgain && !stored!.deletedElsewhere,
      leadsOthers: leadsOthers(_prefs, _userId),
      otherAccounts: readAccounts(
        _prefs,
      ).entries.any((account) => account.userId != _userId),
      newer: SyncGroup.values.where(_tooNew).toSet(),
      hasHotkeys: !browser,
      again: again,
      stopped: _stopped && !on,
      voiceChanges: _voiceChanges,
      resetGroups: browser ? syncedSettingsHere(_prefs, _userId) : const {},
      ask:
          verified &&
          _isFresh &&
          (stored?.undecided ?? true
              ? _mayAsk && !others && _groups.any(copies.contains)
              : again) &&
          !ref.read(isAccountWindowProvider),
    );
  }

  /// The account the shared settings follow. One that is not signed in here any
  /// more does not count: its session may have been ended from elsewhere.
  String? get _owner {
    final owner = readSyncOwner(_prefs);
    if (owner == null || owner == _userId) return owner;
    final accounts = readAccounts(_prefs).entries;
    return accounts.isEmpty || accounts.any((a) => a.userId == owner)
        ? owner
        : null;
  }

  void _elsewhereGone() {
    for (final undo in _undos) {
      undo.elsewhere = false;
    }
  }

  Future<void> _stop({
    bool deletedElsewhere = false,
    bool askAgain = false,
  }) async {
    _stopListening();
    await StoredSync(
      on: false,
      groups: _groups,
      taken: syncedSettingsHere(_prefs, _userId),
      seenDeletion: _deletion,
      deletedElsewhere: deletedElsewhere,
      askAgain: askAgain,
    ).save(_prefs, _userId);
    if (_owner == _userId) await writeSyncOwner(_prefs, null);
  }

  /// What to sync, as chosen here before or as it is by default.
  Set<SyncGroup> get _groups =>
      StoredSync.read(_prefs, _userId)?.groups ?? SyncGroup.defaults;

  /// The [groups] this account has a say over here. With no leader, an
  /// account that is on already does not become it unasked: that would
  /// replace this computer's settings.
  Set<SyncGroup> _allowed(Set<SyncGroup> groups, {bool lead = false}) {
    final owner = _owner;
    final on = StoredSync.read(_prefs, _userId)?.on ?? false;
    return lead || owner == _userId || (owner == null && !on)
        ? groups.difference({if (browser) SyncGroup.hotkeys})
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
  ///
  /// Nor is one from before the synced copy was deleted, which the homeserver
  /// may have kept, unless [deleted] asks for it.
  SyncedCopy? _readCopy(SyncGroup group, SyncKey key, {bool deleted = false}) {
    final content = _client.accountData[group.type]?.content;
    if (content == null || content['key'] != key.id) return null;
    if (!deleted && content['after'] != _deletion) return null;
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
    final data = base64Encode(
      sealBytes(key.forType(group.type), utf8.encode(text)),
    );
    try {
      await _put(group.type, {
        'v': 1,
        'key': key.id,
        // Which deletion it was made after, for who hears of both at once.
        'after': ?_deletion,
        'data': data,
      });
    } catch (error) {
      if (_refuses(error, size: data.length)) throw _Refused(error);
      rethrow;
    }
  }

  Future<void> _put(String type, Map<String, Object?> content) async {
    final client = _client;
    final before = client.accountData[type];
    await client.setAccountData(client.userID!, type, content);
    // Until it comes back down sync, so that the next comparison does not
    // find the old copy and send the same again. Something that came down
    // meanwhile may be newer than this.
    if (identical(client.accountData[type], before)) {
      client.accountData[type] = BasicEvent(type: type, content: content);
    }
  }
}

/// Compares when the window comes to the front, before anything can be
/// changed in it: another window may have changed settings meanwhile.
final settingsSyncOnResumeProvider = Provider<void>((ref) {
  final severalAccounts = ref.watch(
    accountRegistryProvider.select((accounts) => accounts.entries.length > 1),
  );
  final listener = AppLifecycleListener(
    onResume: () {
      // Whether an account leads by now may be news as well.
      if (severalAccounts ||
          ref.read(isAccountWindowProvider) ||
          readSyncOwner(ref.read(prefsProvider)) != null) {
        unawaited(ref.read(settingsSyncProvider.notifier).refresh());
      }
    },
    // A browser tab may be on its way out: the last change goes now.
    onHide: () {
      if (StoredSync.read(
            ref.read(prefsProvider),
            ref.read(clientProvider).userID ?? '',
          )?.on ??
          false) {
        unawaited(ref.read(settingsSyncProvider.notifier).refresh());
      }
    },
  );
  ref.onDispose(listener.dispose);
  // Two windows side by side: what the one with the synced account takes over
  // from other computers has to reach the one in front as well.
  if (!severalAccounts) return;
  final timer = Timer.periodic(
    const Duration(seconds: 5),
    (_) => unawaited(ref.read(settingsSyncProvider.notifier).takeInElsewhere()),
  );
  ref.onDispose(timer.cancel);
});

/// Has the controllers read again when a sign-out removed settings under
/// them. Only a browser does that; see [forgetSync].
final removedSettingsReloadProvider = Provider<void>((ref) {
  void reload() => reloadSettings(kSyncedKeys, ref.invalidate);
  syncedSettingsRemoved.addListener(reload);
  ref.onDispose(() => syncedSettingsRemoved.removeListener(reload));
});

final settingsSyncProvider = NotifierProvider<SettingsSync, SettingsSyncState>(
  SettingsSync.new,
);
