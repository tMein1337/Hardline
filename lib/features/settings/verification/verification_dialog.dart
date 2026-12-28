// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/encryption.dart';

import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../encryption/encryption_setup_dialog.dart';
import '../encryption/encryption_status.dart';
import '../encryption/recovery_key_field.dart';
import 'qr_view.dart';
import 'sas_display.dart';
import 'verification_session.dart';
import '../../../l10n/l10n.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

part 'verification_floating.dart';

/// Drives one verification from either end.
///
/// The same dialog serves an outgoing request and an incoming one; which it is
/// only changes the first screen, because after that the protocol is
/// symmetrical.
class VerificationDialog extends ConsumerStatefulWidget {
  const VerificationDialog({super.key, required this.session, this.onGone});

  final VerificationSession session;

  /// Called when the dialog leaves the tree, however it does. See [show].
  final VoidCallback? onGone;

  /// Takes ownership of [session] and disposes it when the dialog closes.
  ///
  /// "Try again" after a failure closes the card with `true`: the old request
  /// is over for good, so a new one goes out to the same person or session
  /// and the card opens again on that.
  static Future<void> show(
    BuildContext context,
    VerificationSession session, {
    @visibleForTesting
    Future<KeyVerification?> Function(VerificationSession ended)? restart,
  }) async {
    openDialogs.value++;
    try {
      await _showLoop(context, session, restart: restart);
    } finally {
      openDialogs.value--;
    }
  }

  /// How many verification dialogs are up, or on their way between "Try
  /// again" and the next one. Anything that starts a verification checks
  /// it, so two dialogs never stack: the digits on screen must belong to
  /// one request beyond doubt. Counted here, not by each caller, so the
  /// settings, the corner card and a chat row in another window all see
  /// the same answer.
  /// Listenable, so whoever held something back while one was open can
  /// bring it up once none is.
  static final openDialogs = ValueNotifier<int>(0);

  /// See [openDialogs].
  static bool get anyOpen => openDialogs.value > 0;

  static Future<void> _showLoop(
    BuildContext context,
    VerificationSession session, {
    Future<KeyVerification?> Function(VerificationSession ended)? restart,
  }) async {
    var current = session;
    while (true) {
      // A dialog whose window closes under it (a chat in its own window) is
      // torn down without being popped, and showDialog never returns then.
      // Its state going away ends the wait instead, so the session is still
      // cancelled and whoever awaits this is released.
      final gone = Completer<bool?>();
      final retry = await Future.any([
        showDialog<bool>(
          context: context,
          // Dismissing by clicking away would silently abandon a
          // verification the other side is still waiting on. Every exit
          // goes through a button that cancels properly.
          barrierDismissible: false,
          builder: (_) => VerificationDialog(
            session: current,
            onGone: () {
              if (!gone.isCompleted) gone.complete(null);
            },
          ),
        ),
        gone.future,
      ]);
      await current.cancel();
      final ended = current;
      if (retry != true || !context.mounted) {
        ended.dispose();
        return;
      }

      // The card is gone by now: a new request that cannot go out says so
      // rather than leaving "Try again" without an answer.
      final notices = Notices.maybeOf(context);
      void failed() => notices?.failed(l10n.verificationFailed);
      final KeyVerification? next;
      try {
        next = await (restart ?? (s) => restartVerification(s.request))(ended);
      } catch (error) {
        debugPrint('Starting the verification again failed: $error');
        failed();
        return;
      } finally {
        ended.dispose();
      }
      if (next == null) {
        failed();
        return;
      }
      if (!context.mounted) {
        await next.cancel();
        next.dispose();
        return;
      }
      current = VerificationSession(next);
    }
  }

  @override
  ConsumerState<VerificationDialog> createState() => _VerificationDialogState();
}

class _VerificationDialogState extends ConsumerState<VerificationDialog> {
  VerificationSession get _session => widget.session;

  /// Set when the user switches representation for *this* verification.
  ///
  /// Deliberately not written back to the preference: needing to read the other
  /// device's emoji once says nothing about which code is easier to read in
  /// general, and silently rewriting a setting from inside a modal is a poor
  /// way to find out you changed it.
  SasDisplay? _override;

  /// The recovery key, typed straight into the floating card.
  final _recoveryKey = TextEditingController();

  SasDisplay get _display => resolveSasDisplay(
    _override ?? ref.watch(sasDisplayProvider),
    showsEmoji: _session.showsEmoji,
    showsDigits: _session.showsDigits,
  );

  @override
  void initState() {
    super.initState();
    _session.addListener(_onChanged);
  }

  @override
  void dispose() {
    _session.removeListener(_onChanged);
    _recoveryKey.dispose();
    widget.onGone?.call();
    super.dispose();
  }

