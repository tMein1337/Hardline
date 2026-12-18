// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/l10n.dart';
import '../../core/util/web_address.dart';

/// Signing in through the system browser: SSO (`m.login.sso`) and next-gen
/// auth (OAuth 2.0, MSC3861 — the Matrix Authentication Service).
///
/// Both work the same way from here. The browser shows the homeserver's own
/// login page, and when the user is done it is sent back to an address on
/// this machine, where [LoopbackRedirect] is listening. No webview: the login
/// page runs in the browser the user already trusts and may already be
/// signed in to, password managers and passkeys included. That is also what
/// RFC 8252 asks of native apps.

/// What the homeserver lets somebody sign in with.
@immutable
class LoginOptions {
  const LoginOptions({
    required this.password,
    required this.sso,
    required this.oauth,
    this.oauthRegistration = false,
    this.identityProviders = const [],
  });

  /// `m.login.password` is offered.
  final bool password;

  /// `m.login.sso` is offered.
  final bool sso;

  /// The homeserver delegates sign-in to an OAuth 2.0 server (next-gen auth).
  ///
  /// When it does, that is what the browser button uses even if `m.login.sso`
  /// is listed too: the SSO entry is then only the server's compatibility
  /// layer for clients that do not know OAuth (MSC3824).
  final bool oauth;

  /// The OAuth server can open on its registration page (`prompt=create`).
  final bool oauthRegistration;

  /// The SSO providers the server named, for one button each. Empty when it
  /// named none, or when [oauth] makes them irrelevant: the OAuth server shows
  /// its own choice.
  final List<IdentityProvider> identityProviders;

  bool get browser => sso || oauth;

  @override
  bool operator ==(Object other) =>
      other is LoginOptions &&
      password == other.password &&
      sso == other.sso &&
      oauth == other.oauth &&
      oauthRegistration == other.oauthRegistration &&
      listEquals(identityProviders, other.identityProviders);

  @override
  int get hashCode => Object.hash(
    password,
    sso,
    oauth,
    oauthRegistration,
    Object.hashAll(identityProviders),
  );
}

