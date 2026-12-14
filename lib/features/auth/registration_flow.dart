// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';
import '../../l10n/l10n.dart';

/// The user-interactive-auth stages this client can drive itself.
///
/// Everything else is handed to a browser. That is not laziness: `m.login.sso`
/// and `m.login.recaptcha` both mean "show the user somebody else's web page
/// and let them interact with it", which needs a webview — a dependency this
/// app does not have and would not want for one screen. `m.login.email.identity`
/// needs the client to poll while the user reads their mail, and to hold the
/// registration open across an application restart.
///
/// Handing those to the homeserver's own registration page is the honest
/// answer: the user finishes there, comes back, and signs in normally.
const Set<String> kSupportedRegistrationStages = {
  AuthenticationTypes.dummy,
  AuthenticationTypes.password,
  'm.login.terms',
  'm.login.registration_token',
};

/// Which flow to attempt, or null when the server offers none we can complete.
///
/// A homeserver offers several flows and the client picks one. Chosen by
/// **fewest stages among the ones we fully support**, because every stage is
/// something to put in front of somebody and the shortest complete path is the
/// kindest one.
///
/// A flow is only a candidate if *every* stage in it is supported. A flow that
/// is three-quarters doable is not doable: getting to the last stage and
/// discovering it needs a captcha wastes the account name and the password
/// somebody just chose.
AuthenticationFlow? chooseRegistrationFlow(List<AuthenticationFlow> flows) {
  AuthenticationFlow? best;
  for (final flow in flows) {
    if (!flow.stages.every(kSupportedRegistrationStages.contains)) continue;
    if (best == null || flow.stages.length < best.stages.length) best = flow;
  }
  return best;
}

/// The next stage of [flow] that has not been completed yet.
///
/// [completed] is the server's own list, which is what makes this reliable:
/// the client does not track its own progress, it asks each time. A stage the
/// server considers done is skipped even if we never consciously did it —
/// which is exactly what happens with `m.login.dummy` on some servers.
String? nextRegistrationStage(AuthenticationFlow flow, List<String> completed) {
  for (final stage in flow.stages) {
    if (!completed.contains(stage)) return stage;
  }
  return null;
}

/// Why registration cannot be completed here, in words worth showing.
///
/// Null when [flows] contains something workable. Deliberately names the
/// obstacle rather than saying "unsupported": somebody who is told a captcha
/// is in the way understands the browser button beneath it, and somebody told
/// "registration failed" does not.
String? registrationBlockedReason(List<AuthenticationFlow> flows) {
  if (flows.isEmpty) {
    return l10n.homeserverDidNotOffer;
  }
  if (chooseRegistrationFlow(flows) != null) return null;

  final stages = {for (final flow in flows) ...flow.stages}
    ..removeAll(kSupportedRegistrationStages);

  if (stages.contains(AuthenticationTypes.recaptcha)) {
    return l10n.homeserverRequiresCaptchaWhich;
  }
  if (stages.contains(AuthenticationTypes.emailIdentity)) {
    return l10n.homeserverRequiresEmailVerification;
  }
  if (stages.contains(AuthenticationTypes.msisdn)) {
    return l10n.homeserverRequiresPhoneNumber;
  }
  return l10n.homeserverAsksKindConfirmation;
}

/// Whether [username] is a plausible localpart.
///
/// Checked before the request so a typo costs no round trip, and deliberately
/// looser than the spec's grammar: homeservers vary in what they accept, so
/// this rejects only what is certainly wrong and lets the server rule on the
/// rest.
String? validateLocalpart(String username) {
  final trimmed = username.trim();
  if (trimmed.isEmpty) return l10n.pickUsername;
  if (trimmed.startsWith('@')) {
    return l10n.justNameWithoutWithout;
  }
  if (trimmed.contains(':')) {
    return l10n.justNameServerComes;
  }
  if (trimmed.contains(RegExp(r'\s'))) {
    return l10n.usernameCannotContainSpaces;
  }
  if (!RegExp(r'^[a-z0-9._=/+-]+$').hasMatch(trimmed)) {
    return l10n.useLowercaseLettersDigits;
  }
  return null;
}

/// Whether the two password fields agree and are worth sending.
String? validatePassword(String password, String confirmation) {
  if (password.isEmpty) return l10n.pickPassword;
  // Deliberately low. The homeserver enforces its own policy and will say so;
  // inventing a stricter one here would reject a password the server would
  // have accepted, with no way for the user to know who objected.
  if (password.length < 8) {
    return l10n.useLeastCharacters;
  }
  if (password != confirmation) return l10n.twoPasswordsDoNot;
  return null;
}

/// The registration page a homeserver's own web client would serve.
///
/// A guess, and openly one: there is no discovery for this. Element's hosted
/// client at the homeserver's domain is the overwhelmingly common answer, and
/// a wrong guess costs a browser tab rather than anything worse.
Uri registrationPageFor(Uri homeserver) =>
    homeserver.replace(path: '/', fragment: '/register');
