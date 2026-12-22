// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import '../../../core/matrix/key_backup.dart';
import '../../../l10n/l10n.dart';

/// Asks the user for something the flow cannot proceed without.
///
/// Null means they declined, which is always a clean abort rather than an
/// error — nothing has been published at the points these are called.
typedef AskSecret = Future<String?> Function();

/// Creates or joins the account's cross-signing identity.
///
/// This is what makes the client standalone. Without it, verification marks
/// devices verified in our own store and publishes nothing, so Element keeps
/// showing "encrypted by a device not verified by its owner" against every
/// message we send — correctly, because no signature exists.
///
/// Two entirely different jobs live here, and which one applies depends on
/// whether the *account* has cross-signing at all:
///
///  * [createRecovery] — the account has none. Generate a recovery key, create
///    the three cross-signing keys, publish them, sign this device, and set up
///    the key backup. This is the fresh-account path.
///  * [signInWithRecoveryKey] — the account has cross-signing (set up here
///    before, or in Element). Unlock the existing secrets and sign this device
///    with them.
///
/// And two for later, once it exists:
///
///  * [changeRecoveryKey] — a new recovery key for the same identity and the
///    same backup, so nothing becomes unreadable.
///  * [resetEncryption] — a new identity, recovery key and backup, for when
///    the old key is gone and nothing else holds the secrets.
class EncryptionSetup {
  EncryptionSetup({
    required this.client,
    required this.askPassword,
    required this.askRecoveryKey,
  });

  final Client client;

  /// The homeserver requires re-authentication before it will accept new
  /// cross-signing keys.
  final AskSecret askPassword;

  /// Only called on the awkward paths where secret storage already exists and
  /// has to be opened before it can be reused or moved to a new key.
  final AskSecret askRecoveryKey;

  /// A storage key an earlier run on this object created and then failed
  /// before handing back, as (key ID, recovery key).
  ///
  /// The SDK stores the new cross-signing secrets under the new key before the
  /// steps that can still fail after it (signing this device, the backup), so
  /// a retry finds existing storage and would ask for a recovery key the user
  /// was never shown. A retry answers that question with this instead.
  (String, String)? _unshownKey;

  /// The recovery key for storage key [keyId], from [_unshownKey] if it is
  /// that one, otherwise asked for.
  Future<String?> _recoveryKeyFor(String? keyId) async {
    final unshown = _unshownKey;
    if (unshown != null && unshown.$1 == keyId) return unshown.$2;
    return askRecoveryKey();
  }

  Encryption get _encryption {
    final encryption = client.encryption;
    if (encryption == null) {
      throw EncryptionSetupException(l10n.encryptionUnavailableBuild);
    }
    return encryption;
  }

  /// Sets everything up from scratch and returns the new recovery key.
  ///
  /// The returned key is the only copy: it is derived from a private key that
  /// exists in memory here and nowhere else afterwards. Show it once, and say
  /// so.
  Future<String> createRecovery() => _bootstrap(_BootstrapMode.create);

  /// Replaces the recovery key and keeps everything it protects: the same
  /// cross-signing identity, so every verified session and every person who
  /// verified you stays verified, and the same message-key backup, so old
  /// messages stay readable. Returns the new key; the old one stops working.
  ///
  /// The current key is not needed when this session already holds every
  /// secret it protects: a session verified from another device is sent the
  /// signing and backup keys, and the master key is asked for from the
  /// account's other verified sessions. Only when something is still missing
  /// after that is [askRecoveryKey] called, to unlock the old storage instead.
  Future<String> changeRecoveryKey() async {
    final fromSession = await _changeFromSessionSecrets();
    if (fromSession != null) return fromSession;
    return _bootstrap(_BootstrapMode.change);
  }

