// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What has to come out of a log line before anybody else may read it.
///
/// Two levels:
///
/// * [LogRedaction.secrets] removes what would let somebody act as the
///   person or read their messages: tokens of every kind, passwords, keys.
///   It is applied to everything Hardline logs, the console included.
/// * [LogRedaction.apply] additionally removes who the person is and talks
///   to, and what was said: Matrix IDs, e-mail addresses, message text, the
///   user name in file paths and public IP addresses. This is what goes into
///   a problem report, which ends up on a public issue tracker.
///
/// Matrix IDs and IP addresses are not deleted but replaced by stand-ins
/// (`@user-1:server-1`, `!room-2`, `<ip-1>`), and the same ID always gets the
/// same stand-in, so a log still shows that two lines are about the same room.
class LogRedaction {
  final _stand = <String, Map<String, String>>{};

  /// Forgets every stand-in handed out so far.
  void reset() => _stand.clear();

  /// Everything below, in an order where no step hides something from a
  /// later one: secrets first, because they may contain characters an ID
  /// pattern would split on.
  String apply(String line) {
    var out = secrets(line);
    out = _content(out);
    out = _homePaths(out);
    out = _emails(out);
    out = _matrixIds(out);
    out = _ips(out);
    return out;
  }

  // ---------------------------------------------------------------- secrets

  static const _hidden = '<redacted>';

  /// Names whose value is a secret wherever they appear as `name=value`,
  /// `name: value` or `"name": "value"`.
  static const _secretNames = [
    'access_token',
    'refresh_token',
    'id_token',
    'login_token',
    'loginToken',
    'password',
    'new_password',
    'passphrase',
    'code_verifier',
    'client_secret',
    'session_key',
    'private_key',
    'recovery_key',
  ];

  /// Names too common in ordinary sentences ("media key: error") to be
  /// trusted on their own; their value is taken out only as a JSON field or
  /// an address parameter, as in an OAuth redirect `?code=…`.
  static const _weakSecretNames = ['token', 'jwt', 'code', 'secret', 'key'];

  static final _secretValue = RegExp(
    r'(\b(?:NAMES)["\x27]?\s*[:=]\s*["\x27]?)[^\s"\x27&,;}\]<]+'.replaceAll(
      'NAMES',
      _secretNames.join('|'),
    ),
    caseSensitive: false,
  );

  static final _weakSecretValue = RegExp(
    r'((?:"(?:NAMES)"\s*:\s*"?|[?&](?:NAMES)=))[^\s"&,;}\]<]+'.replaceAll(
      'NAMES',
      _weakSecretNames.join('|'),
    ),
    caseSensitive: false,
  );

  static final _authorization = RegExp(
    r'(\bAuthorization["\x27]?\s*[:=]\s*["\x27]?)([A-Za-z]+\s+)?([^\s"\x27]+)',
    caseSensitive: false,
  );

  static final _bearer = RegExp(
    r'(Bearer\s+)[\w\-.~+/=]+',
    caseSensitive: false,
  );

  /// A JSON Web Token anywhere: LiveKit and OpenID hand these out, and
  /// LiveKit puts it into the address it connects to.
  static final _jwt = RegExp(r'\beyJ[\w-]+\.[\w-]+\.[\w-]*');

  /// Matrix access and refresh tokens by their prefix (Synapse `syt_`/`syr_`,
  /// Matrix Authentication Service `mat_`/`mar_`/`mct_`), wherever they stand.
  static final _matrixToken = RegExp(r'\b(?:syt|syr|mat|mar|mct)_[\w\-]{8,}');

  /// A recovery key: twelve groups of four base58 characters.
  static final _recoveryKey = RegExp(
    r'\b(?:[1-9A-HJ-NP-Za-km-z]{4} ){11}[1-9A-HJ-NP-Za-km-z]{4}\b',
  );

  /// A password in an address, as in `http://name:password@proxy:3128`.
  static final _urlPassword = RegExp(r'(://[^/\s:@]+:)[^@/\s]+@');

  /// Takes out what would let somebody act as the person or read their
  /// messages. Keeps everything else as it was.
  static String secrets(String line) => line
      .replaceAll(_jwt, '<redacted jwt>')
      .replaceAll(_matrixToken, _hidden)
      .replaceAll(_recoveryKey, '<redacted recovery key>')
      .replaceAllMapped(_bearer, (m) => '${m[1]}$_hidden')
      .replaceAllMapped(
        _authorization,
        (m) => '${m[1]}${m[2] ?? ''}${m[3]!.startsWith('<') ? m[3] : _hidden}',
      )
      .replaceAllMapped(_secretValue, (m) => '${m[1]}$_hidden')
      .replaceAllMapped(_weakSecretValue, (m) => '${m[1]}$_hidden')
      .replaceAllMapped(_urlPassword, (m) => '${m[1]}$_hidden@');

  // ---------------------------------------------------------------- content

  /// JSON fields that carry what people wrote or called themselves.
  static final _contentField = RegExp(
    r'("(?:body|formatted_body|displayname|topic|filename|question|'
    r'reason)"\s*:\s*)"(?:[^"\\]|\\.)*"',
  );

