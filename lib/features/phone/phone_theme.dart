// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/metrics.dart';
import '../../theme/shapes.dart';
import '../../theme/theme_controller.dart';
import 'phone_layout.dart';

/// The phone layout is drawn in the floating shapes whatever layout was
/// chosen for a wider window.
///
/// Sits above the navigator, so pages, sheets and dialogs opened from the
/// phone layout look like it too, not only the shell.
class PhoneTheme extends ConsumerWidget {
  const PhoneTheme({super.key, required this.child});

  final Widget child;

  // Always the same Theme above the navigator, only its data changes: a
  // widget that came and went there would rebuild every open page.
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final shapes = theme.extension<AppShapes>();
    final floating =
        !isPhoneLayout(context) || shapes == null || shapes.floating
        ? theme
        : theme.copyWith(
            extensions: [
              for (final e in theme.extensions.values)
                if (e is! AppShapes) e,
              // Corners, rows and card backgrounds all follow from the
              // layout, not only the flag.
              AppShapes.from(
                ref.watch(themeShapeProvider),
                floating: true,
                metrics: theme.extension<AppMetrics>() ?? AppMetrics.standard,
              ),
            ],
          );
    return Theme(data: floating, child: child);
  }
}
