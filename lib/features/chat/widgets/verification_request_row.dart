// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../settings/verification/incoming_verification.dart';
import '../../settings/verification/verification_dialog.dart';
import '../verification_request.dart';

/// An in-room verification request, drawn as a card with its answer.
///
/// Before this the request was drawn as its fallback text, "… requested key
/// verification", with nothing to click: once the corner card was gone, the
/// chat had no way left to answer it.
///
/// Decline and Verify go through the same path as the corner card (see
/// [IncomingVerificationListener.answer]), so the two never answer one
/// request twice. A request that can no longer be answered offers a new one
/// instead of a dead button.
class VerificationRequestRow extends StatefulWidget {
  const VerificationRequestRow({super.key, required this.event, this.record});

  final Event event;

  /// What the room recorded about it. See `MessageItem`.
  final VerificationRecord? record;

  @override
  State<VerificationRequestRow> createState() => _VerificationRequestRowState();
}

class _VerificationRequestRowState extends State<VerificationRequestRow> {
  /// Redraws the row when the request runs out, which no event announces.
  Timer? _expiry;

  /// Redraws the row once [kVerificationFilingGrace] has passed, after which
  /// a request the SDK has not filed is taken as one it never will.
  Timer? _grace;
  bool _settled = false;

  /// A button was pressed and its answer is on its way.
  bool _busy = false;

  /// New requests the SDK files. It files one only after the timeline has
  /// drawn its event, and nothing else in the room changes when it does, so
  /// without this the row would never learn it can be answered.
  StreamSubscription<KeyVerification>? _filed;

  /// Trust in the other person changes through device lists, not room
  /// events, so the timeline does not redraw the row for it. Checked after
  /// every sync instead, and redrawn only when it changed.
  StreamSubscription<SyncUpdate>? _synced;
  bool? _trusted;

  @override
  void initState() {
    super.initState();
    _armExpiry();
    _grace = Timer(kVerificationFilingGrace, () {
      if (mounted) setState(() => _settled = true);
    });
    _filed = _client.onKeyVerificationRequest.stream.listen((request) {
      if (mounted && request.transactionId == _event.eventId) setState(() {});
    });
    _synced = _client.onSync.stream.listen((_) {
      if (!mounted) return;
      final now = _otherVerified;
      if (now == _trusted) return;
      // Trust lost since (their keys were reset): what went through here
      // no longer vouches for them.
      if (_trusted == true && !now) _doneHere.remove(_event.eventId);
      setState(() {});
    });
  }

  @override
  void didUpdateWidget(VerificationRequestRow old) {
    super.didUpdateWidget(old);
    if (old.event.eventId != widget.event.eventId) _armExpiry();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _grace?.cancel();
    unawaited(_filed?.cancel());
    unawaited(_synced?.cancel());
    super.dispose();
  }

