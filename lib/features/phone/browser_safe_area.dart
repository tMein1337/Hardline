// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';
import 'phone_layout.dart';

/// Keeps the app's controls clear of the notch, the status bar and the home
/// indicator when it runs as a web app on a phone's home screen.
///
/// The page reaches every edge (`browserSafeArea`). The phone layout draws
/// its background there and keeps its controls inside the padding this puts
/// into [MediaQuery]; the desktop layouts, which do not read the padding,
/// are simply moved inside it.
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
    if (_insets == EdgeInsets.zero) return widget.child;
    final media = MediaQuery.of(context);
    if (!isPhoneLayout(context)) {
      return ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Padding(padding: _insets, child: widget.child),
      );
    }
    EdgeInsets widest(EdgeInsets a) => EdgeInsets.fromLTRB(
      math.max(a.left, _insets.left),
      math.max(a.top, _insets.top),
      math.max(a.right, _insets.right),
      // The keyboard covers the home indicator; while it is up, what is
      // above the keyboard needs no room for it.
      media.viewInsets.bottom > 0
          ? a.bottom
          : math.max(a.bottom, _insets.bottom),
    );
    return MediaQuery(
      data: media.copyWith(
        padding: widest(media.padding),
        viewPadding: widest(media.viewPadding),
      ),
      child: widget.child,
    );
  }
}
