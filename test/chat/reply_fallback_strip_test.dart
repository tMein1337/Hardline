// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/widgets/message_body.dart';

void main() {
  test('reply fallbacks are stripped like the old non-greedy pattern', () {
    expect(
      stripHtmlReplyFallback('<mx-reply>quoted</mx-reply>answer'),
      'answer',
    );
    expect(
      stripHtmlReplyFallback(
        'a<MX-REPLY>one\nline</Mx-Reply>b<mx-reply>two</mx-reply>c',
      ),
      'abc',
    );
    // The first opening tag pairs with the first closing tag after it.
    expect(
      stripHtmlReplyFallback('<mx-reply>x<mx-reply>y</mx-reply>z</mx-reply>'),
      'z</mx-reply>',
    );
    expect(stripHtmlReplyFallback('<mx-reply>unclosed'), '<mx-reply>unclosed');
    expect(stripHtmlReplyFallback('plain'), 'plain');
  });

  test('many unclosed reply tags do not take quadratic time', () {
    final html = '<mx-reply>' * 50000;
    final watch = Stopwatch()..start();
    expect(stripHtmlReplyFallback(html), html);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });
}
