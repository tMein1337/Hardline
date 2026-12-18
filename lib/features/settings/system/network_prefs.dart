// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../l10n/l10n.dart';

/// Flat: how this computer reaches the network is not a matter of account.
const kNetworkPrefsKey = 'network_prefs_v1';

/// How Hardline's HTTP requests find a proxy.
enum ProxyMode {
  /// `HTTP_PROXY`, `HTTPS_PROXY` and `NO_PROXY`, as Dart reads them by
  /// default. Nothing set means a direct connection.
  environment,

  /// Always direct, whatever the environment says.
  none,

  /// The one given here.
  manual;

  const ProxyMode();

  String get label => switch (this) {
    ProxyMode.environment => l10n.environment,
    ProxyMode.none => l10n.noProxy,
    ProxyMode.manual => l10n.proxy2,
  };
}

@immutable
class NetworkPrefs {
  const NetworkPrefs({this.mode = ProxyMode.environment, this.proxy = ''});

  factory NetworkPrefs.fromJson(Map<String, Object?> json) => NetworkPrefs(
    mode: ProxyMode.values.asNameMap()[json['mode']] ?? ProxyMode.environment,
    proxy: json['proxy'] is String ? json['proxy']! as String : '',
  );

  static NetworkPrefs read(SharedPreferences prefs) {
    final raw = prefs.getString(kNetworkPrefsKey);
    if (raw == null) return const NetworkPrefs();
    try {
      return NetworkPrefs.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      return const NetworkPrefs();
    }
  }

  final ProxyMode mode;

  /// `host:port`, or `user:password@host:port`, for [ProxyMode.manual].
  final String proxy;

  Map<String, Object?> toJson() => {'mode': mode.name, 'proxy': proxy};

  Future<void> save(SharedPreferences prefs) =>
      prefs.setString(kNetworkPrefsKey, jsonEncode(toJson()));

  @override
  bool operator ==(Object other) =>
      other is NetworkPrefs && other.mode == mode && other.proxy == proxy;

  @override
  int get hashCode => Object.hash(mode, proxy);
}

/// A manual proxy, read from `[user:password@]host:port` (an `http://`
/// in front is allowed). Null when it is not one.
({String host, int port, String? user, String? password})? parseProxy(
  String text,
) {
  final trimmed = text.trim().replaceFirst(RegExp('^https?://'), '');
  final match = RegExp(
    r'^(?:([^:@/\s]+)(?::([^@/\s]*))?@)?([^:@/\s]+):(\d{1,5})/?$',
  ).firstMatch(trimmed);
  if (match == null) return null;
  final port = int.parse(match[4]!);
  if (port < 1 || port > 65535) return null;
  // Throws on a stray `%` (`p%ss`, ArgumentError) and on escapes that are
  // not UTF-8 (`p%E9ss`, FormatException), and this runs while the field is
  // typed into: such a text is simply not a proxy yet.
  try {
    return (
      host: match[3]!,
      port: port,
      user: match[1] == null ? null : Uri.decodeComponent(match[1]!),
      password: match[2] == null ? null : Uri.decodeComponent(match[2]!),
    );
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
}

/// Applies [prefs] to every HTTP client the app makes from now on: the
/// Matrix client, link previews, the updater, the LiveKit token request.
///
/// Through [HttpOverrides], so it reaches clients made by packages too. A
/// client already made keeps what it had, which is why a change takes a
/// restart. Calls and screen shares go over WebRTC, which this does not
/// reach.
void applyNetworkPrefs(NetworkPrefs prefs) {
  // In a browser the browser's own proxy settings apply; there is no
  // HttpOverrides to set.
  if (kIsWeb) return;
  HttpOverrides.global = _overridesFor(prefs);
}

HttpOverrides? _overridesFor(NetworkPrefs prefs) {
  switch (prefs.mode) {
    case ProxyMode.environment:
      return null;
    case ProxyMode.none:
      return _ProxyOverrides((_) => 'DIRECT');
    case ProxyMode.manual:
      final manual = parseProxy(prefs.proxy);
      if (manual == null) return null;
      final user = manual.user;
      return _ProxyOverrides(
        (_) => 'PROXY ${manual.host}:${manual.port}',
        credentials: user == null
            ? null
            : (
                host: manual.host,
                port: manual.port,
                user: user,
                password: manual.password ?? '',
              ),
      );
  }
}

class _ProxyOverrides extends HttpOverrides {
  _ProxyOverrides(this.find, {this.credentials});

  final String Function(Uri) find;
  final ({String host, int port, String user, String password})? credentials;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context)..findProxy = find;
    final c = credentials;
    if (c != null) {
      client.addProxyCredentials(
        c.host,
        c.port,
        '',
        HttpClientBasicCredentials(c.user, c.password),
      );
    }
    return client;
  }
}
