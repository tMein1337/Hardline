// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import 'browser_login.dart';
import 'login_form_state.dart';

/// Shown to the homeserver in the user's device list.
const _deviceDisplayName = 'Matrix Client (Windows)';

/// Turns what the user typed into a homeserver URL.
///
/// Accepts `matrix.org`, `https://matrix.org` and `https://matrix.org/` alike;
/// bare hosts are assumed to be https.
Uri normalizeHomeserver(String input) {
  final text = input.trim();
  if (text.isEmpty) {
    throw const FormatException('Enter a homeserver, for example matrix.org');
  }

  final withScheme = text.contains('://') ? text : 'https://$text';
  final uri = Uri.parse(withScheme);

  if (uri.host.isEmpty) {
    throw FormatException('"$input" is not a valid homeserver address');
  }
  return uri;
}

/// Converts SDK and transport exceptions into something worth showing a user.
String describeAuthError(Object error) {
  if (error is MatrixException) {
    switch (error.errcode) {
      case 'M_FORBIDDEN':
        return 'Incorrect username or password.';
      case 'M_USER_DEACTIVATED':
        return 'This account has been deactivated.';
      case 'M_LIMIT_EXCEEDED':
        return 'Too many attempts. Please wait a moment and try again.';
      case 'M_UNKNOWN_TOKEN':
        return 'This session has expired. Please sign in again.';
      default:
        return error.errorMessage;
    }
  }
  if (error is FormatException) {
    return error.message;
  }
  if (error is BrowserLoginFailed) {
    return error.message;
  }
  // Split from the socket case below, because they call for opposite actions
  // and reading one as the other wastes a lot of time. A handshake failure
  // means the connection was made and the certificate was rejected — the
  // network is fine. The usual cause on a machine with no browsing history is
  // an empty trusted-root store: Windows fetches roots on demand, so a freshly
  // imaged or sandboxed install can fail its very first HTTPS request and
  // succeed on the second. See "The clean machine can be Windows Sandbox" in
  // RELEASING.md.
  if (error is HandshakeException) {
    return 'Reached that homeserver but could not verify its certificate. On '
        'a new or sandboxed Windows install this usually means the trusted '
        'certificate store is still empty — open any website once, then try '
        'again.';
  }
  if (error is SocketException) {
    return "Couldn't reach that homeserver. Check the address and your "
        'internet connection.';
  }
  if (error is TimeoutException) {
    return 'The homeserver took too long to respond.';
  }
  // checkHomeserver throws these when the server is not usable.
  return error.toString();
}

class LoginController extends Notifier<LoginFormState> {
  @override
  LoginFormState build() => const LoginFormState();

  /// The listener the browser will come back to, while a browser sign-in is
  /// waiting. Kept so [cancelBrowserSignIn] can stop it.
  LoopbackRedirect? _redirect;

  /// Counts [discover] calls, so an answer for a server the user has since
  /// typed over is dropped instead of shown.
  int _discovery = 0;

  /// Asks [homeserver] which ways of signing in it offers, for the form to
  /// show the right ones. Quietly forgets what it knew when the server cannot
  /// be asked: the form then falls back to a password, and a real attempt
  /// reports the actual problem.
  Future<void> discover(String homeserver) async {
    final ticket = ++_discovery;
    state = state.copyWith(clearOptions: true);
    if (homeserver.trim().isEmpty) return;
    try {
      final uri = normalizeHomeserver(homeserver);
      final options = await ref.read(loginOptionsLoaderProvider)(uri);
      if (ticket == _discovery) state = state.copyWith(options: options);
    } catch (_) {
      // See above.
    }
  }

