// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

/// Where something that takes a while says how it went.
///
/// Taken from [BuildContext] before the wait. A page over the whole window
/// has a messenger of its own, since it covers the app's; once that page is
/// gone the app's is the one to be seen.
class Notices {
  Notices.of(BuildContext context)
    : _page = ScaffoldMessenger.maybeOf(context),
      _app = switch (Navigator.maybeOf(context, rootNavigator: true)) {
        final navigator? => ScaffoldMessenger.maybeOf(navigator.context),
        null => null,
      };

  final ScaffoldMessengerState? _page;
  final ScaffoldMessengerState? _app;

  /// Says [text] where it can be seen. [closing] when the page is about to
  /// go, and would take the notice with it.
  void show(String text, {bool closing = false}) {
    final page = _page;
    final app = _app;
    final target = page != null && page.mounted && !(closing && app != null)
        ? page
        : app;
    if (target == null || !target.mounted) return;
    target.showSnackBar(SnackBar(content: Text(text)));
  }
}
