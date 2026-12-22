// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A session a closing browser tab takes along: where to end it, with what,
/// and the database to delete (`browser_session.dart`).
typedef LeftSession = ({Uri homeserver, String token, String database});

/// Where [homeserver] ends a session.
Uri logoutUrl(Uri homeserver) => matrixUrl(homeserver, 'logout');

/// Whether the [body] of a 401 says that only the token ran out, not the
/// session.
bool isSoftLogout(String body) =>
    body.contains(RegExp(r'"soft_logout"\s*:\s*true'));

/// Where [homeserver] answers for [endpoint]. Its path is kept: a homeserver
/// may live below one (https://example.org/matrix).
Uri matrixUrl(Uri homeserver, String endpoint) {
  final base = homeserver.path.endsWith('/')
      ? homeserver
      : homeserver.replace(path: '${homeserver.path}/');
  return base.resolve('_matrix/client/v3/$endpoint');
}