  static String _content(String line) =>
      line.replaceAllMapped(_contentField, (m) => '${m[1]}"<text>"');

  // ------------------------------------------------------------------ paths

  /// The account name in a home folder, in either slash direction and as a
  /// `file:` URI: `C:\Users\Name`, `/home/name`, `/Users/name`.
  static final _homePath = RegExp(
    r'((?:\b[A-Za-z]:)?[\\/]+(?:Users|home)[\\/]+)(?!<user>)[^\\/\s:"\x27]+',
    caseSensitive: false,
  );

  static String _homePaths(String line) =>
      line.replaceAllMapped(_homePath, (m) => '${m[1]}<user>');

  // ------------------------------------------------------------ identifiers

  static final _email = RegExp(
    r'\b[\w.+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}\b',
  );

  static String _emails(String line) => line.replaceAll(_email, '<email>');

  static const _server = r'[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*(?::\d{1,5})?';

  /// A user ID, alias, room ID or event ID, plain or percent-encoded as in a
  /// request path. Room IDs without a server (room version 12) and event IDs
  /// are only recognised from 20 characters on, so an ordinary `!` or `$` in
  /// a sentence stays.
  static final _matrixId = RegExp(
    [
      r'(?<![\w%>])(?:',
      // user and alias: @local:server, #alias:server
      r'([@#])([\w.=\-/+]+):(SERVER)',
      r'|(%40|%23)([\w.=\-+]+)%3A(SERVER)',
      // room: !opaque:server, or !opaque from room version 12 on
      r'|(!)([\w\-+/=]+):(SERVER)',
      r'|(%21)([\w\-+=%]+?)%3A(SERVER)',
      r'|(!|%21)([\w\-+/=]{20,})',
      // event: $opaque, with a server only in very old rooms
      r'|(\$|%24)([\w\-+/=]{20,})(?::(SERVER))?',
      ')',
    ].join().replaceAll('SERVER', _server),
    caseSensitive: false,
  );

  String _matrixIds(String line) => line.replaceAllMapped(_matrixId, (m) {
    final (String kind, String local, String? server) = switch (m) {
      _ when m[1] != null => (m[1] == '@' ? 'user' : 'alias', m[2]!, m[3]),
      _ when m[4] != null => (m[4] == '%40' ? 'user' : 'alias', m[5]!, m[6]),
      _ when m[7] != null => ('room', m[8]!, m[9]),
      _ when m[10] != null => ('room', m[11]!, m[12]),
      _ when m[13] != null => ('room', m[14]!, null),
      _ => ('event', m[16]!, m[17]),
    };
    final sigil = switch (kind) {
      'user' => '@',
      'alias' => '#',
      'room' => '!',
      _ => r'$',
    };
    // Plain and percent-encoded spellings of one ID get one stand-in; user
    // IDs and server names are case-insensitive, room and event IDs are not.
    final name = kind == 'user' || kind == 'alias'
        ? _decode(local).toLowerCase()
        : _decode(local);
    final host = server?.toLowerCase();
    final id = _standIn(kind, '$name:${host ?? ''}');
    return host == null
        ? '$sigil$kind-$id'
        : '$sigil$kind-$id:server-${_standIn('server', host)}';
  });

  static String _decode(String text) {
    try {
      return Uri.decodeComponent(text);
    } on ArgumentError {
      return text;
    }
  }

  /// IPv4 addresses; private, loopback and link-local ones stay, because
  /// they say what kind of network a call tried and name nobody.
  static final _ipv4 = RegExp(
    r'(?<![\w.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\w.])',
  );

  /// IPv6 addresses, loosely: at least three groups, so that times
  /// (`12:34:56`) and `file.dart:12:3` stay.
  static final _ipv6 = RegExp(
    r'(?<![\w:])(?:[0-9a-f]{1,4}:){2,7}(?::|(?::[0-9a-f]{1,4}){1,6}|[0-9a-f]{1,4})(?![\w:])',
    caseSensitive: false,
  );

  String _ips(String line) => line
      .replaceAllMapped(_ipv4, (m) {
        final parts = [for (var i = 1; i <= 4; i++) int.parse(m[i]!)];
        if (parts.any((p) => p > 255)) return m[0]!;
        final [a, b, ..._] = parts;
        final private =
            a == 10 ||
            a == 127 ||
            a == 0 ||
            (a == 172 && b >= 16 && b <= 31) ||
            (a == 192 && b == 168) ||
            (a == 169 && b == 254) ||
            (a == 100 && b >= 64 && b <= 127);
        return private ? m[0]! : '<ip-${_standIn('ip', m[0]!)}>';
      })
      .replaceAllMapped(_ipv6, (m) {
        final ip = m[0]!.toLowerCase();
        // Needs letters or a double colon to be an address and not, say,
        // a run of numbers.
        if (!ip.contains('::') && !RegExp('[a-f]').hasMatch(ip)) return ip;
        final local =
            ip == '::1' || ip.startsWith('fe80:') || ip.startsWith('fd');
        return local ? ip : '<ip-${_standIn('ip', ip)}>';
      });

  String _standIn(String kind, String value) {
    final seen = _stand.putIfAbsent(kind, () => {});
    return seen.putIfAbsent(value, () => '${seen.length + 1}');
  }
}
