// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/util/log_redaction.dart';

void main() {
  late LogRedaction redaction;
  setUp(() => redaction = LogRedaction());
  String clean(String line) => redaction.apply(line);

  group('secrets', () {
    test('tokens and passwords, as before', () {
      expect(
        LogRedaction.secrets('Authorization: Bearer syt_abc.def-123'),
        'Authorization: Bearer <redacted>',
      );
      expect(
        LogRedaction.secrets('{"access_token": "abc", "device_id": "X"}'),
        '{"access_token": "<redacted>", "device_id": "X"}',
      );
      expect(
        LogRedaction.secrets('/sync?access_token=abc&since=s1'),
        '/sync?access_token=<redacted>&since=s1',
      );
      expect(
        LogRedaction.secrets('proxy http://ole:hunter2@proxy:3128'),
        'proxy http://ole:<redacted>@proxy:3128',
      );
      expect(
        LogRedaction.secrets('Authorization: Basic b2xlOmh1bnRlcjI='),
        'Authorization: Basic <redacted>',
      );
    });

    test('LiveKit and OpenID JWTs, also inside an address', () {
      const jwt =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJvbGUifQ.'
          'c2lnbmF0dXJlLXZhbHVlLWhlcmU';
      expect(
        LogRedaction.secrets('connecting to wss://sfu.example.org/rtc?x=$jwt'),
        'connecting to wss://sfu.example.org/rtc?x=<redacted jwt>',
      );
      expect(
        LogRedaction.secrets('{"jwt": "$jwt"}'),
        '{"jwt": "<redacted jwt>"}',
      );
    });

    test('OAuth code, client secret and verifier', () {
      expect(
        LogRedaction.secrets('http://127.0.0.1:5000/cb?code=abc123&state=xyz'),
        'http://127.0.0.1:5000/cb?code=<redacted>&state=xyz',
      );
      expect(
        LogRedaction.secrets(
          'POST body client_secret=s3cr3t&code_verifier=v3r1f1er',
        ),
        'POST body client_secret=<redacted>&code_verifier=<redacted>',
      );
      expect(
        LogRedaction.secrets('{"client_secret":"s3","token":"t0k"}'),
        '{"client_secret":"<redacted>","token":"<redacted>"}',
      );
    });

    test('Matrix tokens by their prefix, wherever they stand', () {
      expect(
        LogRedaction.secrets('stored syt_b2xl_AbCdEfGhIj_123 for later'),
        'stored <redacted> for later',
      );
      expect(LogRedaction.secrets('mat_AbCdEfGhIjKl0123'), '<redacted>');
    });

    test('a recovery key', () {
      const key = 'EsTc 9Xyz ABCD EFGH JKLM NPQR STUV WXYZ abcd efgh ijkm nopq';
      expect(
        LogRedaction.secrets('key was $key.'),
        'key was <redacted recovery key>.',
      );
    });

    test('room keys in event content', () {
      expect(
        LogRedaction.secrets('{"session_key": "AgAAA", "key": "abc"}'),
        '{"session_key": "<redacted>", "key": "<redacted>"}',
      );
    });

    test('ordinary sentences with the same words stay', () {
      for (final line in [
        '[voice] unreadable media key: FormatException',
        'Could not read the system key: denied',
        'Process exited with code: 1',
        'LiveKit token via /sfu/get (slot m.call#ROOM)',
      ]) {
        expect(LogRedaction.secrets(line), line);
      }
    });
  });

  group('what goes into a report', () {
    test('Matrix IDs become stand-ins, the same ID the same one', () {
      expect(
        clean('Joined !abcdefgh:example.org as @ole:example.org'),
        'Joined !room-1:server-1 as @user-1:server-1',
      );
      expect(
        clean('@Ole:Example.org left !abcdefgh:example.org, @eve:evil.test'),
        '@user-1:server-1 left !room-1:server-1, @user-2:server-2',
      );
    });

    test('room IDs without a server, event IDs and aliases', () {
      const room = '!AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcd';
      const event = r'$AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcd';
      expect(
        clean('Could not fetch $event in $room: timeout'),
        r'Could not fetch $event-1 in !room-1: timeout',
      );
      expect(clean('#hardline:example.org'), '#alias-1:server-1');
    });

    test('percent-encoded IDs in request paths', () {
      expect(
        clean(
          'PUT /_matrix/client/v3/rooms/%21abcdefgh%3Aexample.org/send '
          'for @ole:example.org in !abcdefgh:example.org',
        ),
        'PUT /_matrix/client/v3/rooms/!room-1:server-1/send '
        'for @user-1:server-1 in !room-1:server-1',
      );
      expect(
        clean('/profile/%40ole%3Aexample.org'),
        '/profile/@user-1:server-1',
      );
    });

    test('exclamation marks and dollar signs in sentences stay', () {
      const line = r'Failed! Costs $5, see !here and file.dart:12:3';
      expect(clean(line), line);
    });

    test('message text and names in JSON', () {
      expect(
        clean('{"msgtype":"m.text","body":"Hi \\"you\\"","displayname":"Ole"}'),
        '{"msgtype":"m.text","body":"<text>","displayname":"<text>"}',
      );
    });

    test('the user name in file paths', () {
      expect(
        clean(r'C:\Users\Mein1337\AppData\Roaming\hardline\db.sqlite'),
        r'C:\Users\<user>\AppData\Roaming\hardline\db.sqlite',
      );
      expect(
        clean('#3 main (file:///C:/Users/Mein1337/Hardline/lib/main.dart:9:5)'),
        '#3 main (file:///C:/Users/<user>/Hardline/lib/main.dart:9:5)',
      );
      expect(
        clean('/home/mein/.local/share/hardline'),
        '/home/<user>/.local/share/hardline',
      );
      expect(clean('/Users/mein1337/Desktop'), '/Users/<user>/Desktop');
    });

    test('e-mail addresses', () {
      expect(
        clean('Sent the code to ole@example.org.'),
        'Sent the code to <email>.',
      );
    });

    test('public IP addresses become stand-ins, private ones stay', () {
      expect(
        clean(
          '[livekit] publisher local-candidate: srflx udp 203.0.113.7:5000',
        ),
        '[livekit] publisher local-candidate: srflx udp <ip-1>:5000',
      );
      expect(
        clean('host udp 192.168.1.20:5000 and 10.0.0.2, again 203.0.113.7'),
        'host udp 192.168.1.20:5000 and 10.0.0.2, again <ip-1>',
      );
      expect(
        clean('srflx 2001:db8:85a3::8a2e:370:7334 and fe80::1'),
        'srflx <ip-2> and fe80::1',
      );
    });

    test('times, versions and stack positions stay', () {
      const line =
          '12:34:56.789 Hardline 1.0.0-beta.1 (lib/a.dart:120:7) took 15 ms';
      expect(clean(line), line);
    });

    test('reset forgets the stand-ins', () {
      clean('@a:x.org');
      expect(clean('@b:x.org'), '@user-2:server-1');
      redaction.reset();
      expect(clean('@b:x.org'), '@user-1:server-1');
    });
  });
}
