// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../../core/providers/injected_providers.dart';
import 'browser_login.dart';
import 'login_form_state.dart';
import '../../l10n/l10n.dart';

/// The name a new session gets in the account's list of sessions, here and
/// in every other client: "Hardline (Web)", "Hardline (macOS)" and so on.
///
/// It names where the session runs, so that someone looking through that
/// list can tell their browser from their PC, and a session they do not
/// recognise stands out.
String deviceDisplayName() => 'Hardline (${_platformName()})';

String _platformName() {
  if (kIsWeb) return 'Web';
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => 'Windows',
    TargetPlatform.macOS => 'macOS',
    TargetPlatform.linux => 'Linux',
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iOS',
    TargetPlatform.fuchsia => 'Fuchsia',
  };
}

/// Turns what the user typed into a homeserver URL.
///
/// Accepts `matrix.org`, `https://matrix.org` and `https://matrix.org/` alike;
/// bare hosts are assumed to be https.
Uri normalizeHomeserver(String input) {
  final text = input.trim();
  if (text.isEmpty) {
    throw FormatException(l10n.enterHomeserverExampleMatrix);
  }

  final withScheme = text.contains('://') ? text : 'https://$text';
  final uri = Uri.parse(withScheme);

  if (uri.host.isEmpty) {
    throw FormatException(l10n.inputNotValidHomeserver(input));
  }
  return uri;
}

/// Converts SDK and transport exceptions into something worth showing a user.
String describeAuthError(Object error) {
  if (error is MatrixException) {
    switch (error.errcode) {
      case 'M_FORBIDDEN':
        return l10n.incorrectUsernamePassword;
      case 'M_USER_DEACTIVATED':
        return l10n.accountHasBeenDeactivated;
      case 'M_LIMIT_EXCEEDED':
        return l10n.tooManyAttemptsPlease;
      case 'M_UNKNOWN_TOKEN':
        return l10n.sessionHasExpiredPlease;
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
  // docs/releasing.md.
  if (error is HandshakeException) {
    return l10n.reachedHomeserverButCould;
  }
  if (error is SocketException) {
    return l10n.couldnTReachHomeserver;
  }
  if (error is TimeoutException) {
    return l10n.homeserverTookTooLong;
  }
  // checkHomeserver throws these when the server is not usable.
  return error.toString();
}

/// Whether [error], from asking a homeserver what it offers, means it could
/// not be reached at all.
bool _unreachable(Object error) =>
    error is SocketException ||
    error is TimeoutException ||
    // A browser hides the socket behind a plain ClientException.
    (kIsWeb && error is http.ClientException);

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
  /// reports the actual problem. [LoginFormState.check] follows along, for
  /// the note under the homeserver field.
  Future<void> discover(String homeserver) async {
    final ticket = ++_discovery;
    final empty = homeserver.trim().isEmpty;
    state = state.copyWith(
      clearOptions: true,
      check: empty ? HomeserverCheck.none : HomeserverCheck.checking,
    );
    if (empty) return;
    final Uri uri;
    try {
      uri = normalizeHomeserver(homeserver);
    } on FormatException {
      // No address at all, so nothing to reach.
      state = state.copyWith(check: HomeserverCheck.unreachable);
      return;
    }
    try {
      final options = await ref.read(loginOptionsLoaderProvider)(uri);
      if (ticket == _discovery) {
        state = state.copyWith(options: options, check: HomeserverCheck.found);
      }
    } catch (error) {
      // See above. The note under the field says "could not reach" only for
      // no connection at all. A rejected certificate (the connection *was*
      // made, see describeAuthError) or an answer that is not Matrix leaves
      // the field without a note, and a real attempt names the problem.
      if (ticket == _discovery) {
        state = state.copyWith(
          check: _unreachable(error)
              ? HomeserverCheck.unreachable
              : HomeserverCheck.none,
        );
      }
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
        throw FormatException(l10n.homeserverDoesNotTake);
      }

      await client.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: username.trim()),
        password: password,
        initialDeviceDisplayName: deviceDisplayName(),
      );

      state = LoginFormState(options: state.options, check: state.check);
      return true;
    } catch (error) {
      state = LoginFormState(
        options: state.options,
        check: _checkAfter(error),
        error: describeAuthError(error),
      );
      // The server was reached after all, though asking it what it offers
      // had failed (say, at a start before the network was up): ask again,
      // for the note and any browser sign-in it has.
      if (!_unreachable(error) && state.check != HomeserverCheck.found) {
        unawaited(discover(homeserver));
      }
      return false;
    }
  }

  /// What a failed attempt showed about the homeserver, for the note under
  /// its field, so the note never contradicts the error above it.
  HomeserverCheck _checkAfter(Object error) {
    if (_unreachable(error)) return HomeserverCheck.unreachable;
    // Any other failure came after a connection was made: a refusal, a
    // rejected certificate, a server that is not Matrix.
    if (state.check == HomeserverCheck.unreachable) return HomeserverCheck.none;
    return state.check;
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
          initialDeviceDisplayName: deviceDisplayName(),
        );
      }

      state = LoginFormState(options: state.options, check: state.check);
      return true;
    } on BrowserLoginCancelled {
      state = LoginFormState(options: state.options, check: state.check);
      return false;
    } on MatrixException catch (error) {
      state = LoginFormState(
        options: state.options,
        check: _checkAfter(error),
        // "Incorrect username or password" would be nonsense here.
        error: error.error == MatrixError.M_FORBIDDEN
            ? l10n.homeserverDidNotAccept
            : describeAuthError(error),
      );
      return false;
    } catch (error) {
      state = LoginFormState(
        options: state.options,
        check: _checkAfter(error),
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
      throw BrowserLoginFailed(l10n.couldnTOpenBrowser);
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
      return BrowserLoginFailed(l10n.signDeclinedBrowser);
    }
    return BrowserLoginFailed(
      reason == null
          ? l10n.browserCameBackWithout
          : l10n.loginPageAnsweredReason(reason),
    );
  }

  void dismissError() => state = state.copyWith(clearError: true);

  /// Shows [message] where a failed attempt's reason goes.
  void showError(String message) => state = state.copyWith(error: message);
}

final loginControllerProvider =
    NotifierProvider<LoginController, LoginFormState>(LoginController.new);
