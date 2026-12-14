// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/auth/browser_login.dart';
import 'package:hardline/features/auth/login_controller.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

class _NoDatabase extends Fake implements DatabaseApi {}

/// Just enough of a [Client] for the SSO path: a homeserver without next-gen
/// auth, and a login that records the token it was given.
class _SsoClient extends Client {
  _SsoClient() : super('sso-test', database: _NoDatabase());

  final List<String> tokens = [];

  @override
  Future<
    (
      DiscoveryInformation?,
      GetVersionsResponse,
      List<LoginFlow>,
      GetAuthMetadataResponse?,
    )
  >
  checkHomeserver(
    Uri homeserverUrl, {
    bool checkWellKnown = true,
    bool? fetchAuthMetadata,
    Set<String>? overrideSupportedVersions,
  }) async {
    homeserver = homeserverUrl;
    return (
      null,
      GetVersionsResponse(versions: ['v1.11']),
      [LoginFlow(type: AuthenticationTypes.sso)],
      null,
    );
  }

  @override
  Future<GetAuthMetadataResponse> getAuthMetadata({
    Duration cacheLifetime = const Duration(days: 3),
    bool throwOnUpdateFailure = false,
  }) async => throw MatrixException.fromJson({'errcode': 'M_UNRECOGNIZED'});

  @override
  Future<LoginResponse> login(
    String type, {
    AuthenticationIdentifier? identifier,
    String? password,
    String? token,
    String? deviceId,
    String? initialDeviceDisplayName,
    bool? refreshToken,
    String? user,
    String? medium,
    String? address,
    void Function(InitState)? onInitStateChanged,
  }) async {
    expect(type, LoginType.mLoginToken);
    tokens.add(token!);
    return LoginResponse(
      accessToken: 'access',
      deviceId: 'DEVICE',
      userId: '@me:example.org',
    );
  }
}

