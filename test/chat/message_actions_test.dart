// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/widgets/message_actions.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';

import '../support/fake_matrix.dart';

void main() {
  late FakeMatrixClient client;
  late Room room;
  final copied = <String>[];

  setUp(() {
    client = FakeMatrixClient();
    room = client.addRoom('!a:example.org');
    copied.clear();
  });

  Event message(Map<String, Object?> content) => Event(
    content: content,
    type: EventTypes.Message,
    eventId: r'$1',
    senderId: '@alice:example.org',
    originServerTs: DateTime(2026),
    room: room,
  );

  Future<void> pumpBar(WidgetTester tester, Event event) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clientProvider.overrideWithValue(client)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Center(
              child: MessageActionBar(original: event, shown: event),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('copies the whole message and says so', (tester) async {
    await pumpBar(
      tester,
      message({
        'msgtype': MessageTypes.Text,
        'body': 'first line\nsecond line',
      }),
    );

    await tester.tap(find.byKey(const Key('message_action_copy')));
    await tester.pump();

    expect(copied, ['first line\nsecond line']);
    expect(find.byIcon(Icons.check), findsOneWidget);

    // The tick goes back to the copy icon on its own.
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.byIcon(Icons.copy_outlined), findsOneWidget);
  });

  testWidgets('a picture without a caption offers no copy', (tester) async {
    await pumpBar(
      tester,
      message({
        'msgtype': MessageTypes.Image,
        'body': 'cat.png',
        'filename': 'cat.png',
        'url': 'mxc://x/cat',
      }),
    );

    expect(find.byKey(const Key('message_action_copy')), findsNothing);
  });
}
