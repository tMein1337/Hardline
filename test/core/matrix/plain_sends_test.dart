// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/matrix/plain_sends.dart';

const _room = '!a:example.org';

void main() {
  group('withoutQuote', () {
    const reply = {
      'm.in_reply_to': {'event_id': r'$q'},
    };

    test('takes out the message that is answered', () {
      final content = withoutQuote({
        'msgtype': 'm.text',
        'body': '> <@a:x> secret\n> \n> more\n\nyes\n\n> mine',
        'format': 'org.matrix.custom.html',
        'formatted_body':
            '<mx-reply><blockquote>secret\nmore</blockquote></mx-reply>yes',
        'm.relates_to': reply,
      });
      expect(content['body'], 'yes\n\n> mine');
      expect(content['formatted_body'], 'yes');
      expect(content['m.relates_to'], reply);
    });

    test('leaves everything else as it was written', () {
      for (final relation in [
        null,
        {'rel_type': 'm.thread', 'is_falling_back': true, ...reply},
      ]) {
        final content = {
          'body': '> <b>\n\nyes',
          'formatted_body': 'yes',
          'm.relates_to': ?relation,
        };
        expect(withoutQuote(content), content);
      }
      expect(
        withoutQuote({'body': 'yes', 'm.relates_to': reply})['body'],
        'yes',
      );
    });
  });

  group('sendInTheClear', () {
    test('is for one room and one send', () async {
      expect(mayGoInTheClear(_room), isFalse);
      late Future<bool> after;
      final gate = Completer<void>();
      await sendInTheClear(_room, () async {
        expect(mayGoInTheClear(_room), isTrue);
        expect(mayGoInTheClear('!b:example.org'), isFalse);
        after = gate.future.then((_) => mayGoInTheClear(_room));
        await Future<void>.delayed(Duration.zero);
        expect(mayGoInTheClear(_room), isTrue);
      });
      gate.complete();
      // What it left running may not.
      expect(await after, isFalse);
      expect(mayGoInTheClear(_room), isFalse);
    });

    test('ends with a failure as well', () async {
      late bool Function() later;
      await expectLater(
        sendInTheClear(_room, () async {
          later = Zone.current.bindCallback(() => mayGoInTheClear(_room));
          throw StateError('no');
        }),
        throwsStateError,
      );
      expect(later(), isFalse);
    });
  });
}
