// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/gestures.dart';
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
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/fake_matrix.dart';

void main() {
  test('round-trips and tolerates junk', () {
    const all = ChatBackgrounds(
      global: ChatBackground(kind: ChatBackdrop.dots, dim: 0.5),
      overrides: {
        '!r:x': ChatBackground(kind: ChatBackdrop.image, imagePath: '/a.png'),
      },
      images: ['/b.png', '/a.png'],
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

  test('settings without a list start with the pictures in use', () {
    final all = ChatBackgrounds.fromJson({
      'global': {'kind': 'image', 'image': '/a.png'},
      'overrides': {
        '!r:x': {'kind': 'image', 'image': '/b.png'},
        '!s:x': {'kind': 'image', 'image': '/a.png'},
        // Chosen once, replaced since.
        '!t:x': {'kind': 'dots', 'image': '/c.png'},
      },
    });
    expect(all.images, ['/a.png', '/b.png']);
    expect(all.overrides['!t:x']!.imagePath, isNull);
  });

  test('a removed picture goes everywhere, and can come back', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer open() {
      final c = ProviderContainer(
        overrides: [prefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(c.dispose);
      return c;
    }

    const a = ChatBackground(kind: ChatBackdrop.image, imagePath: '/a.png');
    const b = ChatBackground(kind: ChatBackdrop.image, imagePath: '/b.png');
    final container = open();
    final controller = container.read(chatBackgroundsProvider.notifier);
    ChatBackgrounds now() => container.read(chatBackgroundsProvider);

    controller
      ..addImage('/a.png')
      ..addImage('/b.png')
      ..addImage('/a.png')
      ..setGlobal(a)
      ..setFor('!one:x', a)
      ..setFor('!two:x', a)
      ..setFor('!three:x', b);
    expect(now().images, ['/b.png', '/a.png']);

    final removed = controller.removeImage('/a.png')!;
    expect(now().images, ['/b.png']);
    expect(now().global.kind, ChatBackdrop.aurora);
    expect(now().overrides, {'!three:x': b});
    // It is gone after a restart too.
    await pumpEventQueue();
    expect(open().read(chatBackgroundsProvider).images, ['/b.png']);

    // What was chosen in between stays.
    controller.setFor('!two:x', b);
    controller.restoreImage(removed);
    expect(now().images, ['/b.png', '/a.png']);
    expect(now().global, a);
    expect(now().overrides, {'!one:x': a, '!two:x': b, '!three:x': b});
  });

  test('another window\'s pictures are kept', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    controller.addImage('/a.png');
    await pumpEventQueue();

    // Written by the other process, below this one's cache.
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode({
        'images': ['/b.png', '/a.png'],
      }),
    );
    const dots = ChatBackground(kind: ChatBackdrop.dots);
    controller.setFor('!r:x', dots);
    expect(container.read(chatBackgroundsProvider).overrides['!r:x'], dots);
    await pumpEventQueue();
    final now = container.read(chatBackgroundsProvider);
    expect(now.images, ['/b.png', '/a.png']);
    expect(now.overrides['!r:x'], dots);
    expect(prefs.getString('chat_backgrounds_v1'), jsonEncode(now.toJson()));
  });

  test('Undo reaches rooms only another window knew of', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    controller.addImage('/a.png');
    await pumpEventQueue();

    const a = ChatBackground(kind: ChatBackdrop.image, imagePath: '/a.png');
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode(
        const ChatBackgrounds(
          global: a,
          overrides: {'!r:x': a},
          images: ['/a.png'],
        ),
      ),
    );
    final removed = controller.removeImage('/a.png')!;
    await pumpEventQueue();
    expect(container.read(chatBackgroundsProvider).overrides, isEmpty);

    controller.restoreImage(removed);
    await pumpEventQueue();
    final now = container.read(chatBackgroundsProvider);
    expect(now.images, ['/a.png']);
    expect(now.global, a);
    expect(now.overrides, {'!r:x': a});
  });

  test('a change that could not be saved goes along with the next', () async {
    SharedPreferences.setMockInitialValues({});
    final store = _FailingStore();
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);

    store.failing = true;
    controller.addImage('/a.png');
    await pumpEventQueue();
    expect(container.read(chatBackgroundsProvider).images, ['/a.png']);

    store.failing = false;
    controller.addImage('/b.png');
    await pumpEventQueue();
    expect(container.read(chatBackgroundsProvider).images, [
      '/b.png',
      '/a.png',
    ]);
    await prefs.reload();
    expect(
      ChatBackgrounds.fromJson(
        jsonDecode(prefs.getString('chat_backgrounds_v1')!),
      ).images,
      ['/b.png', '/a.png'],
    );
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
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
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

  testWidgets('added pictures are offered, removed and brought back', (
    tester,
  ) async {
    final paths = [for (var i = 0; i < 14; i++) '/none/$i.png'];
    SharedPreferences.setMockInitialValues({
      'chat_backgrounds_v1': jsonEncode({'images': paths}),
    });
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
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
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
    Finder tile(int i) => find.byKey(Key('your_image_${paths[i]}'));
    ChatBackground? own() =>
        container.read(chatBackgroundsProvider).overrides['!r:x'];

    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    // Three in a row, and only the start of the list: the rest scrolls.
    expect(tester.getTopLeft(tile(2)).dy, tester.getTopLeft(tile(0)).dy);
    expect(tester.getTopLeft(tile(3)).dx, tester.getTopLeft(tile(0)).dx);
    expect(
      tester
          .getSize(
            find.descendant(
              of: find.byKey(const Key('your_images')),
              matching: find.byType(GridView),
            ),
          )
          .height,
      166,
    );

    await tester.tap(tile(1));
    await tester.pumpAndSettle();
    expect(own()!.imagePath, paths[1]);
    expect(find.byKey(const Key('chat_background_dim')), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(tile(1)));
    await tester.pumpAndSettle();
    final cross = find.byKey(Key('remove_image_${paths[1]}'));
    await tester.tap(cross);
    await tester.pumpAndSettle();
    expect(tile(1), findsNothing);
    expect(own(), isNull);

    // The next one slid under the pointer, and a double click takes it too.
    await tester.tapAt(
      tester.getCenter(find.byKey(Key('remove_image_${paths[2]}'))),
    );
    await tester.pumpAndSettle();
    expect(tile(2), findsNothing);
    await tester.tap(find.byKey(const Key('your_images_undo')));
    await tester.pumpAndSettle();
    expect(tile(2), findsOneWidget);
    await tester.tap(find.byKey(const Key('your_images_undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('your_images_undo')), findsNothing);
    expect(tile(1), findsOneWidget);
    expect(own()!.imagePath, paths[1]);

    // Opened again, a chosen picture further down is in view.
    container
        .read(chatBackgroundsProvider.notifier)
        .setFor(
          '!r:x',
          ChatBackground(kind: ChatBackdrop.image, imagePath: paths[13]),
        );
    await tester.tapAt(const Offset(990, 790));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(tile(13).hitTestable(), findsOneWidget);
  });
}

class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();

  bool failing = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) => failing
      ? Future.error(StateError('disk full'))
      : super.setValue(valueType, key, value);
}
