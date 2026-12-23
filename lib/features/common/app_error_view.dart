// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../theme/theme_context.dart';
import '../../l10n/l10n.dart';

/// Full-screen failure state with a retry affordance.
///
/// Used for bootstrap failures (a corrupt or locked database, most likely),
/// where the alternative is a blank window with no explanation.
class AppErrorView extends StatelessWidget {
  const AppErrorView({
    super.key,
    required this.error,
    this.title,
    this.onRetry,
    this.transparent = false,
  });

  /// See [AppSplash.transparent].
  final bool transparent;

  final Object error;
  final String? title;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: transparent
          ? Colors.transparent
          : colors.timelineBackground,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, color: colors.danger, size: 40),
                const SizedBox(height: 16),
                Text(
                  title ?? l10n.somethingWentWrong,
                  style: context.text.title,
                ),
                const SizedBox(height: 8),
                SelectableText(
                  error.toString(),
                  style: context.text.subtitle,
                  maxLines: 8,
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 24),
                  FilledButton(onPressed: onRetry, child: Text(l10n.tryAgain)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
