// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:collection';

import 'package:flutter/foundation.dart';

/// The last lines the app logged, kept in memory for a problem report.
///
/// Nothing is written to disk and nothing leaves the computer unless the
/// person saves or copies it from the report dialog.
abstract final class AppLog {
  static const maxLines = 3000;

  static final _lines = ListQueue<String>();
  static bool _installed = false;

  /// Routes [debugPrint] through here as well, keeping what it printed.
  static void install() {
    if (_installed) return;
    _installed = true;
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) add(message);
      print(message, wrapWidth: wrapWidth);
    };
    final onError = FlutterError.onError;
    FlutterError.onError = (details) {
      add('ERROR ${details.exceptionAsString()}\n${details.stack ?? ''}');
      onError?.call(details);
    };
  }

  static void add(String message) {
    final time = DateTime.now().toIso8601String().substring(11, 23);
    _lines.add('$time ${redact(message)}');
    while (_lines.length > maxLines) {
      _lines.removeFirst();
    }
  }

  static String get text => _lines.join('\n');

  @visibleForTesting
  static void clear() => _lines.clear();

  /// Takes out what would let somebody act as the person: access and
  /// refresh tokens, and passwords in URLs.
  @visibleForTesting
  static String redact(String line) => line
      .replaceAllMapped(
        RegExp(r'(Bearer\s+)[\w\-.~+/=]+', caseSensitive: false),
        (m) => '${m[1]}<redacted>',
      )
      .replaceAllMapped(
        RegExp(
          r'((?:access_token|refresh_token|password|loginToken)'
          r'["\x27]?\s*[:=]\s*["\x27]?)[^\s"\x27&,}]+',
          caseSensitive: false,
        ),
        (m) => '${m[1]}<redacted>',
      )
      .replaceAllMapped(
        RegExp(r'(://[^/\s:@]+:)[^@/\s]+@'),
        (m) => '${m[1]}<redacted>@',
      );
}