  /// Signs in with a password.
  ///
  /// On success nothing is set here: `login()` calls `Client.init()` internally,
  /// which emits `LoginState.loggedIn`, and the router swaps the screen out from
  /// under this form.
  ///
  /// [target] is the client to authenticate. It is not the live one when an
  /// account is being *added*: that login has to land in a database of its own,
  /// which exists before the account does. Returns whether it worked, because
  /// the add-account caller has follow-up work and cannot infer success from a
  /// router that has not moved.
  Future<bool> signIn({
    required String homeserver,
    required String username,
    required String password,
    Client? target,
  }) async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, clearError: true);

    try {
      final Client client = target ?? ref.read(clientProvider);

      // Resolves .well-known, checks supported versions and login flows.
      final (_, _, flows, _) = await client.checkHomeserver(
        normalizeHomeserver(homeserver),
      );
      if (flows.isNotEmpty &&
          !flows.any((f) => f.type == AuthenticationTypes.password)) {
        throw const FormatException(
          'This homeserver does not take passwords in apps. Use "Continue in '
          'browser" to sign in on its own login page.',
        );
      }

      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: username.trim()),
        password: password,
        initialDeviceDisplayName: _deviceDisplayName,
      );

      state = LoginFormState(options: state.options);
      return true;
    } catch (error) {
      state = LoginFormState(
        options: state.options,
        error: describeAuthError(error),
      );
      return false;
    }
  }

  /// Signs in on the homeserver's own login page, in the system browser.
  ///
  /// Uses next-gen auth (OAuth 2.0 with PKCE) where the server has it, and
  /// SSO otherwise. [identityProvider] picks one SSO provider and is ignored
  /// for OAuth, whose page offers its own. [register] opens the OAuth server
  /// on its sign-up page instead; it has no SSO equivalent.
  ///
  /// [target] and the return value mean what they do for [signIn].
  Future<bool> signInWithBrowser({
    required String homeserver,
    String? identityProvider,
    bool register = false,
    Client? target,
  }) async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, clearError: true);

    LoopbackRedirect? redirect;
    try {
      final Client client = target ?? ref.read(clientProvider);
      final openInBrowser = ref.read(openInBrowserProvider);

      await client.checkHomeserver(normalizeHomeserver(homeserver));
      GetAuthMetadataResponse? metadata;
      try {
        metadata = await client.getAuthMetadata();
      } catch (_) {
        // The server has no next-gen auth; SSO it is. See the same catch in
        // `discoverLoginOptions` for why this is not only MatrixException.
      }

      redirect = _redirect = await LoopbackRedirect.open();

      if (metadata != null) {
        final registration = await client.registerOidcClient(
          redirectUris: [redirect.uri],
          applicationType: OidcApplicationType.native,
          clientInformation: hardlineOAuthClientInformation,
        );
        final session = await client.initOidcLoginSession(
          oidcClientData: registration,
          redirectUri: redirect.uri,
          prompt: register ? 'create' : null,
        );
        final back = await _visit(
          openInBrowser,
          session.authenticationUri,
          redirect,
        );
        final code = back.queryParameters['code'];
        final returnedState = back.queryParameters['state'];
        if (code == null || returnedState == null) {
          throw _failure(back);
        }
        await client.oidcLogin(
          session: session,
          code: code,
          state: returnedState,
        );
      } else {
        final homeserverUri = client.homeserver!;
        final back = await _visit(
          openInBrowser,
          ssoRedirectUri(
            homeserverUri,
            redirect.uri,
            identityProvider: identityProvider,
          ),
          redirect,
        );
        final token = back.queryParameters['loginToken'];
        if (token == null) throw _failure(back);
        await client.login(
          LoginType.mLoginToken,
          token: token,
          initialDeviceDisplayName: _deviceDisplayName,
        );
      }

      state = LoginFormState(options: state.options);
      return true;
    } on BrowserLoginCancelled {
      state = LoginFormState(options: state.options);
      return false;
    } on MatrixException catch (error) {
      state = LoginFormState(
        options: state.options,
        // "Incorrect username or password" would be nonsense here.
        error: error.error == MatrixError.M_FORBIDDEN
            ? 'The homeserver did not accept the sign-in from the browser. '
                  'Please try again.'
            : describeAuthError(error),
      );
      return false;
    } catch (error) {
      state = LoginFormState(
        options: state.options,
        error: describeAuthError(error),
      );
      return false;
    } finally {
      if (identical(_redirect, redirect)) _redirect = null;
      await redirect?.close();
    }
  }

  /// Stops waiting for the browser. The login page may stay open there; it
  /// can no longer complete a sign-in.
  void cancelBrowserSignIn() => _redirect?.cancel();

  Future<Uri> _visit(
    Future<bool> Function(Uri) openInBrowser,
    Uri page,
    LoopbackRedirect redirect,
  ) async {
    if (!await openInBrowser(page)) {
      throw const BrowserLoginFailed(
        "Couldn't open a browser for the login page.",
      );
    }
    state = state.copyWith(waitingForBrowser: true);
    final back = await redirect.wait();
    state = state.copyWith(waitingForBrowser: false);
    return back;
  }

  static BrowserLoginFailed _failure(Uri back) {
    final reason =
        back.queryParameters['error_description'] ??
        back.queryParameters['error'];
    if (reason == 'access_denied') {
      return const BrowserLoginFailed('Sign-in was declined in the browser.');
    }
    return BrowserLoginFailed(
      reason == null
          ? 'The browser came back without a sign-in. Please try again.'
          : 'The login page answered: $reason',
    );
  }

  void dismissError() => state = state.copyWith(clearError: true);
}

final loginControllerProvider =
    NotifierProvider<LoginController, LoginFormState>(LoginController.new);
