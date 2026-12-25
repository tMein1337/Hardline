// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/phone/browser_safe_area.dart';

/// The background the browser draws behind the page, around the app.
String _pageBackground() {
  final document = globalContext.getProperty<JSObject>('document'.toJS);
  final root = document.getProperty<JSObject>('documentElement'.toJS);
  return globalContext
      .callMethod<JSObject>('getComputedStyle'.toJS, root)
      .getProperty<JSString>('backgroundColor'.toJS)
      .toDart;
}

Widget _app(Color background) => MaterialApp(
  theme: ThemeData(scaffoldBackgroundColor: background),
  themeAnimationDuration: Duration.zero,
  builder: (context, child) => BrowserSafeArea(child: child!),
  home: const SizedBox(),
);

void main() {
  testWidgets('the page behind the app follows the theme', (tester) async {
    await tester.pumpWidget(_app(const Color(0xFF0A0A0B)));
    expect(_pageBackground(), 'rgb(10, 10, 11)');

    await tester.pumpWidget(_app(const Color(0xFFF5F5F7)));
    await tester.pumpAndSettle();
    expect(_pageBackground(), 'rgb(245, 245, 247)');

    // Lets the repeated reads of the insets run out.
    await tester.pump(const Duration(seconds: 4));
  });
}
