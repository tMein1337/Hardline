// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'sas_digits.dart';
import '../../../l10n/l10n.dart';

/// One verification, wrapped so widgets can listen to it.
///
/// `KeyVerification` reports progress through a bare `onUpdate` callback rather
/// than a stream, so this adapts it to a [ChangeNotifier] instead of trying to
/// make it something it is not.
///
/// It also drives the two steps the SDK expects a client to take without asking
/// the user anything — see [_advance]. Leaving those to the UI would mean every
/// screen that starts a verification re-implements them, and forgetting one
/// looks like the other side simply never responding.
class VerificationSession extends ChangeNotifier {
  VerificationSession(this.request) {
    _wrapped.add(request);
    request.onUpdate = _onUpdate;
    // The request may already be past `askAccept` by the time we wrap it — an
    // outgoing one certainly is.
    _advance();
  }

  final KeyVerification request;

  /// Requests some session wraps right now. `KeyVerification` has a single
  /// `onUpdate`, so a second session on one of these would take it from the
  /// first, and disposing it would dispose the request under the first.
  static final Set<KeyVerification> _wrapped = Set.identity();

  /// Whether a session already wraps [request]. See [_wrapped].
  static bool wraps(KeyVerification request) => _wrapped.contains(request);

  /// Set once the session has been closed, so a late callback from the SDK
  /// cannot notify a disposed notifier.
  bool _closed = false;

  /// Which state [_advance] last acted on.
  ///
  /// The SDK calls `onUpdate` again from inside the very calls `_advance`
  /// makes, so without this the auto-continue would re-enter itself and send
  /// the same start event repeatedly.
  KeyVerificationState? _advancedFrom;

  KeyVerificationState get state => request.state;

  bool get isDone => request.isDone;

  /// True when this is one of our own sessions rather than another person's.
  bool get isSelfVerification => request.userId == request.client.userID;

  /// Whose sessions are being verified: ours, or the other person's.
  String get userId => request.userId;

  /// The other side's device, when known. Null for an in-room request that has
  /// not picked one yet.
  String? get deviceId => request.deviceId;

  /// The other side's device by the name its owner gave it, when this client
  /// has its keys. Null otherwise; show [deviceId] then.
  String? get deviceName {
    final id = deviceId;
    if (id == null) return null;
    final name = request
        .client
        .userDeviceKeys[request.userId]
        ?.deviceKeys[id]
        ?.deviceDisplayName;
    return (name == null || name.trim().isEmpty) ? null : name;
  }

  /// The decimal code, regrouped for reading. Empty outside [askSas].
  List<String> get digitGroups {
    final numbers = request.sasNumbers;
    if (numbers.length != 3) return const [];
    return sasDigitGroups(numbers);
  }

  /// The seven emoji, when the two sides agreed to that method.
  List<KeyVerificationEmoji> get emojis =>
      showsEmoji ? request.sasEmojis : const [];

  /// Which representations both ends agreed to.
  ///
  /// This is an intersection, not a choice: `short_authentication_string`
  /// carries every method each side knows, and both are usually left in it. So
  /// "emoji" and "decimal" are typically *both* valid, derived from the same
  /// shared secret, and each client independently decides which to draw.
  ///
  /// That is why showing only one used to make verification against Element
  /// impossible: Element leads with emoji, we drew digits, and the two are not
  /// comparable by eye even though the underlying check is identical. We now
  /// render everything that was agreed and let the user compare whichever their
  /// other device happens to show.
  bool get showsEmoji => request.sasTypes.contains('emoji');

  bool get showsDigits => request.sasTypes.contains('decimal');

  /// Whether this side can show a QR code for the other device to scan.
  ///
  /// Only offered, never scanned here: a desktop has no camera to count on.
  /// The phone scans, this side then asks whether the phone confirmed.
  bool get showsQr =>
      state == KeyVerificationState.askChoice &&
      request.qrCode != null &&
      request.possibleMethods.contains(EventTypes.QRShow);

