// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../theme/shapes.dart';
import 'phone_layout.dart';

/// The phone layout is drawn in the floating shapes whatever layout was
/// chosen for a wider window.
///
/// Sits above the navigator, so pages, sheets and dialogs opened from the
/// phone layout look like it too, not only the shell.
class PhoneTheme extends StatelessWidget {
  const PhoneTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isPhoneLayout(context)) return child;
    final theme = Theme.of(context);
    final shapes = theme.extension<AppShapes>();
    if (shapes == null || shapes.floating) return child;
    return Theme(
      data: theme.copyWith(
        extensions: [
          for (final e in theme.extensions.values)
            if (e is! AppShapes) e,
          shapes.copyWith(floating: true),
        ],
      ),
      child: child,
    );
  }
}
