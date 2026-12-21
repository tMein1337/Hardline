// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_media_web.dart';
import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';

/// Where to allow the microphone again, in the words of the browser that
/// refused it.
String micBlockedHint(BrowserKind kind) => switch (kind) {
  BrowserKind.safari => l10n.micBlockedSafari,
  BrowserKind.chrome => l10n.micBlockedChrome,
  BrowserKind.firefox => l10n.micBlockedFirefox,
  BrowserKind.other => l10n.micBlockedOther,
};

/// Said when the browser refused the microphone: the call goes on without
/// it, and this says where to allow it and offers to ask again.
///
/// A phone shows it in place of the tiles; a desktop browser shows it above
/// the call footer.
class MicBlockedCard extends StatefulWidget {
  const MicBlockedCard({
    super.key,
    required this.onTryAgain,
    required this.onListenOnly,
    this.problem = MicProblem.refused,
    this.browser,
  });

  /// Why there is no microphone; picks the title and what to do.
  final MicProblem problem;

  /// Asks the browser again. Answers whether the microphone works now.
  final Future<bool> Function() onTryAgain;

  /// Puts the card away; the call stays without a microphone.
  final VoidCallback onListenOnly;

  /// Which browser's directions to give; the running one when null.
  final BrowserKind? browser;

  @override
  State<MicBlockedCard> createState() => _MicBlockedCardState();
}

class _MicBlockedCardState extends State<MicBlockedCard> {
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      SemanticsService.sendAnnouncement(
        View.of(context),
        _title,
        Directionality.of(context),
      );
    });
  }

  String get _title => switch (widget.problem) {
    MicProblem.refused => l10n.micBlocked,
    MicProblem.missing => l10n.micMissing,
    MicProblem.busy => l10n.micBusy,
  };

  String get _hint => switch (widget.problem) {
    MicProblem.refused => micBlockedHint(widget.browser ?? browserKind()),
    MicProblem.missing => l10n.micMissingHint,
    MicProblem.busy => l10n.micBusyHint,
  };

  Future<void> _tryAgain() async {
    setState(() => _asking = true);
    try {
      await widget.onTryAgain();
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final buttonShape = context.shapes.rounded(12);
    return Container(
      key: const Key('mic_blocked_card'),
      padding: const EdgeInsets.all(18),
      decoration: ShapeDecoration(
        color: colors.cardSurface,
        shape: context.shapes.rounded(
          22,
          BorderSide(color: colors.danger.withValues(alpha: 0.45)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.mic_off, size: 20, color: colors.danger),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _title,
                  style: text.title.copyWith(
                    fontSize: text.sized(16),
                    color: colors.textHeader,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _hint,
            style: text.messageBody.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(l10n.micBlockedListening, style: text.subtitle),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: FilledButton(
                    key: const Key('mic_blocked_try_again'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.accent,
                      foregroundColor: colors.textOnAccent,
                      shape: buttonShape,
                    ),
                    onPressed: _asking ? null : _tryAgain,
                    child: Text(l10n.tryAgain),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton(
                    key: const Key('mic_blocked_listen_only'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textHeader,
                      side: BorderSide(color: colors.cardBorder),
                      shape: buttonShape,
                    ),
                    onPressed: widget.onListenOnly,
                    child: Text(l10n.listenOnly),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
