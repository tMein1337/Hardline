// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../settings/panes/account_extras.dart' show newClientSecret;
import 'login_controller.dart';
import '../../l10n/l10n.dart';

/// Where the "Forgot password?" flow stands.
enum PasswordResetStep {
  /// Asking for the homeserver and the email address on the account.
  email,

  /// The email is out; waiting for the link to be opened and a new password.
  newPassword,

  /// The homeserver took the new password.
  done,
}

@immutable
class PasswordResetState {
  const PasswordResetState({
    this.step = PasswordResetStep.email,
    this.busy = false,
    this.error,
    this.email,
    this.resent = false,
  });

  final PasswordResetStep step;
  final bool busy;
  final String? error;

  /// The address the link went to, to say so on the next step.
  final String? email;

  /// Set after "Send again", so the button can say that it did something.
  final bool resent;

  PasswordResetState copyWith({
    PasswordResetStep? step,
    bool? busy,
    String? error,
    bool clearError = false,
    String? email,
    bool? resent,
  }) => PasswordResetState(
    step: step ?? this.step,
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
    email: email ?? this.email,
    resent: resent ?? this.resent,
  );
}

/// Makes the API object the reset talks through.
///
/// Its own, never the app's [Client]: that one may be signed in to another
/// account (when this is reached from "Add an account"), and a password change
/// sent with its access token would change *that* account's password.
typedef PasswordResetApiFactory = MatrixApi Function(Uri homeserver);

final passwordResetApiFactoryProvider = Provider<PasswordResetApiFactory>(
  (ref) =>
      (homeserver) =>
          MatrixApi(homeserver: homeserver, httpClient: http.Client()),
);

/// Resets a forgotten password through the email on the account.
///
/// The spec's flow, as Element does it: ask the homeserver to mail a link
/// (`/account/password/email/requestToken`), let the user open it, then post
/// the new password with the session id and secret as proof
/// (`m.login.email.identity`). The homeserver is the only party that knows
/// whether the link has been opened, so "Continue" simply tries and explains
/// the refusal if it has not.
class PasswordResetController extends Notifier<PasswordResetState> {
  MatrixApi? _api;
  String? _clientSecret;
  String? _sid;
  int _sendAttempt = 0;

  @override
  PasswordResetState build() {
    ref.onDispose(_forget);
    return const PasswordResetState();
  }

  /// Sends the email. Returns whether it went out.
  Future<bool> sendEmail({
    required String homeserver,
    required String email,
  }) async {
    if (state.busy) return false;
    final address = email.trim();
    if (!_looksLikeEmail(address)) {
      state = state.copyWith(error: l10n.enterEmailAddressAccount);
      return false;
    }
    state = state.copyWith(busy: true, clearError: true);

    // Each attempt talks through an API object of its own, with its own HTTP
    // client; one that does not end up kept is closed again here.
    MatrixApi? api;
    try {
      api = ref.read(passwordResetApiFactoryProvider)(
        normalizeHomeserver(homeserver),
      );
      await _followWellKnown(api);

      _forget();
      _api = api;
      _clientSecret = newClientSecret();
      _sendAttempt = 1;
      _sid = (await api.requestTokenToResetPasswordEmail(
        _clientSecret!,
        address,
        _sendAttempt,
      )).sid;

      state = PasswordResetState(
        step: PasswordResetStep.newPassword,
        email: address,
      );
      return true;
    } catch (error) {
      if (api != null && !identical(api, _api)) api.httpClient.close();
      state = state.copyWith(busy: false, error: describeResetError(error));
      return false;
    }
  }

  /// Sends the same email again, for a mail that went missing.
  ///
  /// Same secret, higher attempt number: the spec's way of saying "this is a
  /// retry", so the homeserver does not start a second session.
  Future<void> resend() async {
    final api = _api;
    final secret = _clientSecret;
    final email = state.email;
    if (state.busy || api == null || secret == null || email == null) return;
    state = state.copyWith(busy: true, clearError: true);
    try {
      _sendAttempt++;
      _sid = (await api.requestTokenToResetPasswordEmail(
        secret,
        email,
        _sendAttempt,
      )).sid;
      state = state.copyWith(busy: false, resent: true);
    } catch (error) {
      state = state.copyWith(busy: false, error: describeResetError(error));
    }
  }

  /// Sets the new password, once the link has been opened.
  Future<bool> setPassword({
    required String password,
    required bool signOutEverywhere,
  }) async {
    final api = _api;
    final secret = _clientSecret;
    final sid = _sid;
    if (state.busy || api == null || secret == null || sid == null) {
      return false;
    }
    state = state.copyWith(busy: true, clearError: true);

    try {
      await api.changePassword(
        password,
        auth: AuthenticationThreePidCreds(
          type: AuthenticationTypes.emailIdentity,
          threepidCreds: ThreepidCreds(sid: sid, clientSecret: secret),
        ),
        logoutDevices: signOutEverywhere,
      );
      _forget();
      state = const PasswordResetState(step: PasswordResetStep.done);
      return true;
    } catch (error) {
      state = state.copyWith(busy: false, error: describeResetError(error));
      return false;
    }
  }

  /// Back to the first step, for a typo in the address.
  void startOver() {
    _forget();
    state = const PasswordResetState();
  }

  void _forget() {
    _api?.httpClient.close();
    _api = null;
    _clientSecret = null;
    _sid = null;
    _sendAttempt = 0;
  }

  /// Points [api] at the homeserver `.well-known` names, as login does.
  ///
  /// Without it, typing `example.org` for a server that lives at
  /// `matrix.example.org` would mail nothing and say the address is unknown.
  /// A missing or broken `.well-known` is normal and leaves the URL alone.
  static Future<void> _followWellKnown(MatrixApi api) async {
    try {
      final info = await api.getWellknown();
      final base = info.mHomeserver.baseUrl;
      if (base.host.isNotEmpty) api.homeserver = base;
    } catch (_) {
      // No delegation; the typed address is the homeserver.
    }
  }

  static bool _looksLikeEmail(String text) {
    final at = text.indexOf('@');
    return at > 0 && at < text.length - 1 && !text.contains(' ');
  }
}

/// Like [describeAuthError], with the refusals only this flow meets.
String describeResetError(Object error) {
  if (error is MatrixException) {
    switch (error.errcode) {
      // Synapse's answer while the link is still unopened.
      case 'M_UNAUTHORIZED':
      case 'M_THREEPID_AUTH_FAILED':
        return l10n.linkEmailHasNot;
      case 'M_THREEPID_NOT_FOUND':
        return l10n.noAccountHomeserverUses;
      case 'M_THREEPID_DENIED':
      case 'M_THREEPID_MEDIUM_NOT_SUPPORTED':
        return l10n.homeserverDoesNotReset;
      case 'M_WEAK_PASSWORD':
        return error.errorMessage.isNotEmpty
            ? error.errorMessage
            : l10n.homeserverRejectedPasswordToo;
      case 'M_UNRECOGNIZED':
        return l10n.homeserverDoesNotSupport;
    }
  }
  return describeAuthError(error);
}

final passwordResetControllerProvider =
    NotifierProvider.autoDispose<PasswordResetController, PasswordResetState>(
      PasswordResetController.new,
    );