  /// Throws the account's encryption identity away and starts again: a new
  /// recovery key, new cross-signing keys and a new, empty message-key backup.
  ///
  /// For when the recovery key is lost and no session holds the secrets.
  /// Every other session, and everyone who verified this account, has to
  /// verify again. Message keys this session holds locally go into the new
  /// backup; history that only the old backup had becomes unreadable.
  Future<String> resetEncryption() => _bootstrap(_BootstrapMode.reset);

  /// Drives the SDK's [Bootstrap] state machine, answering each question the
  /// way [mode] calls for, and returns the recovery key it ends with.
  Future<String> _bootstrap(_BootstrapMode mode) {
    final encryption = _encryption;
    final completer = Completer<String>();
    // A cancelled stage fails the upload, which `Bootstrap` catches and turns
    // into its error state — so this needs no hand in completing the future.
    final uia = _handleUia();
    final reset = mode == _BootstrapMode.reset;

    // The SDK calls `onUpdate` again from inside the very calls this makes, so
    // each state is acted on once — the same re-entrancy the verification
    // session guards against.
    BootstrapState? handled;

    // Whether this run asked the SDK for a new storage key.
    var createdKey = false;

    void run(Future<void> Function() step) {
      unawaited(
        Future(step).catchError((Object error, StackTrace stack) {
          if (!completer.isCompleted) completer.completeError(error, stack);
        }),
      );
    }

    void drive(Bootstrap bootstrap) {
      if (completer.isCompleted || handled == bootstrap.state) return;
      handled = bootstrap.state;

      switch (bootstrap.state) {
        case BootstrapState.loading:
          break;

        // Never destroy secret storage that is already there unless asked to.
        // It may hold a message-key backup belonging to sessions we know
        // nothing about, and wiping it is not recoverable.
        case BootstrapState.askWipeSsss:
          bootstrap.wipeSsss(reset);

        // Setting up reuses the existing storage key. Changing it must not:
        // declining is what makes the SDK move every secret over to a new key.
        case BootstrapState.askUseExistingSsss:
          bootstrap.useExistingSsss(mode == _BootstrapMode.create);

        case BootstrapState.openExistingSsss:
          run(() async {
            final key = await _recoveryKeyFor(bootstrap.newSsssKey!.keyId);
            if (key == null) throw const EncryptionSetupCancelled();
            await bootstrap.newSsssKey!.unlock(keyOrPassphrase: key.trim());
            await bootstrap.openExistingSsss();
          });

        case BootstrapState.askUnlockSsss:
          run(() async {
            final oldKeys = bootstrap.oldSsssKeys?.values ?? const <OpenSSSS>[];
            // An account can carry secrets under an older storage key as well
            // as the current one. The recovery key only has to open whatever
            // holds what this app depends on: the SDK moves what it can open
            // and leaves the rest, still under its old key, untouched.
            final unlocked = <String>{};
            Future<void> tryKey(String key) async {
              for (final old in oldKeys) {
                if (unlocked.contains(old.keyId)) continue;
                try {
                  await old.unlock(keyOrPassphrase: key.trim());
                  unlocked.add(old.keyId);
                } on InvalidPassphraseException {
                  // Judged below, once every key has been tried.
                }
              }
            }

            Set<String> stranded() => {
              for (final entry
                  in _encryption.ssss.analyzeEncryptedSecrets().entries)
                if (_essentialSecrets.contains(entry.key) &&
                    entry.value.intersection(unlocked).isEmpty)
                  entry.key,
            };

            // A key an earlier, failed run made and never showed may be one
            // of several here (changing the key leaves the old one beside
            // it), so it is tried on its own first, and the user is only
            // asked for what it does not open.
            final unshown = _unshownKey;
            if (unshown != null && oldKeys.any((k) => k.keyId == unshown.$1)) {
              await tryKey(unshown.$2);
            }
            if (unlocked.isEmpty || stranded().isNotEmpty) {
              final key = await _recoveryKeyFor(
                oldKeys.length == 1 ? oldKeys.single.keyId : null,
              );
              if (key == null) throw const EncryptionSetupCancelled();
              await tryKey(key);
            }
            if (unlocked.isEmpty || stranded().isNotEmpty) {
              throw EncryptionSetupException(l10n.recoveryKeyNotAccepted);
            }
            bootstrap.unlockedSsss();
          });

        // Some secrets are encrypted only under keys the account no longer
        // describes (or describes in a way no client here understands), so
        // no recovery key opens them. Going on leaves those entries exactly as
        // they are and moves everything readable to the new key: nothing that
        // could be read before becomes unreadable. Leftovers like that are
        // common on accounts other clients have reset or re-keyed.
        //
        // The exception is a secret this app depends on. If verification or
        // the message-key backup is among them, a new key would claim to
        // protect something it does not hold, so stop and say what is broken.
        case BootstrapState.askBadSsss:
          final bad = bootstrap.badSecrets();
          Logs().w(
            '[Hardline] Secrets no key on this account can decrypt: '
            '${describeUnreadableSecrets(client, bad)}',
          );
          final essential = bad.intersection(_essentialSecrets);
          if (essential.isEmpty) {
            bootstrap.ignoreBadSecrets(true);
          } else {
            run(
              () async => throw EncryptionSetupException(
                l10n.noRecoveryKeyOpensEssential(_describeEssential(essential)),
              ),
            );
          }

        case BootstrapState.askNewSsss:
          // No passphrase: a recovery key is a full-strength random secret,
          // whereas a passphrase is whatever the user thought of, protecting
          // exactly the same thing.
          createdKey = true;
          run(() => bootstrap.newSsss());

        case BootstrapState.askWipeCrossSigning:
          run(() => bootstrap.wipeCrossSigning(reset));

        case BootstrapState.askSetupCrossSigning:
          run(
            () => bootstrap.askSetupCrossSigning(
              setupMasterKey: true,
              setupSelfSigningKey: true,
              setupUserSigningKey: true,
            ),
          );

        case BootstrapState.askWipeOnlineKeyBackup:
          bootstrap.wipeOnlineKeyBackup(reset);

        // Worth doing in the same breath: without a backup, message history is
        // only as durable as the devices holding the keys.
        case BootstrapState.askSetupOnlineKeyBackup:
          run(() => bootstrap.askSetupOnlineKeyBackup(true));

        case BootstrapState.done:
          final newKey = bootstrap.newSsssKey;
          final key = newKey?.recoveryKey;
          if (newKey == null || key == null) {
            completer.completeError(
              EncryptionSetupException(l10n.setupFinishedWithoutProducing),
            );
          } else {
            run(() async {
              await _cacheMasterKeyFrom(newKey);
              _unshownKey = null;
              completer.complete(key);
            });
          }

        case BootstrapState.error:
          // Only a key this run made is unshown; one it opened was typed in.
          final newKey = bootstrap.newSsssKey;
          final created = newKey?.recoveryKey;
          if (newKey != null && created != null && createdKey) {
            _unshownKey = (newKey.keyId, created);
          }
          completer.completeError(
            EncryptionSetupException(
              bootstrap.errorResult?.error.toString() ??
                  l10n.settingUpEncryptionFailed,
            ),
          );
      }
    }

    encryption.bootstrap(onUpdate: drive);
    return completer.future.whenComplete(uia.cancel);
  }