  /// Whether the finished verification actually published a signature.
  ///
  /// Resolved once we reach `done`, because it is the difference between a
  /// result that changes what everyone sees and one that only changes what we
  /// see — and the user has no other way to tell them apart.
  bool? _signed;

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
    if (_session.state == KeyVerificationState.done && _signed == null) {
      unawaited(_resolveSigned());
    }
  }

  /// Sets up or unlocks encryption, then signs what the verification could
  /// not, and shows the result.
  Future<void> _fixIt({required bool needsSetup}) async {
    if (needsSetup) {
      await EncryptionSetupDialog.show(context);
    } else {
      await unlockWithRecoveryKey(context, ref);
    }
    await _session.signVerifiedKeys();
    await _resolveSigned();
  }

  Future<void> _resolveSigned() async {
    final signed = await _session.signedWithAccountKeys();
    if (mounted) setState(() => _signed = signed);
  }

  @override
  Widget build(BuildContext context) {
    return _floating(context);
  }

  /// The other side as the card names it: the device for one of our own
  /// sessions, the person otherwise.
  String get _peerName {
    if (_session.isSelfVerification) {
      return _session.deviceName ?? _session.deviceId ?? l10n.otherSession;
    }
    return _session.userId;
  }

  /// The floating card, as the design board draws it: this computer and the
  /// other side either side of a shield, the three steps, then the step.
  Widget _floating(BuildContext context) {
    final own = _session.isSelfVerification;
    final state = _session.state;
    final peer = _peerName;
    final ownSession = own ? l10n.otherSession : peer;
    final device = _session.deviceId;
    final peerLine = own ? [?_session.deviceName, ?device].join(' · ') : peer;

    final result = switch (state) {
      KeyVerificationState.done =>
        _signed == false ? _VerifyMark.warn : _VerifyMark.ok,
      KeyVerificationState.error => _VerifyMark.err,
      _ => _VerifyMark.wait,
    };

    final title = switch (state) {
      KeyVerificationState.askChoice when _session.showsQr => l10n.scanCode,
      KeyVerificationState.confirmQRScan => l10n.didWorkThere,
      KeyVerificationState.askAccept =>
        own ? l10n.verifyOtherSession : l10n.verifyPeer(peer),
      KeyVerificationState.askSas => l10n.doTheseMatch,
      KeyVerificationState.askSSSS => l10n.unlockAccountKeys,
      KeyVerificationState.done =>
        _signed == false
            ? l10n.verifiedComputerOnly
            : own
            ? l10n.sessionVerified2
            : l10n.peerVerified(peer),
      KeyVerificationState.error => l10n.verificationStopped,
      _ => l10n.waitingOwnSession(ownSession),
    };

    void close() => Navigator.of(context).pop();

    final Widget body;
    _VerifyAction? left;
    _VerifyAction? right;
    switch (state) {
      case KeyVerificationState.askAccept:
        body = _VerifyRequestFacts(
          text: own
              ? l10n.checkDeviceJustStarted
              : l10n.peerAskedVerifyAfterwards(peer),
          facts: [
            if (own) ...[
              if (_session.deviceName case final name?)
                (l10n.device, name, false),
              if (device != null) (l10n.sessionID, device, true),
            ] else
              (l10n.user, peer, true),
          ],
        );
        left = _VerifyAction.danger(l10n.decline, () async {
          await _session.reject();
          if (context.mounted) close();
        }, key: const Key('verification_decline'));
        right = _VerifyAction.primary(
          l10n.start,
          _session.accept,
          key: const Key('verification_start'),
        );
      case KeyVerificationState.askSas:
        body = _VerifyCompare(
          text: own
              ? l10n.peerShowsSameCode(peer)
              : l10n.comparePeerPersonCall(peer),
          emoji: _display == SasDisplay.emoji,
          emojis: _session.emojis,
          digits: _session.digitGroups,
          onShow: _session.showsEmoji && _session.showsDigits
              ? (emoji) => setState(
                  () =>
                      _override = emoji ? SasDisplay.emoji : SasDisplay.numbers,
                )
              : null,
        );
        left = _VerifyAction.danger(l10n.theyDonTMatch, () async {
          await _session.denyMatch();
          if (context.mounted) close();
        }, key: const Key('verification_no_match'));
        right = _VerifyAction.success(
          l10n.theyMatch,
          _session.confirmMatch,
          key: const Key('verification_match'),
        );
      case KeyVerificationState.askSSSS:
        body = _VerifyRecoveryKey(
          controller: _recoveryKey,
          onSubmit: _unlockTyped,
        );
        left = _VerifyAction.neutral(
          l10n.continueWithout,
          _session.skipSsss,
          key: const Key('verification_skip_key'),
        );
        right = _VerifyAction.primary(
          l10n.unlock,
          _unlockTyped,
          key: const Key('verification_unlock'),
          enabledBy: _recoveryKey,
        );
      case KeyVerificationState.done:
        body = _VerifyText(switch (_signed) {
          false => l10n.messagesCanDecryptedBut,
          _ when own => l10n.bothSessionsTrustEach(peer),
          _ => l10n.messagesPeerSSessions(peer),
        });
        if (_signed == false) {
          // Null while loading: offering "set up" to an account that only
          // needs unlocking is the smaller mistake.
          final needsSetup =
              ref.watch(encryptionStatusProvider).value?.needsSetup ?? true;
          left = _VerifyAction.neutral(
            l10n.later,
            close,
            key: const Key('verification_later'),
          );
          right = _VerifyAction.primary(
            needsSetup ? l10n.setUpEncryption : l10n.useRecoveryKey,
            () => _fixIt(needsSetup: needsSetup),
            key: const Key('verification_fix'),
          );
        } else {
          right = _VerifyAction.primary(
            l10n.done,
            close,
            key: const Key('verification_done'),
          );
        }
      case KeyVerificationState.askChoice when _session.showsQr:
        body = _QrChoice(session: _session, peer: ownSession);
        left = _session.canChooseSas
            ? _VerifyAction.neutral(
                l10n.compareEmojiInstead,
                _session.chooseSas,
                key: const Key('verification_choose_sas'),
              )
            : _VerifyAction.neutral(
                l10n.cancel,
                close,
                key: const Key('verification_cancel'),
              );
      case KeyVerificationState.confirmQRScan:
        body = _VerifyText(_qrScannedQuestion(ownSession));
        left = _VerifyAction.danger(l10n.doesnT, () async {
          await _session.denyQrScanned();
          if (context.mounted) close();
        }, key: const Key('verification_qr_denied'));
        right = _VerifyAction.success(
          l10n.yesDoes,
          _session.confirmQrScanned,
          key: const Key('verification_qr_confirmed'),
        );
      case KeyVerificationState.error:
        body = _VerifyText(describeVerificationEnd(_session));
        left = _VerifyAction.neutral(
          l10n.close,
          close,
          key: const Key('verification_close'),
        );
        // Answered on another device: that one carries on, there is nothing
        // to try again here.
        if (_session.canceledCode != 'm.accepted') {
          right = _VerifyAction.primary(
            l10n.tryAgain,
            () => Navigator.of(context).pop(true),
            key: const Key('verification_try_again'),
          );
        }
      case _:
        body = _VerifyWaiting(
          state == KeyVerificationState.waitingSas
              ? l10n.waitingPeerConfirm(peer)
              : l10n.waitingPeerAccept(peer),
        );
        left = _VerifyAction.neutral(
          l10n.cancel,
          close,
          key: const Key('verification_cancel'),
        );
    }

    return _VerificationCard(
      own: own,
      peer: peer,
      peerLine: peerLine,
      mark: result,
      step: verificationStep(state),
      title: title,
      body: body,
      left: left,
      right: right,
    );
  }

  Future<void> _unlockTyped() async {
    final key = _recoveryKey.text.trim();
    if (key.replaceAll(RegExp(r'\s'), '').length < 8) return;
    await _session.unlockSsss(key);
  }
}

