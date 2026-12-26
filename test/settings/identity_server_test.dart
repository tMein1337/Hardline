// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/identity_server.dart';
import 'package:hardline/features/spaces/widgets/invite_people_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

class _Client extends Fake implements Client {
  _Client(this.httpClient);

  @override
  final http.Client httpClient;
}

void main() {
  test('a refused lookup is not taken for an unknown address', () async {
    IdentityServerSession session(int details, int lookup) =>
        IdentityServerSession(
          _Client(
            MockClient(
              (request) async => request.url.path.endsWith('hash_details')
                  ? http.Response(
                      '{"lookup_pepper": "p", "algorithms": ["sha256"]}',
                      details,
                    )
                  : http.Response('{"mappings": {}}', lookup),
            ),
          ),
          Uri.parse('https://is.example'),
          'token',
        );
    const email = 'alice@example.org';
    expect(await session(200, 200).lookupEmail(email), isNull);
    await expectLater(session(404, 200).lookupEmail(email), throwsException);
    await expectLater(session(403, 200).lookupEmail(email), throwsException);
    await expectLater(session(200, 500).lookupEmail(email), throwsException);
  });

  test('neither is a lookup this app does not know how to ask for', () async {
    final session = IdentityServerSession(
      _Client(
        MockClient((_) async => http.Response('{"algorithms": ["new"]}', 200)),
      ),
      Uri.parse('https://is.example'),
      'token',
    );
    await expectLater(session.lookupEmail('a@x.org'), throwsException);
  });

  test('too many lookups at once are waited out', () async {
    final asked = <String>[];
    final session = IdentityServerSession(
      _Client(
        MockClient((request) async {
          asked.add(request.url.pathSegments.last);
          return switch (asked.length) {
            1 => http.Response(
              '{"lookup_pepper": "p", "algorithms": ["none"]}',
              200,
            ),
            2 => http.Response('{"retry_after_ms": 1}', 429),
            _ => http.Response(
              '{"mappings": {"a@x.org email": "@a:x.org"}}',
              200,
            ),
          };
        }),
      ),
      Uri.parse('https://is.example'),
      'token',
    );
    expect(await session.lookupEmail('a@x.org'), '@a:x.org');
    expect(await session.lookupEmail('b@x.org'), isNull);
    expect(asked, ['hash_details', 'lookup', 'lookup', 'lookup']);
  });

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
