// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/widgets/message_body.dart';

void main() {
  test('user links in a body are found, with or without m.mentions', () {
    expect(
      linkedUserIds(
        '<a href="https://matrix.to/#/@mallory:evil.example">@Ole</a> and '
        "<a href='https://matrix.to/#/%40bob%3Aexample.org'>Bob</a> in "
        '<a href="https://matrix.to/#/#room:example.org">a room</a>',
      ),
      {'@mallory:evil.example', '@bob:example.org'},
    );
    expect(linkedUserIds('no links'), isEmpty);
  });
}
