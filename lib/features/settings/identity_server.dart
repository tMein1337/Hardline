// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../core/providers/own_profile_provider.dart';
import '../../l10n/l10n.dart';

/// Where the account keeps its choice of identity server, as Element does.
const kIdentityServerAccountData = 'm.identity_server';

/// The identity server this account uses, or null for none.
///
/// The account's own choice (`m.identity_server` account data) wins; a
/// `base_url` of null there means "none" on purpose. Without a choice, the
/// one the homeserver suggests in `.well-known`, if any.
final identityServerProvider = FutureProvider<Uri?>((ref) async {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  final data = client.accountData[kIdentityServerAccountData]?.content;
  if (data != null) {
    final url = data['base_url'];
    return url is String && url.isNotEmpty ? Uri.tryParse(url) : null;
  }
  return ref.watch(_suggestedIdentityServerProvider.future);
});

/// The identity server the homeserver suggests in `.well-known`, if any.
///
/// Its own provider so that it is fetched once per signed-in user: the one
/// above recomputes on every Matrix tick (to notice account data changes),
/// and must not send an HTTP request each time. Keyed on the user too, since
/// signing out and into another homeserver keeps the same client.
final _suggestedIdentityServerProvider = FutureProvider<Uri?>((ref) async {
  ref.watch(ownUserIdProvider);
  final client = ref.watch(clientProvider);
  // Registered before the request: a provider rebuilt while it is waiting
  // may no longer take new dispose callbacks.
  Timer? retry;
  ref.onDispose(() => retry?.cancel());
  try {
    final wellKnown = await client.getWellknown();
    return wellKnown.mIdentityServer?.baseUrl;
  } catch (error) {
    // A homeserver without a `.well-known` (a 404, or a page that is not the
    // JSON asked for) has simply suggested nothing, and asking again would
    // get the same answer every time. Only a request that never got an
    // answer is tried again, a little later: one dropped request should not
    // hide the server until a restart.
    if (error is http.ClientException || error is TimeoutException) {
      retry = Timer(const Duration(minutes: 1), ref.invalidateSelf);
    }
    return null;
  }
});

/// Stores the choice in account data, so every client of the account agrees.
Future<void> setIdentityServer(Client client, Uri? server) =>
    client.setAccountData(client.userID!, kIdentityServerAccountData, {
      'base_url': server?.toString(),
    });

/// A policy the identity server wants accepted before it serves an account.
typedef IdentityPolicy = ({String name, String url});

/// Talking to an identity server (Identity Service API v2) on behalf of the
/// signed-in account: registering with it through an OpenID token from the
/// homeserver, its terms, and looking people up by email.
///
/// Uses the Matrix client's own HTTP client, so a proxy set for the app is
/// used here too.
class IdentityServerSession {
  @visibleForTesting
  IdentityServerSession(this.client, this.server, this.token);

  final Client client;
  final Uri server;

  /// The identity server's access token for this account.
  final String token;

  http.Client get _http => client.httpClient;

  Uri _url(String path) => server.replace(
    path:
        '${server.path.replaceAll(RegExp(r'/$'), '')}/_matrix/identity/v2/$path',
  );

