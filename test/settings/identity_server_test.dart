// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/identity_server.dart';
import 'package:hardline/features/spaces/widgets/invite_people_dialog.dart';

void main() {
  test('the lookup hash matches the specification\'s example', () {
    expect(
      hashThreePid('alice@example.com', 'email', 'matrixrocks'),
      '4kenr7N9drpCJ4AfalmlGQVsOn3o2RHjkADUpXJWZUc',
    );
  });

  test('email addresses are lowercased before hashing', () {
    expect(
      hashThreePid('Alice@Example.com', 'email', 'matrixrocks'),
      hashThreePid('alice@example.com', 'email', 'matrixrocks'),
    );
  });

  test('the unhashed lookup address is the plain wire format', () {
    expect(
      plainThreePid(' Alice@Example.com ', 'email'),
      'alice@example.com email',
    );
  });

  test('terms are read in English where offered', () {
    final terms = policiesFromTerms({
      'policies': {
        'privacy': {
          'version': '1',
          'de': {'name': 'Datenschutz', 'url': 'https://is/de'},
          'en': {'name': 'Privacy', 'url': 'https://is/en'},
        },
        'tos': {
          'version': '2',
          'fr': {'name': 'Conditions', 'url': 'https://is/fr'},
        },
      },
    });
    expect(terms, [
      (name: 'Privacy', url: 'https://is/en'),
      (name: 'Conditions', url: 'https://is/fr'),
    ]);
  });

  test('an email is told apart from a user ID', () {
    expect(InvitePeopleDialog.looksLikeEmail('alice@example.org'), isTrue);
    expect(InvitePeopleDialog.looksLikeEmail('@alice:example.org'), isFalse);
    expect(InvitePeopleDialog.looksLikeEmail('alice'), isFalse);
  });
}