  /// The secrets that must survive a key change. Losing any of them means the
  /// change silently broke something: verification (the three signing keys)
  /// or the history in the backup (the backup key).
  static const _essentialSecrets = {
    EventTypes.CrossSigningMasterKey,
    EventTypes.CrossSigningSelfSigning,
    EventTypes.CrossSigningUserSigning,
    EventTypes.MegolmBackup,
  };

  /// Which of them, as the `what` of `noRecoveryKeyOpensEssential`.
  static String _describeEssential(Set<String> types) {
    final verification = types.any((t) => t.startsWith('m.cross_signing.'));
    final backup = types.contains(EventTypes.MegolmBackup);
    if (verification && backup) return 'both';
    return verification ? 'verification' : 'backup';
  }

  /// Re-encrypts every secret this session holds under a new storage key,
  /// without the old one. Null when an essential secret is not available
  /// here, so the caller has to unlock the old storage instead.
  Future<String?> _changeFromSessionSecrets() async {
    final ssss = _encryption.ssss;
    final stored = ssss.analyzeEncryptedSecrets().keys.toSet();
    final needed = stored.intersection(_essentialSecrets);

    Future<Map<String, String>> cached() async => {
      for (final type in stored) type: ?await ssss.getCached(type),
    };

    var secrets = await cached();
    var missing = needed.difference(secrets.keys.toSet());
    if (missing.isNotEmpty) {
      // A session verified by another device is only ever sent the secrets it
      // asks for, and this SDK does not ask for the master key on its own.
      // Element does keep it, so ask the other verified sessions directly.
      for (final type in missing) {
        await ssss.request(type);
      }
      final deadline = DateTime.now().add(secretRequestTimeout);
      while (missing.isNotEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        secrets = await cached();
        missing = needed.difference(secrets.keys.toSet());
      }
    }
    if (missing.isNotEmpty) {
      Logs().i(
        '[Hardline] Changing the recovery key needs the old one: '
        'this session lacks $missing',
      );
      return null;
    }

    // Secrets outside the essential set that this session never saw stay as
    // they are, under the old key. Without that key they are unreadable today
    // anyway, and dropping them would make that permanent for whoever still
    // has it.
    final newKey = await ssss.createKey();
    // Added next to the old encryption first, so that a failure part-way
    // leaves the old key working for everything and the account unchanged in
    // effect: the new key is not the default until every secret has a copy.
    for (final entry in secrets.entries) {
      await newKey.store(entry.key, entry.value, add: true);
    }
    await ssss.setDefaultKeyId(newKey.keyId);
    // From here on the new key works; what follows only retires the old one.
    for (final entry in secrets.entries) {
      try {
        await newKey.validateAndStripOtherKeys(entry.key, entry.value);
      } catch (error, stack) {
        Logs().w(
          '[Hardline] Could not remove the old key from ${entry.key}',
          error,
          stack,
        );
      }
    }
    await _cacheMasterKeyFrom(newKey);
    final recoveryKey = newKey.recoveryKey;
    if (recoveryKey == null) {
      throw EncryptionSetupException(l10n.newKeyStoredBut);
    }
    return recoveryKey;
  }

