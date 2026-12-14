// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/backgrounds/background_picker.dart';
import 'package:hardline/features/chat/backgrounds/chat_background.dart';
import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_matrix.dart';

void main() {
  test('round-trips and tolerates junk', () {
    const all = ChatBackgrounds(
      global: ChatBackground(kind: ChatBackdrop.dots, dim: 0.5),
      overrides: {
        '!r:x': ChatBackground(kind: ChatBackdrop.image, imagePath: '/a.png'),
      },
    );
    expect(
      jsonEncode(
        ChatBackgrounds.fromJson(jsonDecode(jsonEncode(all))).toJson(),
      ),
      jsonEncode(all.toJson()),
    );

    final junk = ChatBackgrounds.fromJson({
      'global': {'kind': 'lava', 'dim': 9},
      'overrides': {
        '!r:x': {'kind': 'image'},
      },
    });
    expect(junk.global.kind, ChatBackdrop.aurora);
    expect(junk.global.dim, ChatBackground.maxDim);
    // An image without a path has nothing to show.
    expect(junk.overrides['!r:x']!.kind, ChatBackdrop.none);
  });

  test('a room wins over its space, a space over the global one', () {
    const all = ChatBackgrounds(
      global: ChatBackground(kind: ChatBackdrop.aurora),
      overrides: {
        '!room:x': ChatBackground(kind: ChatBackdrop.ember),
        '!space:x': ChatBackground(kind: ChatBackdrop.dots),
      },
    );
    expect(
      all.resolve('!room:x', spaces: ['!space:x']).kind,
      ChatBackdrop.ember,
    );
    expect(
      all.resolve('!other:x', spaces: ['!space:x']).kind,
      ChatBackdrop.dots,
    );
    expect(all.resolve('!other:x').kind, ChatBackdrop.aurora);
  });

  testWidgets('a room gets its own background and can go back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        clientProvider.overrideWithValue(FakeMatrixClient()),
      ],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildThemeData(
            AppPalettes.dark,
            AppMetrics.standard,
            floating: true,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const Key('open'),
                onPressed: () =>
                    showRoomBackgroundCard(context, id: '!r:x', name: 'Lobby'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('room_background_card')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_background_ember')));
    await tester.pump();
    expect(
      container.read(chatBackgroundsProvider).overrides['!r:x']!.kind,
      ChatBackdrop.ember,
    );
    expect(find.byKey(const Key('chat_background_dim')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_background_default')));
    await tester.pump();
    expect(container.read(chatBackgroundsProvider).overrides, isEmpty);
  });
}
