// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/encryption.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/app_layout.dart';
import '../../../theme/theme_context.dart';
import '../../common/mx_avatar.dart';
import '../../shell/floating/floating_card.dart';
import '../encryption/encryption_status.dart';
import '../sessions_provider.dart';
import 'verification_dialog.dart';
import 'verification_session.dart';
import '../../../l10n/l10n.dart';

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
  });

  final VerificationSession session;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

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
                      Text(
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

/// Raises the verification dialog wherever the user happens to be.
///
/// Mounted in the shell rather than in the settings screen on purpose: a
/// request arrives when the *other* device starts it, and requiring the user to
/// have the right pane already open would mean most requests are never seen.
class IncomingVerificationListener extends ConsumerStatefulWidget {
  const IncomingVerificationListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IncomingVerificationListener> createState() =>
      _IncomingVerificationListenerState();
}

class _IncomingVerificationListenerState
    extends ConsumerState<IncomingVerificationListener> {
  /// One at a time. A second dialog stacked on the first would hide which
  /// request the digits on screen belong to, and that is the one thing the user
  /// has to be certain of.
  bool _showing = false;

  /// A request waiting for an answer on the notification card. Floating
  /// layouts only: there the request does not take the window over.
  VerificationSession? _pending;

  @override
  void dispose() {
    _pending?.removeListener(_onPendingChanged);
    _pending?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(incomingVerificationProvider, (_, next) {
      final request = next.value;
      if (request == null || _showing || _pending != null) return;
      if (ref.read(layoutProvider).isFloating) {
        setState(() {
          _pending = VerificationSession(request)
            ..addListener(_onPendingChanged);
        });
      } else {
        _show(request);
      }
    });

    final pending = _pending;
    if (pending == null) return widget.child;
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 16,
          right: 16,
          width: 340,
          child: VerificationRequestCard(
            session: pending,
            onAccept: () => _answer(accept: true),
            onDecline: () => _answer(accept: false),
          ),
        ),
      ],
    );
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
    if (mounted) setState(() => _pending = null);
    return pending;
  }

  Future<void> _answer({required bool accept}) async {
    final session = _dropPending();
    if (session == null) return;
    if (!accept) {
      await session.reject();
      session.dispose();
      return;
    }
    // Answered first, so the card in the middle opens past its Accept step.
    await session.accept();
    await _present(session);
  }

  Future<void> _show(KeyVerification request) =>
      _present(VerificationSession(request));

  Future<void> _present(VerificationSession session) async {
    _showing = true;
    try {
      await VerificationDialog.show(context, session);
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
