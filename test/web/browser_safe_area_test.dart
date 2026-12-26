// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/phone/browser_safe_area.dart';

/// Has the browser report [top] as the height of the status bar, until the
/// test ends.
void _reportStatusBar(double top) {
  final original = globalContext.getProperty<JSFunction>(
    'getComputedStyle'.toJS,
  );
  final style = JSObject()
    ..['paddingTop'] = '${top}px'.toJS
    ..['paddingRight'] = '0px'.toJS
    ..['paddingBottom'] = '0px'.toJS
    ..['paddingLeft'] = '0px'.toJS;
  globalContext['getComputedStyle'] = ((JSAny? _) => style).toJS;
  addTearDown(() => globalContext['getComputedStyle'] = original);
}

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

  testWidgets('insets known at the very first read', (tester) async {
    _reportStatusBar(47);
    await tester.pumpWidget(_app(const Color(0xFFF5F5F7)));
    expect(tester.takeException(), isNull);
    expect(tester.widget<Positioned>(find.byType(Positioned).last).height, 47);

    await tester.pump(const Duration(seconds: 4));
  });
}
