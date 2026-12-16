// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'log_redaction.dart';

/// The last lines the app logged, kept in memory for a problem report.
///
/// Nothing is written to disk and nothing leaves the computer unless the
/// person saves or copies it from the report dialog. Even so, every line is
/// cleaned before it is kept (see [LogRedaction]): no tokens, keys or
/// passwords, no message text, and stand-ins instead of Matrix IDs, e-mail
/// addresses, public IP addresses and the user name in file paths. The
/// console gets the line without secrets; outside debug builds, where it may
/// end up in a system journal, it gets the same cleaned line as the report.
abstract final class AppLog {
  static const maxLines = 3000;

  static final _lines = ListQueue<String>();
  static final _redaction = LogRedaction();
  static bool _installed = false;

  /// Routes [debugPrint] through here as well, keeping what it printed.
  static void install() {
    if (_installed) return;
    _installed = true;
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message == null) {
        print(message, wrapWidth: wrapWidth);
        return;
      }
      final clean = add(message);
      print(
        kDebugMode ? LogRedaction.secrets(message) : clean,
        wrapWidth: wrapWidth,
      );
    };
    final onError = FlutterError.onError;
    FlutterError.onError = (details) {
      add('ERROR ${details.exceptionAsString()}\n${details.stack ?? ''}');
      onError?.call(details);
    };
  }

  /// Keeps [message], cleaned, and returns what was kept.
  static String add(String message) {
    final time = DateTime.now().toIso8601String().substring(11, 23);
    final clean = redact(message);
    _lines.add('$time $clean');
    while (_lines.length > maxLines) {
      _lines.removeFirst();
    }
    return clean;
  }

  static String get text => _lines.join('\n');

  @visibleForTesting
  static void clear() {
    _lines.clear();
    _redaction.reset();
  }

  /// [message] as it may go into a problem report.
  @visibleForTesting
  static String redact(String message) => _redaction.apply(message);
}
