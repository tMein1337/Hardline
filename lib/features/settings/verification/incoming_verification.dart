// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../shell/floating/floating_card.dart';
import '../encryption/encryption_status.dart';
import '../sessions_provider.dart';
import '../../chat/verification_request.dart';
import 'verification_dialog.dart';
import 'verification_session.dart';
import '../../../l10n/l10n.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

/// Verification requests started by somebody else.
///
/// The SDK only publishes these when `Client.verificationMethods` is non-empty;
/// it discards every `m.key.verification.*` event otherwise, silently. See the
/// constructor in `matrix_bootstrap.dart`.
final incomingVerificationProvider = StreamProvider<KeyVerification>((ref) {
  return ref.watch(clientProvider).onKeyVerificationRequest.stream;
});

/// "Someone wants to verify": the request as a card in the corner, so it
/// does not interrupt whatever the user is doing until they answer.
class VerificationRequestCard extends StatelessWidget {
  const VerificationRequestCard({
    super.key,
    required this.session,
    required this.onAccept,
    required this.onDecline,
    this.onLater,
  });

  final VerificationSession session;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  /// Puts the card away without answering; see [VerificationLaterNotice].
  final VoidCallback? onLater;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final own = session.isSelfVerification;
    final device = session.deviceName ?? session.deviceId;
    final who = own ? (device ?? l10n.anotherSessions) : session.userId;
    // The listener lays this card over the shell's Scaffold, not inside it,
    // so there is no Material above it. Without one, Text falls back to
    // Flutter's debug style: yellow double underline.
    return Material(
      type: MaterialType.transparency,
      child: FloatingCard(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: Column(
          key: const Key('verification_request_card'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (own)
                  Container(
                    width: 38,
                    height: 38,
                    decoration: ShapeDecoration(
                      color: colors.textHeader.withValues(alpha: 0.08),
                      shape: shapes.rounded(11),
                    ),
                    child: Icon(
                      Icons.laptop_outlined,
                      size: 19,
                      color: colors.textHeader,
                    ),
                  )
                else
                  MxAvatar(name: who, seed: who, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmojiText(
                        own
                            ? l10n.whoWantsVerifySession(who)
                            : l10n.whoWantsVerify(who),
                        style: context.text.username.copyWith(
                          color: colors.textHeader,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        own
                            ? l10n.startedDeviceOnlyAccept
                            : l10n.onlyAcceptIfExpect,
                        style: context.text.subtitle,
                      ),
                    ],
                  ),
                ),
                if (onLater case final later?) ...[
                  const SizedBox(width: 6),
                  _SmallClose(
                    key: const Key('verification_request_later'),
                    tooltip: l10n.later,
                    onTap: later,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(left: 50),
              child: Row(
                children: [
                  VerificationButton(
                    key: const Key('verification_request_decline'),
                    label: l10n.decline,
                    danger: true,
                    compact: true,
                    onPressed: onDecline,
                  ),
                  const SizedBox(width: 8),
                  VerificationButton(
                    key: const Key('verification_request_accept'),
                    label: l10n.verify,
                    compact: true,
                    onPressed: onAccept,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What is left of a request card put away with "Later": one line in the
/// same corner, to bring the card back while the request is still open.
class VerificationLaterNotice extends StatelessWidget {
  const VerificationLaterNotice({
    super.key,
    required this.onShow,
    required this.onClose,
  });

  final VoidCallback onShow;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: FloatingCard(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(
          key: const Key('verification_later_notice'),
          children: [
            Expanded(
              child: Text(
                l10n.verificationRequestSetAside,
                style: context.text.subtitle,
              ),
            ),
            const SizedBox(width: 8),
            VerificationButton(
              key: const Key('verification_later_show'),
              label: l10n.showLabel,
              compact: true,
              neutral: true,
              onPressed: onShow,
            ),
            const SizedBox(width: 4),
            _SmallClose(
              key: const Key('verification_later_close'),
              tooltip: l10n.close,
              onTap: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

/// The small × in the corner of the request card and its notice.
class _SmallClose extends StatelessWidget {
  const _SmallClose({super.key, required this.tooltip, required this.onTap});

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => Container(
          width: 24,
          height: 24,
          decoration: ShapeDecoration(
            color: hovered ? colors.cardSelected : null,
            shape: context.shapes.rounded(7),
          ),
          child: Icon(Icons.close, size: 13, color: colors.textMuted),
        ),
      ),
    );
  }
}

/// Raises the verification dialog wherever the user happens to be.
///
/// Mounted in the shell rather than in the settings screen on purpose: a
/// request arrives when the *other* device starts it, and requiring the user to
/// have the right pane already open would mean most requests are never seen.
class IncomingVerificationListener extends ConsumerStatefulWidget {
  const IncomingVerificationListener({super.key, required this.child});

  final Widget child;

  /// Answers [request] from somewhere other than the corner card, such as
  /// its row in the chat.
  ///
  /// Goes through the main window's listener, so the corner card showing
  /// the same request goes away and only one dialog opens. That matters
  /// beyond tidiness: `KeyVerification` has a single `onUpdate`, and a
  /// second [VerificationSession] on the same request would take it from
  /// the first. A chat in its own window is not below the listener but
  /// shares its client, so it is found through [_active] rather than the
  /// widget tree. The dialog opens in the window that asked, over its root
  /// navigator, which outlives the row ("Try again" needs it after the row
  /// is gone); if that window closes, [VerificationDialog.show] still
  /// returns and cancels.
  ///
  /// Returns false when an accept was not made because another verification
  /// is open; a decline always goes through.
  static Future<bool> answer(
    BuildContext context,
    KeyVerification request, {
    required bool accept,
  }) async {
    final listener = _active;
    if (listener != null && listener.mounted) {
      return listener._answerRequest(
        request,
        accept: accept,
        over: Navigator.of(context, rootNavigator: true).context,
      );
    }
    // No shell at all (tests, or the app is shutting down).
    if (accept && VerificationDialog.anyOpen) return false;
    final session = VerificationSession(request);
    if (!accept) {
      await session.reject();
      session.dispose();
      return true;
    }
    await session.accept();
    if (!context.mounted) {
      await session.cancel();
      session.dispose();
      return true;
    }
    await VerificationDialog.show(context, session);
    return true;
  }

  /// Starts a new verification with [begin] and shows it over [context]'s
  /// window, as [answer] does, under the same one-dialog rule. Does nothing
  /// while another verification dialog is open or on its way, and returns
  /// false then.
  static Future<bool> start(
    BuildContext context,
    Future<KeyVerification> Function() begin,
  ) async {
    final listener = _active;
    final guarded = listener != null && listener.mounted;
    if (VerificationDialog.anyOpen || (guarded && listener._showing)) {
      return false;
    }
    final over = Navigator.of(context, rootNavigator: true).context;
    if (guarded) listener._showing = true;
    try {
      final request = await begin();
      if (!over.mounted) {
        unawaited(request.cancel('m.user'));
        request.dispose();
        return true;
      }
      await VerificationDialog.show(over, VerificationSession(request));
      return true;
    } finally {
      if (guarded) listener._dialogClosed();
    }
  }

  @override
  ConsumerState<IncomingVerificationListener> createState() =>
      _IncomingVerificationListenerState();
}

/// The mounted listener. There is one shell per process, and a chat in its
/// own window runs in the same process, under the same client.
_IncomingVerificationListenerState? _active;

class _IncomingVerificationListenerState
    extends ConsumerState<IncomingVerificationListener> {
  @override
  void initState() {
    super.initState();
    _active = this;
    // A dialog that did not come through here (or closed after its owner)
    // may be the last thing holding [_queued] back.
    VerificationDialog.openDialogs.addListener(_promoteQueued);
  }

  /// One at a time. A second dialog stacked on the first would hide which
  /// request the digits on screen belong to, and that is the one thing the user
  /// has to be certain of. Set from before an accept's round trip until the
  /// dialog has closed; see also [VerificationDialog.anyOpen].
  bool _showing = false;

  /// Whether a new verification has to wait.
  bool get _busy => _showing || VerificationDialog.anyOpen;

  /// The newest request that came in while [_busy]. Shown on the corner card
  /// once the dialog closes, if it can still be answered, rather than lost.
  KeyVerification? _queued;

  /// When [_queued] came in. The SDK keeps an unanswered request alive as
  /// long as it syncs, so its ten minutes are counted here.
  DateTime? _queuedAt;

  /// Ends [_showing] and brings up what [_queued] kept.
  void _dialogClosed() {
    _showing = false;
    _promoteQueued();
  }

  /// Puts [_queued] on the corner card once nothing is [_busy] any more.
  void _promoteQueued() {
    final queued = _queued;
    final queuedAt = _queuedAt;
    if (!mounted || queued == null || _busy) return;
    _queued = null;
    _queuedAt = null;
    if (queued.state != KeyVerificationState.askAccept ||
        VerificationSession.wraps(queued) ||
        (queuedAt != null &&
            DateTime.now().difference(queuedAt) >=
                kVerificationRequestLifetime)) {
      return;
    }
    if (_pending != null) {
      // A card nobody can see gives way, as in the listener above.
      if (!_hidden) return;
      _dropPending()?.dispose();
    }
    setState(() {
      _pending = VerificationSession(queued)..addListener(_onPendingChanged);
    });
  }

  /// A request waiting for an answer on the notification card. Floating
  /// layouts only: there the request does not take the window over.
  VerificationSession? _pending;

  /// The request card was put away with "Later": only the notice shows.
  bool _later = false;

  /// The notice was closed too. The request stays open until it times out
  /// or the other side gives up, but nothing shows it, so a new request may
  /// take its place.
  bool _hidden = false;

  @override
  void dispose() {
    if (identical(_active, this)) _active = null;
    VerificationDialog.openDialogs.removeListener(_promoteQueued);
    _pending?.removeListener(_onPendingChanged);
    _pending?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(incomingVerificationProvider, (_, next) {
      final request = next.value;
      if (request != null) unawaited(_offer(request));
    });

    final pending = _pending;
    if (pending == null || _hidden) return widget.child;
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 16,
          right: 16,
          width: 340,
          child: _later
              ? VerificationLaterNotice(
                  onShow: () => setState(() => _later = false),
                  onClose: () => setState(() => _hidden = true),
                )
              : VerificationRequestCard(
                  session: pending,
                  onAccept: () => _answer(accept: true),
                  onDecline: () => _answer(accept: false),
                  onLater: () => setState(() => _later = true),
                ),
        ),
      ],
    );
  }

  /// Shows [request] on the corner card, or keeps it for later.
  Future<void> _offer(KeyVerification request) async {
    // The SDK files every in-room request it sees, whoever it is for. In a
    // group room that includes Bob asking Carol, which is not ours to
    // answer; the request event says whom it is for.
    if (request.room case final room?) {
      final id = request.transactionId;
      Event? event;
      try {
        event = id == null ? null : await room.getEventById(id);
      } catch (error) {
        debugPrint('Looking up a verification request failed: $error');
      }
      if (!mounted) return;
      if (event != null) {
        if (event.content.tryGet<String>('to') != room.client.userID) return;
      } else if (!room.isDirectChat) {
        // Whom it is for cannot be told. In a direct chat it can only be
        // us; in a group room its row in the chat still offers it to the
        // right person.
        return;
      }
      // Answered from the chat row meanwhile.
      if (request.state != KeyVerificationState.askAccept ||
          VerificationSession.wraps(request)) {
        return;
      }
    }
    if (_busy) {
      _queued = request;
      _queuedAt = DateTime.now();
      return;
    }
    if (_pending != null) {
      if (!_hidden) return;
      // Left unanswered: it goes on waiting for its timeout unseen.
      _dropPending()?.dispose();
    }
    setState(() {
      _pending = VerificationSession(request)..addListener(_onPendingChanged);
    });
  }

  /// The other side gave up, or another session answered.
  void _onPendingChanged() {
    final pending = _pending;
    if (pending == null || !mounted) return;
    if (pending.state == KeyVerificationState.askAccept) return;
    _dropPending();
    // Nobody else will: [_answer] disposes only what it took itself. Not now,
    // because this runs inside the session's own notifyListeners, and not
    // before the card that still shows it has been rebuilt away.
    WidgetsBinding.instance.addPostFrameCallback((_) => pending.dispose());
  }

  VerificationSession? _dropPending() {
    final pending = _pending;
    pending?.removeListener(_onPendingChanged);
    if (mounted) {
      setState(() {
        _pending = null;
        _later = false;
        _hidden = false;
      });
    }
    return pending;
  }

  Future<void> _answer({required bool accept}) async {
    // Another verification is open or on its way, from a chat row or the
    // settings: the card stays, to be answered once that one is done.
    if (accept && _busy) {
      Notices.maybeOf(context)?.info(l10n.verifyRowBusy);
      return;
    }
    final session = _dropPending();
    if (session == null) return;
    if (!accept) {
      await session.reject();
      session.dispose();
      return;
    }
    // Held from before the accept, not only once the dialog is up, so
    // nothing else can start one during the round trip.
    _showing = true;
    try {
      // Answered first, so the card in the middle opens past its Accept step.
      await session.accept();
      await _present(session);
    } finally {
      _dialogClosed();
    }
  }

  /// See [IncomingVerificationListener.answer].
  Future<bool> _answerRequest(
    KeyVerification request, {
    required bool accept,
    required BuildContext over,
  }) async {
    // One dialog at a time, for the reason given at [_showing]. The row
    // that asked stays as it is and can be used once this one is closed.
    // A decline opens nothing, so it always goes through.
    if (accept && _busy) return false;
    final VerificationSession session;
    if (!identical(_pending?.request, request) &&
        VerificationSession.wraps(request)) {
      // An open dialog is already running it; this row has not caught up.
      return true;
    }
    if (identical(_pending?.request, request)) {
      // The corner card's own session: taken over, so the card goes and
      // nothing else wraps the request.
      session = _dropPending()!;
    } else {
      session = VerificationSession(request);
    }
    if (!accept) {
      await session.reject();
      session.dispose();
      return true;
    }
    // See [_answer]: held across the accept's round trip.
    _showing = true;
    try {
      await session.accept();
      if (!mounted || !over.mounted) {
        await session.cancel();
        session.dispose();
        return true;
      }
      // See [IncomingVerificationListener.answer] for where it opens.
      await _present(session, over);
      return true;
    } finally {
      _dialogClosed();
    }
  }

  Future<void> _present(
    VerificationSession session, [
    BuildContext? over,
  ]) async {
    _showing = true;
    try {
      await VerificationDialog.show(over ?? context, session);
    } finally {
      _showing = false;
    }

    // The same refresh the outgoing path does in `sessions_pane.dart`, and for
    // a sharper reason. `deviceListProvider` is a plain `FutureProvider` over
    // `/devices`, so it is fetched once per client and cached; the sync tick
    // can recompute a badge from the local key store but can never add a row
    // the cached response did not contain. A session that verified itself into
    // existence from another machine is exactly that row — without this it does
    // not appear until the app is restarted.
    if (!mounted) return;
    ref.invalidate(deviceListProvider);
    ref.invalidate(encryptionStatusProvider);
  }
}
