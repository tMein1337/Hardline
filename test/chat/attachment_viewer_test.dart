// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/viewer/attachment_viewer.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  testWidgets('the header names the sender, size and place in the run', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = FakeMatrixClient()..addRoom('!r:x', name: 'Lobby');
    final room = client.getRoomById('!r:x')!;
    Event file(String id) => Event(
      eventId: id,
      senderId: '@lena:x',
      type: EventTypes.Message,
      content: {
        'msgtype': 'm.file',
        'body': '$id.zip',
        'url': 'mxc://x/$id',
        'info': {'size': 2048},
      },
      originServerTs: DateTime(2026, 12, 13, 14, 16),
      room: room,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: AttachmentViewer(items: [file('a'), file('b')], start: 0),
        ),
      ),
    );
    await tester.pump();
    final meta = tester.widget<Text>(find.byKey(const Key('viewer_meta')));
    expect(meta.data, contains('2.0 KB'));
    expect(meta.data, contains('1 of 2 from'));
    expect(find.text('a.zip'), findsWidgets);
  });

  testWidgets('a picture can be copied; another file cannot', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = FakeMatrixClient()..addRoom('!r:x', name: 'Lobby');
    final room = client.getRoomById('!r:x')!;
    Event attachment(String id, String msgtype, String body) => Event(
      eventId: id,
      senderId: '@lena:x',
      type: EventTypes.Message,
      content: {'msgtype': msgtype, 'body': body, 'url': 'mxc://x/$id'},
      originServerTs: DateTime(2026, 12, 17),
      room: room,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          clientProvider.overrideWithValue(client),
        ],
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: AttachmentViewer(
            items: [
              attachment('a', 'm.image', 'a.png'),
              attachment('b', 'm.file', 'b.zip'),
            ],
            start: 0,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('viewer_copy_image')), findsOneWidget);

    await tester.tap(find.byKey(const Key('viewer_next')));
    await tester.pump();
    expect(find.byKey(const Key('viewer_copy_image')), findsNothing);
  });
}
