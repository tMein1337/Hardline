// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';

/// Keeps the app clear of the notch, the status bar and the home indicator
/// when it runs as a web app on a phone's home screen.
///
/// The page reaches every edge (`browserSafeArea`), so that the status bar
/// shows the app's own background rather than the browser's. Everything is
/// then laid out inside the insets, the phone layout, the sign-in and the
/// sheets alike. Always the same widgets whatever the insets, so a rotation
/// or the first read of them does not rebuild the app below.
class BrowserSafeArea extends StatefulWidget {
  const BrowserSafeArea({super.key, required this.child});

  final Widget child;

  @override
  State<BrowserSafeArea> createState() => _BrowserSafeAreaState();
}

class _BrowserSafeAreaState extends State<BrowserSafeArea>
    with WidgetsBindingObserver {
  EdgeInsets _insets = EdgeInsets.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
    // Once more after the first frame: the browser reports the insets only
    // after the viewport tag has been changed and the page laid out again.
    WidgetsBinding.instance.addPostFrameCallback((_) => _read());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() => _read();

  void _read() {
    final a = browserSafeArea();
    final insets = EdgeInsets.fromLTRB(a.left, a.top, a.right, a.bottom);
    if (insets != _insets && mounted) setState(() => _insets = insets);
  }

  @override
  Widget build(BuildContext context) {
    // The keyboard covers the home indicator: while it is up, the app ends
    // at the keyboard and needs no room for it.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: keyboard ? _insets.copyWith(bottom: 0) : _insets,
        child: widget.child,
      ),
    );
  }
}
