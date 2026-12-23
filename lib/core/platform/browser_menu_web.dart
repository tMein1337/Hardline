// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:js_interop';

@JS('document')
external _Document get _document;

extension type _Document._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction run, bool capture);
}

extension type _Event._(JSObject _) implements JSObject {
  external void preventDefault();
}

bool _listening = false;
bool _held = false;

/// Keeps the browser's own context menu closed for the right-click that is
/// going on. To be called as its button goes down: the browser asks for the
/// menu after that, on some systems only once the button is up.
///
/// One click at a time, rather than Flutter's `BrowserContextMenu`, so that
/// text fields keep the browser's menu with its Paste.
void holdBrowserMenu() {
  if (!_listening) {
    _listening = true;
    // Capturing, so it runs before Flutter's own listeners. The next press
    // decides anew.
    _document.addEventListener(
      'pointerdown',
      ((_Event _) => _held = false).toJS,
      true,
    );
    _document.addEventListener(
      'contextmenu',
      ((_Event event) {
        if (_held) event.preventDefault();
        _held = false;
      }).toJS,
      true,
    );
  }
  _held = true;
}