  void _armExpiry() {
    _expiry?.cancel();
    final left = widget.event.originServerTs
        .add(kVerificationRequestLifetime)
        .difference(DateTime.now());
    if (left.isNegative) return;
    _expiry = Timer(left + const Duration(seconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  Event get _event => widget.event;
  Client get _client => _event.room.client;

  /// The SDK's own request, while it still holds one. In-room requests are
  /// filed under the request event's id.
  KeyVerification? get _live =>
      _client.encryption?.keyVerificationManager.getRequest(_event.eventId);

  /// Requests the SDK finished here, by event id. It forgets a finished
  /// request at the next sync, and the row should not forget with it.
  static final _doneHere = <String>{};

  bool get _mine => _event.senderId == _client.userID;

  /// Whom the request is for. In a group room it may be somebody else.
  String? get _to => _event.content.tryGet<String>('to');

  /// The person on the other side: whoever sent it, or whom we asked.
  String get _otherId => _mine ? (_to ?? '') : _event.senderId;

  String _nameOf(String userId) => displaySafeName(
    _event.room.unsafeGetUserFromMemoryOrFallback(userId).calcDisplayname(),
  );

  /// Whether we trust the other person. Their master key is what a user
  /// verification signs; the per-user status also counts every one of their
  /// devices, and one old device that is not cross-signed turns it into
  /// `unknownDevice` although the verification went through.
  bool get _otherVerified {
    final keys = _client.userDeviceKeys[_otherId];
    if (keys == null) return false;
    return keys.verified == UserVerifiedStatus.verified ||
        (keys.masterKey?.verified ?? false);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      debugPrint('Verification from the chat failed: $error');
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(l10n.verificationFailed)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _answer(KeyVerification request, {required bool accept}) =>
      _run(() async {
        final done = await IncomingVerificationListener.answer(
          context,
          request,
          accept: accept,
        );
        if (!done) _sayBusy();
      });

  /// Another verification is open: this one has to wait for it.
  void _sayBusy() {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(l10n.verifyRowBusy)));
  }

  /// A new request to the same person, in a direct chat with them.
  Future<void> _startNew() => _run(() async {
    final userId = _otherId;
    var keys = _client.userDeviceKeys[userId];
    if (keys == null) {
      await _client.updateUserDeviceKeys(additionalUsers: {userId});
      keys = _client.userDeviceKeys[userId];
    }
    if (keys == null) throw StateError('No keys known for $userId');
    if (!mounted) return;
    final done = await IncomingVerificationListener.start(
      context,
      keys.startVerification,
    );
    if (!done) _sayBusy();
  });

  @override
  Widget build(BuildContext context) {
    final live = _live;
    if (live?.state == KeyVerificationState.done) _doneHere.add(_event.eventId);
    final liveState = _doneHere.contains(_event.eventId)
        ? KeyVerificationState.done
        : live?.state;
    final mine = _mine;
    final record = widget.record ?? const VerificationRecord();
    _trusted = _otherVerified;
    final state = verificationRowState(
      mine: mine,
      forUs: _to == _client.userID,
      fromThisDevice:
          _event.content.tryGet<String>('from_device') == _client.deviceID,
      live: liveState,
      liveAtRequest:
          live != null &&
          (live.lastStep == null ||
              live.lastStep == EventTypes.KeyVerificationRequest),
      echo: _event.status == EventStatus.sending,
      failed: _event.status.isError,
      record: record,
      otherVerified: _trusted!,
      settled: _settled,
      sent: _event.originServerTs,
      now: DateTime.now(),
    );
    final who = _nameOf(_otherId);

    final String title;
    final String? subtitle;
    final _Mark mark;
    final List<Widget> actions;
    switch (state) {
      case VerificationRowState.open:
        title = l10n.whoWantsVerify(who);
        subtitle = l10n.verifyRowOpenSub(who);
        mark = _Mark.waiting;
        actions = [
          VerificationButton(
            key: const Key('verification_row_decline'),
            label: l10n.decline,
            danger: true,
            compact: true,
            onPressed: () => _answer(live!, accept: false),
          ),
          VerificationButton(
            key: const Key('verification_row_accept'),
            label: l10n.verify,
            compact: true,
            onPressed: () => _answer(live!, accept: true),
          ),
        ];
      case VerificationRowState.arriving:
        title = l10n.whoWantsVerify(who);
        subtitle = null;
        mark = _Mark.busy;
        actions = const [];
      case VerificationRowState.waiting:
        title = l10n.verifyRowYouAsked(who);
        subtitle = l10n.verifyRowWaitingSub(who);
        mark = _Mark.busy;
        actions = [
          if (live != null)
            VerificationButton(
              key: const Key('verification_row_cancel'),
              label: l10n.cancel,
              neutral: true,
              compact: true,
              onPressed: () => _run(() => live.cancel('m.user')),
            ),
        ];
      case VerificationRowState.elsewhere:
        title = mine ? l10n.verifyRowYouAsked(who) : l10n.whoWantsVerify(who);
        subtitle = mine
            ? l10n.verifyRowElsewhereSub
            : l10n.verifyRowAnsweredElsewhere;
        mark = _Mark.waiting;
        actions = const [];
      case VerificationRowState.failed:
        title = l10n.verifyRowYouAsked(who);
        subtitle = l10n.verificationFailed;
        mark = _Mark.ended;
        actions = [
          VerificationButton(
            key: const Key('verification_row_again'),
            label: l10n.tryAgain,
            neutral: true,
            compact: true,
            onPressed: _startNew,
          ),
        ];
      case VerificationRowState.interrupted:
        title = l10n.verifyRowYouAsked(who);
        subtitle = l10n.verifyRowInterrupted;
        mark = _Mark.ended;
        actions = [
          VerificationButton(
            key: const Key('verification_row_again'),
            label: l10n.tryAgain,
            neutral: true,
            compact: true,
            onPressed: _startNew,
          ),
        ];
      case VerificationRowState.others:
        title = l10n.verifyRowOthers(
          _nameOf(_event.senderId),
          _nameOf(_to ?? ''),
        );
        subtitle = null;
        mark = _Mark.ended;
        actions = const [];
      case VerificationRowState.active:
        title = l10n.verifyRowActive;
        subtitle = null;
        mark = _Mark.busy;
        actions = const [];
      case VerificationRowState.verified:
        title = l10n.verifyRowVerified(who);
        subtitle = null;
        mark = _Mark.verified;
        actions = const [];
      case VerificationRowState.finishedUntrusted:
        title = l10n.verifyRowFinished;
        subtitle = l10n.verifyRowNotTrustedHere(who);
        mark = _Mark.ended;
        actions = [_verifyAgain(who)];
      case VerificationRowState.cancelled:
        final end = record.end;
        title = l10n.verifyRowCancelled;
        subtitle = switch (end?.code) {
          'm.mismatched_sas' ||
          'm.key_mismatch' ||
          'm.mismatched_commitment' => l10n.verifyRowMismatch,
          'm.timeout' => l10n.verifyRowTimedOut,
          _ when end?.by == null => null,
          _ when end!.by == _client.userID => l10n.verifyRowYouCancelled,
          _ => l10n.verifyRowWhoCancelled(_nameOf(end.by!)),
        };
        mark = _Mark.ended;
        actions = _otherVerified ? const [] : [_verifyAgain(who)];
      case VerificationRowState.expired:
        final verified = _otherVerified;
        title = mine ? l10n.verifyRowYouAsked(who) : l10n.verifyRowExpired;
        subtitle = verified
            ? l10n.verifyRowAlreadyVerified(who)
            : mine
            ? l10n.verifyRowNoAnswer(who)
            : l10n.verifyRowExpiredSub;
        mark = verified ? _Mark.verified : _Mark.ended;
        actions = verified
            ? const []
            : [
                mine
                    ? VerificationButton(
                        key: const Key('verification_row_again'),
                        label: l10n.tryAgain,
                        neutral: true,
                        compact: true,
                        onPressed: _startNew,
                      )
                    : _verifyAgain(who),
              ];
    }

    return _RowCard(
      title: title,
      subtitle: subtitle,
      mark: mark,
      busy: _busy,
      actions: actions,
    );
  }

  Widget _verifyAgain(String who) => VerificationButton(
    key: const Key('verification_row_again'),
    label: l10n.verifyRowVerifyWho(who),
    neutral: true,
    compact: true,
    onPressed: _startNew,
  );
}

/// The shield at the start of the card.
enum _Mark { waiting, busy, verified, ended }

class _RowCard extends StatelessWidget {
  const _RowCard({
    required this.title,
    required this.subtitle,
    required this.mark,
    required this.busy,
    required this.actions,
  });

  final String title;
  final String? subtitle;
  final _Mark mark;
  final bool busy;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (Color fill, Color ink, IconData icon) = switch (mark) {
      _Mark.verified => (
        colors.success,
        colors.textOnAccent,
        Icons.verified_user_outlined,
      ),
      _Mark.ended => (
        colors.textHeader.withValues(alpha: 0.06),
        colors.textMuted,
        Icons.remove_moderator_outlined,
      ),
      _Mark.waiting || _Mark.busy => (
        colors.textHeader.withValues(alpha: 0.1),
        colors.textHeader,
        Icons.shield_outlined,
      ),
    };
    final spinning = busy || mark == _Mark.busy;

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          key: const Key('verification_request_row'),
          decoration: ShapeDecoration(
            color: colors.attachmentCard,
            shape: context.shapes.rounded(
              14,
              BorderSide(color: colors.attachmentCardBorder),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: fill,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 18, color: ink),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: context.text.username.copyWith(
                              color: colors.textHeader,
                            ),
                          ),
                          if (subtitle != null || spinning) ...[
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                if (spinning) ...[
                                  SizedBox.square(
                                    dimension: 11,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.6,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (subtitle case final text?)
                                  Flexible(
                                    child: Text(
                                      text,
                                      style: context.text.subtitle,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12, left: 50),
                    child: IgnorePointer(
                      ignoring: busy,
                      child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