/// One entry of an `m.login.sso` flow's `identity_providers`.
@immutable
class IdentityProvider {
  const IdentityProvider({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is IdentityProvider && id == other.id && name == other.name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// Combines the `/login` flows and whether `/auth_metadata` answered.
LoginOptions loginOptionsFrom(
  List<LoginFlow> flows, {
  GetAuthMetadataResponse? authMetadata,
}) {
  final types = {for (final flow in flows) flow.type};
  final providers = <IdentityProvider>[];
  if (authMetadata == null) {
    for (final flow in flows) {
      if (flow.type != AuthenticationTypes.sso) continue;
      final listed = flow.additionalProperties['identity_providers'];
      if (listed is! List) continue;
      for (final entry in listed) {
        if (entry is! Map) continue;
        final id = entry['id'];
        final name = entry['name'];
        if (id is String && id.isNotEmpty) {
          providers.add(
            IdentityProvider(id: id, name: name is String ? name : id),
          );
        }
      }
    }
  }
  return LoginOptions(
    password: types.contains(AuthenticationTypes.password),
    sso: types.contains(AuthenticationTypes.sso),
    oauth: authMetadata != null,
    oauthRegistration:
        authMetadata?.promptValuesSupported?.contains('create') ?? false,
    identityProviders: providers,
  );
}

/// Asks [homeserver] how it can be signed in to, without touching any
/// [Client]: this runs while the user is still typing, and the client is not
/// to be left pointing at a half-typed server.
Future<LoginOptions> discoverLoginOptions(Uri homeserver) async {
  final httpClient = http.Client();
  try {
    var base = homeserver;
    try {
      final wellKnown = await MatrixApi(
        homeserver: homeserver,
        httpClient: httpClient,
      ).getWellknown();
      base = wellKnown.mHomeserver.baseUrl;
    } catch (_) {
      // No .well-known is normal: the server is then where the user said.
    }
    final api = MatrixApi(homeserver: base, httpClient: httpClient);
    final flows = await api.getLoginFlows() ?? const <LoginFlow>[];
    GetAuthMetadataResponse? metadata;
    try {
      metadata = await api.getAuthMetadata();
    } catch (_) {
      // No next-gen auth on this server. Usually a 404 with M_UNRECOGNIZED,
      // but an older server behind a proxy may answer with an HTML page.
    }
    final options = loginOptionsFrom(flows, authMetadata: metadata);
    // Browser sign-in comes back through a listener on 127.0.0.1, which a web
    // page cannot open. Until the web build has its own redirect, it offers
    // the password form only.
    if (kIsWeb) {
      return LoginOptions(password: options.password, sso: false, oauth: false);
    }
    return options;
  } finally {
    httpClient.close();
  }
}

/// The URL that starts an SSO login (`GET /login/sso/redirect`), sending the
/// browser back to [redirect] with a `loginToken` when it is done.
Uri ssoRedirectUri(Uri homeserver, Uri redirect, {String? identityProvider}) {
  final base = homeserver.path.endsWith('/')
      ? homeserver
      : homeserver.replace(path: '${homeserver.path}/');
  final path = identityProvider == null
      ? '_matrix/client/v3/login/sso/redirect'
      : '_matrix/client/v3/login/sso/redirect/'
            '${Uri.encodeComponent(identityProvider)}';
  return base
      .resolve(path)
      .replace(queryParameters: {'redirectUrl': redirect.toString()});
}

/// How this app introduces itself when it registers as an OAuth client.
///
/// The authorization server shows the name on its consent page and as the
/// name of the new session. Every address has to be https and share a host
/// with [OidcClientInformation.clientUri] — the SDK checks both.
final hardlineOAuthClientInformation = OidcClientInformation(
  clientName: 'Hardline',
  clientUri: Uri.parse('https://github.com/tMein1337/Hardline'),
  logoUri: null,
  tosUri: null,
  policyUri: Uri.parse(
    'https://github.com/tMein1337/Hardline/blob/main/PRIVACY.md',
  ),
);

/// The user closed the wait, or it ran out.
class BrowserLoginCancelled implements Exception {
  const BrowserLoginCancelled();
}

/// The browser came back, but without a login.
class BrowserLoginFailed implements Exception {
  const BrowserLoginFailed(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A one-shot HTTP listener on 127.0.0.1 that the browser is sent back to.
///
/// Bound to an ephemeral port on the loopback interface only, so nothing off
/// this machine can reach it. The path carries a random part as well, so
/// another program on this machine that probes local ports does not stumble
/// onto it; for OAuth the `state` parameter and PKCE protect the exchange in
/// any case.
class LoopbackRedirect {
  LoopbackRedirect._(this._server, this._path) {
    _server.listen(_handle, onError: (_) {});
  }

  /// Starts listening. Close it again with [close].
  static Future<LoopbackRedirect> open() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final random = Random.secure();
    final nonce = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return LoopbackRedirect._(server, '/hardline/$nonce');
  }

  final HttpServer _server;
  final String _path;
  final _result = Completer<Uri>();

  /// Where to send the browser. `127.0.0.1` rather than `localhost`, as RFC
  /// 8252 recommends: `localhost` can resolve to IPv6 first, where nothing is
  /// listening.
  Uri get uri =>
      Uri(scheme: 'http', host: '127.0.0.1', port: _server.port, path: _path);

  /// Completes with the address the browser came back to, query included.
  /// Fails with [BrowserLoginCancelled] after [cancel] or [timeout].
  Future<Uri> wait({Duration timeout = const Duration(minutes: 15)}) => _result
      .future
      .timeout(timeout, onTimeout: () => throw const BrowserLoginCancelled());

  void cancel() {
    if (!_result.isCompleted) {
      _result.completeError(const BrowserLoginCancelled());
    }
  }

  Future<void> close() async {
    cancel();
    // A cancelled wait that nobody awaits any more must not surface as an
    // unhandled error.
    unawaited(_result.future.then((_) {}, onError: (_) {}));
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path != _path || _result.isCompleted) {
      // A favicon request, a second visit, or somebody else.
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }

    final query = request.uri.queryParameters;
    final error = query['error_description'] ?? query['error'];
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set('Cache-Control', 'no-store')
      ..write(_page(error));
    // Completed only once the page is out, so that closing the server does
    // not cut it off. Checked again: a second visit or [cancel] can have
    // completed it while the page was being sent.
    await response.close();
    if (!_result.isCompleted) {
      _result.complete(uri.replace(query: request.uri.query));
    }
  }

  static String _page(String? error) {
    final escape = const HtmlEscape();
    final (title, body) = error == null
        ? (l10n.backHardline, l10n.hardlineHasSignFinishing)
        : (
            l10n.signNotCompleted,
            l10n.loginPageAnsweredError(escape.convert(error)),
          );
    return '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">'
        '<title>$title</title><style>body{font-family:system-ui,sans-serif;'
        'background:#1e1f22;color:#dbdee1;display:flex;align-items:center;'
        'justify-content:center;height:100vh;margin:0}main{max-width:28em;'
        'text-align:center}h1{font-size:1.4em}</style></head><body><main>'
        '<h1>$title</h1><p>$body</p></main></body></html>';
  }
}

/// Opens [uri] in the system browser. A provider, so tests can watch what
/// would have been opened instead of opening it.
///
/// The address comes from the homeserver's metadata, so anything but a web
/// page is refused rather than handed to whatever the system registered for
/// its scheme.
final openInBrowserProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) async =>
          isWebAddress(uri) &&
          await launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Looks up what a homeserver offers. A provider for the same reason.
final loginOptionsLoaderProvider = Provider<Future<LoginOptions> Function(Uri)>(
  (ref) => discoverLoginOptions,
);