  /// The bytes the QR code encodes (binary, as the spec defines them).
  Uint8List? get qrBytes {
    final bytes = request.qrCode?.qrDataRawBytes;
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  /// Whether this side may switch from the QR code to comparing emoji.
  ///
  /// Only the side that sent the request may send the start — see
  /// [_advance] for why the other order gives different codes on the two
  /// screens. The other side waits for the requester to choose.
  bool get canChooseSas =>
      state == KeyVerificationState.askChoice &&
      request.startedVerification &&
      request.possibleMethods.contains(EventTypes.Sas);

  /// Compare emoji instead of scanning.
  Future<void> chooseSas() =>
      _guard(() => request.continueVerification(EventTypes.Sas));

  /// "The other device shows a confirmation": it scanned this side's code
  /// and found the keys it expected.
  Future<void> confirmQrScanned() => _guard(request.acceptQRScanConfirmation);

  /// "It does not": cancel and sign nothing.
  Future<void> denyQrScanned() => _guard(() => request.cancel('m.user'));

  /// Why it ended, in the SDK's words. Null unless it was cancelled.
  String? get cancelReason => request.canceledReason ?? request.canceledCode;

  /// The spec's code for how it ended, `m.mismatched_sas` and the like.
  String? get canceledCode => request.canceledCode;

  Future<void> accept() => _guard(request.acceptVerification);

  Future<void> reject() => _guard(request.rejectVerification);

  /// "They match" — the only step that actually asserts anything.
  Future<void> confirmMatch() => _guard(request.acceptSas);

  /// "They don't match" — cancels and, more importantly, refuses to sign.
  Future<void> denyMatch() => _guard(request.rejectSas);

  /// Unlocks secret storage so the result can actually be signed.
  ///
  /// Reached at [KeyVerificationState.askSSSS]: the account has cross-signing
  /// but this session has never held the keys, so it can mark the other device
  /// verified locally and publish nothing.
  Future<void> unlockSsss(String recoveryKey) =>
      _guard(() => request.openSSSS(keyOrPassphrase: recoveryKey.trim()));

  /// Continues without the recovery key.
  ///
  /// The verification still completes and still lets message keys flow, but no
  /// signature is published — so every other client goes on showing the session
  /// as unverified. [signedWithAccountKeys] reports which of the two happened.
  Future<void> skipSsss() => _guard(() => request.openSSSS(skip: true));

  /// Whether the session just verified now carries a signature others can see.
  ///
  /// The difference between a verification that changes what Element shows and
  /// one that only changes what we show. Resolved rather than stored because
  /// the answer changes during the flow — unlocking secret storage mid-way is
  /// exactly what [unlockSsss] is for.
  ///
  /// **This asks about the device, not about us**, and the distinction is the
  /// whole point. It used to return `crossSigning.isCached()` — "does *this*
  /// client hold the account's signing keys" — which is a different question
  /// with a different answer whenever the *other* side is the one holding
  /// them. A new session verifying against an old one that has the keys is
  /// signed by that old one and shows as verified everywhere, while
  /// `isCached()` here says false; the dialog then announced "verified on this
  /// device only" about a session Element was already showing as verified.
  ///
  /// `crossVerified` is a valid signature chain up to a master key, which is
  /// exactly what any other client checks before drawing a session as trusted.
  /// The question `isCached()` answers — can *we* sign — is what
  /// `encryptionStatusProvider` reports, and it is what the dialog's fix-it
  /// button is driven by.
  Future<bool> signedWithAccountKeys() async {
    final client = request.client;
    final crossSigning = client.encryption?.crossSigning;
    if (crossSigning == null || !crossSigning.enabled) return false;

    // Whose device was verified: our own other session, or somebody else's.
    final device = client.userDeviceKeys[request.userId]?.deviceKeys[deviceId];
    if (device != null) return device.crossVerified;

    // No device to look at — an in-room verification that never named one.
    // Fall back to whether we could have signed anything, which is the old
    // behaviour and the best answer available without a device.
    return crossSigning.isCached();
  }

  /// Publishes the signatures this verification left out because this session
  /// could not sign at the time, once it can (after setting up encryption or
  /// unlocking it with the recovery key).
  ///
  /// The SDK signs the verified keys only at the moment it finishes; unlocking
  /// later signs this session and nothing else, so the peer would stay
  /// "verified on this device only".
  Future<void> signVerifiedKeys() async {
    final client = request.client;
    final crossSigning = client.encryption?.crossSigning;
    if (crossSigning == null ||
        !crossSigning.enabled ||
        !await crossSigning.isCached()) {
      return;
    }
    final keys = client.userDeviceKeys[request.userId];
    // Only what this verification (or an earlier one) marked verified here.
    final verified = <SignableKey>[
      for (final key in [keys?.masterKey, keys?.deviceKeys[deviceId]])
        if (key != null && key.directVerified) key,
    ];
    if (!crossSigning.signable(verified)) return;
    try {
      await crossSigning.sign(verified);
      // Re-read the keys so the new signature counts in
      // [signedWithAccountKeys] now, not at the next device list change.
      await client.updateUserDeviceKeys(additionalUsers: {request.userId});
    } catch (error, stack) {
      Logs().w('[Hardline] Signing the verified keys failed', error, stack);
    }
  }

  /// Ends an unfinished verification. Safe to call on a finished one.
  Future<void> cancel() async {
    if (request.isDone) return;
    await _guard(() => request.cancel());
  }

  void _onUpdate() {
    if (_closed) return;
    _advance();
    notifyListeners();
  }

  /// Handles the states that have exactly one sensible answer.
  ///
  /// `askSSSS` is deliberately **not** one of them. It used to be auto-skipped,
  /// which produced a dialog reporting success while publishing nothing —
  /// leaving the user with a green tick here and a warning in Element and no
  /// way to connect the two. It is now a question, because it is one.
  void _advance() {
    if (_closed || _advancedFrom == request.state) return;
    _advancedFrom = request.state;

    switch (request.state) {
      case KeyVerificationState.askChoice:
        // **Only the side that sent the request may send the start.**
        //
        // Not a stylistic choice: getting this wrong produces different codes
        // on the two screens while every other part of the protocol reports
        // success. The SAS bytes come from an HKDF info string that names the
        // *start* sender first:
        //
        //     MATRIX_KEY_VERIFICATION_SAS|<starter>|<accepter>|<transaction>
        //
        // and the SDK picks that order from `startedVerification` — a flag it
        // sets in `sendRequest()`, so it really means "we sent the request".
        // The two only coincide when the requester is also the starter.
        //
        // Accepting a request and then starting from here breaks exactly that.
        // Both ends send a start, the SDK resolves the glare by sorting
        // `userId|deviceId`, and when *our* start wins we are the starter while
        // the flag still says we are not — so we build the info string in the
        // opposite order to the other client. Different bytes, different emoji,
        // different digits, and a failed MAC that Element reports as "your
        // messages are not secure". Whether it happens depends on how two
        // device ids sort, which is what made it look intermittent.
        //
        // Waiting is not a deadlock: the requester always sends a start by
        // itself. With QR unadvertised `isQrSupported` is false, and the SDK
        // sends the start straight from its ready handler without asking.
        if (!request.startedVerification) break;

        // With a QR code on offer the person chooses: scan it with the
        // phone, or compare emoji (`chooseSas`).
        if (showsQr) break;

        if (request.possibleMethods.contains(EventTypes.Sas)) {
          unawaited(_guard(() => request.continueVerification(EventTypes.Sas)));
        } else {
          unawaited(_guard(() => request.cancel('m.unknown_method')));
        }

      case _:
        break;
    }
  }

  /// A failed step must not take the dialog down with it: the SDK has already
  /// moved the request to `error` with a reason, which is what the UI shows.
  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (error, stack) {
      debugPrint('Verification step failed: $error\n$stack');
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _wrapped.remove(request);
    request.onUpdate = null;
    request.dispose();
    super.dispose();
  }
}

/// Plain-language endings, because `m.mismatched_sas` is not an explanation.
String describeVerificationEnd(VerificationSession session) {
  final code = session.canceledCode;
  return switch (code) {
    'm.mismatched_sas' => l10n.codesDidNotMatch,
    'm.user' => l10n.cancelled2,
    'm.timeout' => l10n.otherSessionDidNot,
    'm.accepted' => l10n.answeredAnotherDevice,
    null => session.cancelReason ?? l10n.verificationFailed,
    _ => session.cancelReason ?? l10n.verificationFailedCode(code),
  };
}