  /// How long [changeRecoveryKey] waits for another session to send the
  /// master key before it asks for the current recovery key instead.
  @visibleForTesting
  static Duration secretRequestTimeout = const Duration(seconds: 15);

  /// Keeps the master key in this session's secret cache.
  ///
  /// The SDK caches the two other signing keys and the backup key on its own,
  /// but never the master key — without it, this session could not change the
  /// recovery key later without asking for the old one.
  Future<void> _cacheMasterKeyFrom(OpenSSSS key) async {
    const type = EventTypes.CrossSigningMasterKey;
    try {
      final secret = await key.getStored(type);
      final ciphertext = client.accountData[type]?.content
          .tryGetMap<String, Object?>('encrypted')
          ?.tryGetMap<String, Object?>(key.keyId)
          ?.tryGet<String>('ciphertext');
      if (ciphertext == null) return;
      await client.database.storeSSSSCache(type, key.keyId, ciphertext, secret);
    } catch (error, stack) {
      // Only a convenience for later; nothing here depends on it.
      Logs().w('[Hardline] Could not cache the master key', error, stack);
    }
  }

  /// Joins this session to cross-signing that already exists.
  ///
  /// `selfSign` unlocks secret storage, caches the cross-signing private keys,
  /// marks the master key verified and signs **this device** with the
  /// self-signing key. That last signature is the one other clients read.
  ///
  /// [fetchKeys]: also get the keys of the room list's last messages, in the
  /// background. Not for a session that is about to end.
  Future<void> signInWithRecoveryKey(
    String recoveryKey, {
    bool fetchKeys = true,
  }) async {
    final key = recoveryKey.trim();
    if (key.isEmpty) {
      throw EncryptionSetupException(l10n.enterRecoveryKey);
    }

    final encryption = _encryption;
    try {
      final handle = encryption.ssss.open(EventTypes.CrossSigningMasterKey);
      await handle.unlock(keyOrPassphrase: key, postUnlock: false);
      await handle.maybeCacheAll();
      // For the room list; an open chat asks for its own.
      if (fetchKeys) {
        unawaited(
          requestFromBackup([
            for (final room in client.rooms) ?room.lastEvent,
          ], newKey: true),
        );
      }
      await encryption.crossSigning.selfSign(openSsss: handle);
      await _cacheMasterKeyFrom(handle);
    } on InvalidPassphraseException {
      throw EncryptionSetupException(l10n.recoveryKeyNotAccepted);
    }
  }

