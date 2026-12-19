// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'browser_login.dart';

/// How far the form has got asking the homeserver it names.
enum HomeserverCheck {
  /// Nothing typed yet.
  none,

  /// Asked, no answer yet.
  checking,

  /// Answered: [LoginFormState.options] says how it takes a sign-in.
  found,

  /// Not an address, or no connection to it.
  unreachable,
}

/// Transient state of the login form.
///
/// Deliberately does not hold the typed credentials — those live in the
/// screen's `TextEditingController`s, so a rebuild of this state never
/// round-trips the user's password through provider state.
@immutable
class LoginFormState {
  const LoginFormState({
    this.busy = false,
    this.error,
    this.options,
    this.waitingForBrowser = false,
    this.check = HomeserverCheck.none,
  });

  /// True while a homeserver check or login request is in flight.
  final bool busy;

  /// User-facing failure message, already translated from the SDK's exception.
  final String? error;

  /// How the homeserver in the form can be signed in to, once it has been
  /// asked. Null before that and when it could not be reached, in which case
  /// the form offers a password, as it always did.
  final LoginOptions? options;

  /// The login page is open in the browser and this app is waiting for it to
  /// send the user back.
  final bool waitingForBrowser;

  /// Where asking the typed homeserver stands, for the note under its field.
  final HomeserverCheck check;

  LoginFormState copyWith({
    bool? busy,
    String? error,
    bool clearError = false,
    LoginOptions? options,
    bool clearOptions = false,
    bool? waitingForBrowser,
    HomeserverCheck? check,
  }) => LoginFormState(
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
    options: clearOptions ? null : (options ?? this.options),
    waitingForBrowser: waitingForBrowser ?? this.waitingForBrowser,
    check: check ?? this.check,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LoginFormState &&
          busy == other.busy &&
          error == other.error &&
          options == other.options &&
          waitingForBrowser == other.waitingForBrowser &&
          check == other.check;

  @override
  int get hashCode =>
      Object.hash(busy, error, options, waitingForBrowser, check);
}
