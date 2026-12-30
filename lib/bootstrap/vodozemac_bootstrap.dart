// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:http/http.dart' as http;

import '../core/platform/browser.dart'
    if (dart.library.js_interop) '../core/platform/browser_web.dart';

/// Initialises the vodozemac (Olm/Megolm) native library used for E2EE.
///
/// Must be called before constructing the `Client`: the SDK only builds its
/// encryption layer if `vod.isInitialized()` is true at construction time.
///
/// Failure is deliberately non-fatal. If the native library is missing — a
/// build without the Rust toolchain, or a platform we have not compiled for —
/// the client still runs, `client.encryption` stays null, and unencrypted rooms
/// work normally. Encrypted rooms show placeholder text instead of crashing the
/// app on launch.
///
/// Returns whether encryption is available.
///
/// Safe to call more than once in a process, and answers every call with the
/// first one's result. The native bridge refuses a second initialisation
/// outright ("Should not initialize flutter_rust_bridge twice"), and that used
/// to be reported here as encryption being *unavailable* — so anything that
/// ran `main()` after something else had already loaded the library came up
/// unable to read an encrypted room, with a log line blaming the toolchain.
Future<bool> initEncryption() => _initialised ??= _load();

Future<bool>? _initialised;

/// [initEncryption] once more, if it failed. The bridge takes a second try
/// then: it only counts itself initialised at the very end.
Future<bool> retryEncryption() async {
  final last = _initialised;
  if (last != null && await last) return true;
  // Somebody else may be trying already.
  if (identical(_initialised, last)) _initialised = _load();
  return initEncryption();
}

Future<bool> _load() async {
  try {
    // In a browser the library is a script and a wasm file beside the app
    // (`web/pkg/`, see docs/web.md). When the server lacks them the loader
    // waits forever for a script that never runs, and the app would stay a
    // blank page. So it is asked first whether the script is there; a slow
    // download is then simply waited for.
    if (kIsWeb && !await _webLibraryServed()) {
      throw StateError('web/pkg/ is missing on the server');
    }
    await vod.init();
    return true;
  } catch (error, stack) {
    debugPrint(
      'vodozemac failed to initialise; continuing without end-to-end '
      'encryption. Encrypted rooms will not be readable.\n$error\n$stack',
    );
    return false;
  }
}

/// Whether the server has the browser build of vodozemac next to the app.
Future<bool> _webLibraryServed() async {
  try {
    // GET rather than HEAD, which not every static host answers; the
    // browser caches the script for the loader that follows.
    final response = await http
        .get(browserBaseUri().resolve('pkg/vodozemac_bindings_dart.js'))
        .timeout(const Duration(seconds: 60));
    // A server that answers every path with the app's own page says 200 to
    // a missing script too, so an HTML page does not count.
    return response.statusCode == 200 &&
        !response.body.trimLeft().startsWith('<');
  } on TimeoutException {
    // A minute for 80 KB: the wasm file, fifteen times larger, would not
    // arrive either, and the loader would wait for it forever. Starting
    // without encryption at least shows the app, and a reload tries again.
    return false;
  } catch (_) {
    return false;
  }
}