void main() {
  group('loginOptionsFrom', () {
    test('a password-only server', () {
      final options = loginOptionsFrom([
        LoginFlow(type: AuthenticationTypes.password),
      ]);
      expect(options.password, isTrue);
      expect(options.browser, isFalse);
    });

    test('SSO lists its identity providers', () {
      final options = loginOptionsFrom([
        LoginFlow(type: AuthenticationTypes.password),
        LoginFlow(
          type: AuthenticationTypes.sso,
          additionalProperties: {
            'identity_providers': [
              {'id': 'oidc-github', 'name': 'GitHub'},
              {'id': 'saml'},
              {'name': 'no id, so skipped'},
            ],
          },
        ),
      ]);
      expect(options.sso, isTrue);
      expect(options.oauth, isFalse);
      expect(options.identityProviders, const [
        IdentityProvider(id: 'oidc-github', name: 'GitHub'),
        IdentityProvider(id: 'saml', name: 'saml'),
      ]);
    });

    test('next-gen auth wins over the SSO compatibility flow', () {
      final options = loginOptionsFrom(
        [
          LoginFlow(
            type: AuthenticationTypes.sso,
            additionalProperties: {
              'oauth_aware_preferred': true,
              'identity_providers': [
                {'id': 'oidc', 'name': 'MAS'},
              ],
            },
          ),
          LoginFlow(type: AuthenticationTypes.token),
        ],
        authMetadata: GetAuthMetadataResponse.fromJson({
          'issuer': 'https://account.example.org/',
          'authorization_endpoint': 'https://account.example.org/authorize',
          'token_endpoint': 'https://account.example.org/token',
          'registration_endpoint': 'https://account.example.org/register',
          'revocation_endpoint': 'https://account.example.org/revoke',
          'response_types_supported': ['code'],
          'response_modes_supported': ['query'],
          'grant_types_supported': ['authorization_code'],
          'code_challenge_methods_supported': ['S256'],
          'prompt_values_supported': ['create'],
        }),
      );
      expect(options.password, isFalse);
      expect(options.oauth, isTrue);
      expect(options.oauthRegistration, isTrue);
      expect(options.identityProviders, isEmpty);
    });
  });

  test('ssoRedirectUri', () {
    final redirect = Uri.parse('http://127.0.0.1:4711/hardline/abc');
    expect(
      ssoRedirectUri(Uri.parse('https://matrix.example.org'), redirect),
      Uri.parse(
        'https://matrix.example.org/_matrix/client/v3/login/sso/redirect'
        '?redirectUrl=http%3A%2F%2F127.0.0.1%3A4711%2Fhardline%2Fabc',
      ),
    );
    expect(
      ssoRedirectUri(
        Uri.parse('https://example.org/matrix/'),
        redirect,
        identityProvider: 'oidc-github',
      ).path,
      '/matrix/_matrix/client/v3/login/sso/redirect/oidc-github',
    );
  });

  group('LoopbackRedirect', () {
    test('hands over the first visit to its own path', () async {
      final redirect = await LoopbackRedirect.open();
      addTearDown(redirect.close);

      expect(redirect.uri.host, '127.0.0.1');
      final elsewhere = await http.get(
        redirect.uri.replace(path: '/favicon.ico'),
      );
      expect(elsewhere.statusCode, HttpStatus.notFound);

      final page = await http.get(
        redirect.uri.replace(queryParameters: {'loginToken': 'tok'}),
      );
      expect(page.statusCode, HttpStatus.ok);
      expect(page.body, contains('You can close'));

      final back = await redirect.wait();
      expect(back.queryParameters['loginToken'], 'tok');
    });

    test('escapes an error the login page sent back', () async {
      final redirect = await LoopbackRedirect.open();
      addTearDown(redirect.close);

      final page = await http.get(
        redirect.uri.replace(
          queryParameters: {'error': '<script>alert(1)</script>'},
        ),
      );
      expect(page.body, isNot(contains('<script>')));
      expect(page.body, contains('&lt;script&gt;'));
    });

    test('cancel ends the wait', () async {
      final redirect = await LoopbackRedirect.open();
      addTearDown(redirect.close);

      final waiting = redirect.wait();
      redirect.cancel();
      await expectLater(waiting, throwsA(isA<BrowserLoginCancelled>()));
    });
  });

  group('LoginController.signInWithBrowser over SSO', () {
    late _SsoClient client;
    late List<Uri> opened;
    late ProviderContainer container;

    ProviderContainer build(Future<bool> Function(Uri) open) =>
        ProviderContainer(
          overrides: [
            clientProvider.overrideWithValue(client),
            openInBrowserProvider.overrideWithValue(open),
          ],
        );

    setUp(() {
      client = _SsoClient();
      opened = [];
    });

    tearDown(() => container.dispose());

    test('logs in with the token the browser brings back', () async {
      container = build((uri) async {
        opened.add(uri);
        // What the homeserver does after the user signed in: send the
        // browser to the redirect address with a login token.
        final back = Uri.parse(uri.queryParameters['redirectUrl']!);
        unawaited(
          http.get(back.replace(queryParameters: {'loginToken': 'tok-1'})),
        );
        return true;
      });

      final ok = await container
          .read(loginControllerProvider.notifier)
          .signInWithBrowser(
            homeserver: 'matrix.example.org',
            identityProvider: 'oidc-github',
          );

      expect(ok, isTrue);
      expect(client.tokens, ['tok-1']);
      expect(
        opened.single.path,
        '/_matrix/client/v3/login/sso/redirect/oidc-github',
      );
      final state = container.read(loginControllerProvider);
      expect(state.busy, isFalse);
      expect(state.error, isNull);
    });

    test('stopping the wait is not an error', () async {
      container = build((uri) async => true);
      final controller = container.read(loginControllerProvider.notifier);

      final result = controller.signInWithBrowser(
        homeserver: 'matrix.example.org',
      );
      while (!container.read(loginControllerProvider).waitingForBrowser) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      controller.cancelBrowserSignIn();

      expect(await result, isFalse);
      expect(client.tokens, isEmpty);
      final state = container.read(loginControllerProvider);
      expect(state.busy, isFalse);
      expect(state.waitingForBrowser, isFalse);
      expect(state.error, isNull);
    });

    test('a browser that comes back without a token says so', () async {
      container = build((uri) async {
        final back = Uri.parse(uri.queryParameters['redirectUrl']!);
        unawaited(http.get(back));
        return true;
      });

      final ok = await container
          .read(loginControllerProvider.notifier)
          .signInWithBrowser(homeserver: 'matrix.example.org');

      expect(ok, isFalse);
      expect(
        container.read(loginControllerProvider).error,
        contains('without a sign-in'),
      );
    });
  });
}
