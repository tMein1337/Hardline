// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/widgets/system_event_tile.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

const _room = '!dm:example.org';
const _alice = '@alice:example.org';

void main() {
  // What the SDK leaves behind when it has no key for a message: the event
  // keeps its encrypted type and gets an `m.bad.encrypted` body naming the
  // exception. The row has to say whose message it was, not the exception.
  testWidgets('a message without its key says whose it was', (tester) async {
    final client = FakeMatrixClient();
    final room = client.addRoom(_room);
    client.member(_room, _alice, displayName: 'Alice');

    final event = Event(
      type: EventTypes.Encrypted,
      content: {
        'msgtype': MessageTypes.BadEncrypted,
        'body': 'Exception: The sender has not sent us the session key.',
        'can_request_session': true,
      },
      senderId: _alice,
      eventId: r'$undecryptable',
      room: room,
      originServerTs: DateTime(2026, 12, 16, 18),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: SystemEventTile(event: event)),
        ),
      ),
    );

    expect(
      find.textContaining("Message from Alice can't be decrypted"),
      findsOneWidget,
    );
    expect(find.textContaining('Exception'), findsNothing);
    expect(find.byIcon(Icons.key_off_outlined), findsOneWidget);
  });
}