/// A new request to whoever [ended] was with: the same session of ours, or
/// the same person. Null when their keys are no longer known.
Future<KeyVerification?> restartVerification(KeyVerification ended) async {
  final client = ended.client;
  final keys = client.userDeviceKeys[ended.userId];
  if (keys == null) return null;
  if (ended.userId == client.userID) {
    // A request to all our sessions has '*' here; a single one, its id.
    if (keys.deviceKeys[ended.deviceId] case final device?) {
      return device.startVerification();
    }
  }
  return keys.startVerification();
}

String _qrScannedQuestion(String other) => l10n.codeScannedDoesOther(other);

/// The QR code for the other device to scan, and what to do with it.
class _QrChoice extends StatelessWidget {
  const _QrChoice({required this.session, required this.peer});

  final VerificationSession session;
  final String peer;

  @override
  Widget build(BuildContext context) {
    final bytes = session.qrBytes;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          session.canChooseSas
              ? l10n.scanCameraPeerNo(peer)
              : l10n.scanCameraPeerChoose(peer),
          style: context.text.messageBody,
        ),
        const SizedBox(height: 14),
        if (bytes != null) QrView(data: bytes),
      ],
    );
  }
}

/// Where a verification is: 0 accept, 1 compare, 2 done.
int verificationStep(KeyVerificationState state) => switch (state) {
  KeyVerificationState.askChoice ||
  KeyVerificationState.askAccept ||
  KeyVerificationState.waitingAccept => 0,
  KeyVerificationState.askSas ||
  KeyVerificationState.waitingSas ||
  KeyVerificationState.showQRSuccess ||
  KeyVerificationState.confirmQRScan => 1,
  KeyVerificationState.askSSSS ||
  KeyVerificationState.done ||
  KeyVerificationState.error => 2,
};
