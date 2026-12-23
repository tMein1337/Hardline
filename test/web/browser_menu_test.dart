// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/platform/browser_menu_web.dart';

/// Sends [type] through the page, and says whether something stopped it.
bool _stopped(String type) {
  final init = JSObject()
    ..['bubbles'] = true.toJS
    ..['cancelable'] = true.toJS;
  final event = globalContext
      .getProperty<JSFunction>('Event'.toJS)
      .callAsConstructor<JSObject>(type.toJS, init);
  final document = globalContext.getProperty<JSObject>('document'.toJS);
  final passed = document
      .getProperty<JSObject>('body'.toJS)
      .callMethod<JSBoolean>('dispatchEvent'.toJS, event);
  return !passed.toDart;
}

void main() {
  test('holds the browser menu for one right-click only', () {
    expect(_stopped('contextmenu'), isFalse);

    holdBrowserMenu();
    expect(_stopped('contextmenu'), isTrue);
    expect(_stopped('contextmenu'), isFalse);

    // A press whose menu never came does not hold the next one's.
    holdBrowserMenu();
    _stopped('pointerdown');
    expect(_stopped('contextmenu'), isFalse);
  });
}