  /// Answers the re-authentication the homeserver demands before it accepts
  /// new cross-signing keys.
  ///
  /// Uploading them goes through `uiaRequestBackground`, which publishes to
  /// `client.onUiaRequest` and then *waits*. Without a listener the bootstrap
  /// simply hangs, with nothing on screen to say why.
  StreamSubscription<UiaRequest> _handleUia() {
    return client.onUiaRequest.stream.listen((uia) async {
      if (uia.state != UiaRequestState.waitForUser) return;

      if (!uia.nextStages.contains(AuthenticationTypes.password)) {
        uia.cancel(
          EncryptionSetupException(l10n.homeserverWantsKindConfirmation),
        );
        return;
      }

      final password = await askPassword();
      final userId = client.userID;
      if (password == null || userId == null) {
        uia.cancel(const EncryptionSetupCancelled());
        return;
      }

      await uia.completeStage(
        AuthenticationPassword(
          session: uia.session,
          password: password,
          identifier: AuthenticationUserIdentifier(user: userId),
        ),
      );
    });
  }
}

enum _BootstrapMode { create, change, reset }

/// Says, for the log, why each of [types] cannot be decrypted: which key ids
/// it is encrypted under and what the account knows about each of them.
///
/// Only ids and algorithm names — never ciphertext.
@visibleForTesting
String describeUnreadableSecrets(Client client, Iterable<String> types) {
  String describeKey(String keyId) {
    final key = client.accountData['m.secret_storage.key.$keyId'];
    if (key == null) return '$keyId (key not on the account)';
    final algorithm = key.content.tryGet<String>('algorithm');
    return '$keyId (${algorithm ?? 'no algorithm'})';
  }

  return [
    for (final type in types)
      () {
        final encrypted = client.accountData[type]?.content
            .tryGetMap<String, Object?>('encrypted');
        final entries = encrypted?.entries ?? const [];
        final keys = [
          for (final entry in entries)
            entry.value is Map &&
                    (entry.value as Map)['ciphertext'] is String &&
                    (entry.value as Map)['iv'] is String &&
                    (entry.value as Map)['mac'] is String
                ? describeKey(entry.key)
                : '${entry.key} (malformed entry)',
        ];
        return '$type: ${keys.isEmpty ? 'no entries' : keys.join(', ')}';
      }(),
  ].join('; ');
}

/// A failure with a message worth putting in front of someone.
@immutable
class EncryptionSetupException implements Exception {
  const EncryptionSetupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The user backed out. Not an error, and not worth reporting as one.
@immutable
class EncryptionSetupCancelled implements Exception {
  const EncryptionSetupCancelled();

  @override
  String toString() => l10n.cancelled;
}