  /// Registers with [server] and returns a session.
  static Future<IdentityServerSession> open(Client client, Uri server) async {
    final openId = await client.requestOpenIdToken(client.userID!, {});
    final probe = IdentityServerSession(client, server, '');
    final response = await probe._http.post(
      probe._url('account/register'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(openId.toJson()),
    );
    if (response.statusCode != 200) {
      throw Exception(l10n.identityServerRefusedRegister(response.statusCode));
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final token = body['token'] ?? body['access_token'];
    if (token is! String) throw Exception(l10n.noTokenIdentityServer);
    return IdentityServerSession(client, server, token);
  }

  Map<String, String> get _auth => {
    'authorization': 'Bearer $token',
    'content-type': 'application/json',
  };

  /// The policies not yet accepted. Empty when there is nothing to accept.
  Future<List<IdentityPolicy>> pendingTerms() async {
    final response = await _http.get(_url('terms'));
    if (response.statusCode != 200) return const [];
    return policiesFromTerms(jsonDecode(response.body) as Map<String, Object?>);
  }

  /// Accepts [policies] (their URLs, as the API wants them).
  Future<void> acceptTerms(List<IdentityPolicy> policies) async {
    final response = await _http.post(
      _url('terms'),
      headers: _auth,
      body: jsonEncode({
        'user_accepts': [for (final policy in policies) policy.url],
      }),
    );
    if (response.statusCode != 200) {
      throw Exception(l10n.termsWereNotAccepted(response.statusCode));
    }
  }

  /// The Matrix account [email] belongs to, if the server knows one.
  ///
  /// Hashed as the API asks, so the identity server never sees the address
  /// itself when it supports that.
  ///
  /// Throws when the server does not answer the question. That is not "no
  /// account": the address would then be sent in the clear, in an invitation
  /// by email.
  Future<String?> lookupEmail(String email) async {
    // Once is enough for all the addresses of a session.
    final details = _hashDetails ??= await _patiently(
      () => _http.get(_url('hash_details'), headers: _auth),
    );
    if (details.statusCode != 200) {
      _hashDetails = null;
      throw Exception(l10n.identityServerLookupFailed(details.statusCode));
    }
    final json = jsonDecode(details.body) as Map<String, Object?>;
    final pepper = json['lookup_pepper'] as String? ?? '';
    final algorithms = (json['algorithms'] as List?)?.cast<String>() ?? [];
    final hashed = algorithms.contains('sha256');
    if (!hashed && !algorithms.contains('none')) {
      throw Exception(
        l10n.identityServerLookupFailed('algorithms: ${algorithms.join(', ')}'),
      );
    }
    final address = hashed
        ? hashThreePid(email, 'email', pepper)
        : plainThreePid(email, 'email');
    final response = await _patiently(
      () => _http.post(
        _url('lookup'),
        headers: _auth,
        body: jsonEncode({
          'addresses': [address],
          'algorithm': hashed ? 'sha256' : 'none',
          'pepper': pepper,
        }),
      ),
    );
    if (response.statusCode != 200) {
      throw Exception(l10n.identityServerLookupFailed(response.statusCode));
    }
    final mappings =
        (jsonDecode(response.body) as Map<String, Object?>)['mappings'];
    return mappings is Map ? mappings[address] as String? : null;
  }

  http.Response? _hashDetails;

  /// Sends [request], again after a wait when the server says that these are
  /// too many at once: looking up several addresses runs into that.
  Future<http.Response> _patiently(
    Future<http.Response> Function() request,
  ) async {
    for (var tries = 1; ; tries++) {
      final response = await request();
      if (response.statusCode != 429 || tries == 5) return response;
      var wait = 2000;
      try {
        if (jsonDecode(response.body) case {
          'retry_after_ms': final int asked,
        }) {
          wait = asked;
        }
      } on FormatException {
        // No answer in JSON, so none on how long to wait.
      }
      if (wait > 30000) return response;
      await Future<void>.delayed(Duration(milliseconds: wait));
    }
  }

  /// Invites [email] to [roomId]: the identity server mails a link, and the
  /// invitation becomes theirs once they register the address.
  Future<void> inviteEmail(String roomId, String email) => client.inviteBy3PID(
    roomId,
    Invite3pid(
      address: email,
      idAccessToken: token,
      idServer: server.host + (server.hasPort ? ':${server.port}' : ''),
      medium: 'email',
    ),
  );
}

/// The `sha256` lookup hash: unpadded URL-safe base64 of
/// `"<address> <medium> <pepper>"`, the address lowercased for email.
String hashThreePid(String address, String medium, String pepper) {
  final digest = sha256.convert(
    utf8.encode('${address.trim().toLowerCase()} $medium $pepper'),
  );
  return base64Url.encode(digest.bytes).replaceAll('=', '');
}

/// The address as the `none` lookup algorithm sends it: `"<address> <medium>"`.
///
/// Wire format the identity server matches on, so never translated.
String plainThreePid(String address, String medium) =>
    '${address.trim().toLowerCase()} $medium';

/// The policies in a `GET /terms` answer, in English where offered.
List<IdentityPolicy> policiesFromTerms(Map<String, Object?> json) {
  final policies = json['policies'];
  if (policies is! Map) return const [];
  return [
    for (final MapEntry(key: id, value: policy) in policies.entries)
      if (policy is Map)
        if (_translation(policy) case (final name, final url))
          (name: name ?? '$id', url: url),
  ];
}

(String?, String)? _translation(Map policy) {
  Map? pick = policy['en'] is Map ? policy['en'] as Map : null;
  if (pick == null) {
    for (final value in policy.values) {
      if (value is Map && value['url'] is String) {
        pick = value;
        break;
      }
    }
  }
  final url = pick?['url'];
  if (url is! String) return null;
  return (pick?['name'] as String?, url);
}
