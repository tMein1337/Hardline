// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';

/// Keeps the app clear of the notch, the status bar and the home indicator
/// when it runs as a web app on a phone's home screen.
///
/// The page reaches every edge the phone lets it (`browserSafeArea`), and the
/// status bar and anything left uncovered take the app's own background
/// (`setBrowserPageColors`). Everything is then laid out inside the insets,
/// the phone layout, the sign-in and the sheets alike. Always the same widgets
/// whatever the insets, so a rotation or the first read of them does not
/// rebuild the app below.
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

  Color? _pageBackground;
  Color? _pageStatusBar;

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
    if (insets != _insets && mounted) {
      setState(() => _insets = insets);
      // The first read comes from initState, too early for the theme;
      // didChangeDependencies follows it.
      if (_pageBackground != null) _colorPage();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _colorPage();
  }

  /// What lies behind the status bar. Where the page reaches under it (icons
  /// added to the home screen with the older status bar style), its text may
  /// always be white, so the background there stays dark even with a light
  /// palette.
  Color _statusBarColor(Color background) =>
      _insets.top == 0 || _isDark(background) ? background : Colors.black;

  static bool _isDark(Color color) =>
      ThemeData.estimateBrightnessForColor(color) == Brightness.dark;

  /// Gives the browser the app's colours for the status bar and for whatever
  /// the page does not cover, which would otherwise be white.
  void _colorPage() {
    final background = Theme.of(context).scaffoldBackgroundColor;
    final statusBar = _statusBarColor(background);
    if (background == _pageBackground && statusBar == _pageStatusBar) return;
    _pageBackground = background;
    _pageStatusBar = statusBar;
    setBrowserPageColors(
      background: _css(background),
      statusBar: _css(statusBar),
      dark: _isDark(background),
    );
  }

  static String _css(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    // The keyboard covers the home indicator: while it is up, the app ends
    // at the keyboard and needs no room for it.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final background = Theme.of(context).scaffoldBackgroundColor;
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
            child: ColoredBox(color: _statusBarColor(background)),
          ),
        ],
      ),
    );
  }
}
