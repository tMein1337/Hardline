// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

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

  Timer? _settle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readForAWhile();
  }

  /// The browser reports the insets only once it has applied the changed
  /// viewport tag after launch, or the new orientation after a rotation,
  /// and gives no event for either. So they are read now and again for a
  /// few seconds.
  void _readForAWhile() {
    _read();
    _settle?.cancel();
    var reads = 0;
    _settle = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      _read();
      if (++reads >= 12) timer.cancel();
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() => _readForAWhile();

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
    final background = Theme.of(context).scaffoldBackgroundColor;
    // The status bar's text is always white on a home-screen web app (the
    // only style that lets the page reach under it), so behind it the
    // background stays dark even with a light palette.
    final behindStatusBar =
        ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? background
        : Colors.black;
    return ColoredBox(
      color: background,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: keyboard ? _insets.copyWith(bottom: 0) : _insets,
              child: widget.child,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: _insets.top,
            child: ColoredBox(color: behindStatusBar),
          ),
        ],
      ),
    );
  }
}
