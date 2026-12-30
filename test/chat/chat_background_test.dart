// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/chat/backgrounds/background_picker.dart';
import 'package:hardline/features/chat/backgrounds/chat_background.dart';
import 'package:hardline/theme/color_slots.dart';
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

  test('a dim counts as chosen only once it was', () {
    ChatBackground read(Map<String, Object?> json) =>
        ChatBackground.fromJson(jsonDecode(jsonEncode(json)));
    // What versions without the difference saved for an untouched slider.
    expect(read({'kind': 'dots', 'dim': 0.3}).dim, isNull);
    expect(read({'kind': 'dots'}).dim, isNull);
    expect(read({'kind': 'dots', 'dim': 0.1}).dim, 0.1);
    for (final dim in [null, 0.0, 0.3, 0.7]) {
      final background = ChatBackground(kind: ChatBackdrop.dots, dim: dim);
      expect(read(background.toJson()), background);
      // For versions that know nothing of it.
      expect(background.toJson()['dim'], dim ?? 0.3);
    }
  });

  test('a picture that does not go with the theme starts faded', () {
    const image = ChatBackground(kind: ChatBackdrop.image, imagePath: '/a');
    expect(image.shownDim(light: true, imageBrightness: 0.1), 0.7);
    expect(image.shownDim(light: true, imageBrightness: 0.9), 0.3);
    expect(image.shownDim(light: false, imageBrightness: 0.1), 0.3);
    expect(image.shownDim(light: false, imageBrightness: 0.9), 0.7);
    // Not readable, and moved by hand.
    expect(image.shownDim(light: true), 0.3);
    expect(
      image.copyWith(dim: 0.1).shownDim(light: true, imageBrightness: 0.1),
      0.1,
    );
    expect(
      const ChatBackground().shownDim(light: true, imageBrightness: 0.1),
      0.3,
    );
  });

  test('only another picture starts with a dim of its own', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    double? dim() => container.read(chatBackgroundsProvider).global.dim;
    controller
      ..setDim(null, 0.1)
      ..choose(null, ChatBackdrop.dots);
    expect(dim(), 0.1);
    controller.choose(null, ChatBackdrop.image, imagePath: '/a.png');
    expect(dim(), isNull);
    controller
      ..setDim(null, 0.2)
      ..choose(null, ChatBackdrop.image, imagePath: '/a.png');
    expect(dim(), 0.2);
    controller.choose(null, ChatBackdrop.image, imagePath: '/b.png');
    expect(dim(), isNull);
  });

  test('the average brightness leaves out what is see-through', () {
    ByteData pixels(List<int> bytes) =>
        ByteData.sublistView(Uint8List.fromList(bytes));
    expect(averageBrightness(pixels([0, 0, 0, 0])), isNull);
    expect(
      averageBrightness(pixels([255, 255, 255, 255, 0, 0, 0, 0])),
      closeTo(1, 0.001),
    );
    expect(
      averageBrightness(pixels([255, 255, 255, 255, 0, 0, 0, 255])),
      closeTo(0.5, 0.001),
    );
  });

  final shot = GlobalKey();

  Future<ByteData> render(
    WidgetTester tester,
    ChatBackground background,
    Color base, {
    bool light = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: RepaintBoundary(
            key: shot,
            child: ChatBackdropView(
              background: background,
              base: base,
              light: light,
            ),
          ),
        ),
      ),
    );
    // Reading a picture takes real time.
    for (var i = 0; background.imagePath != null && i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final boundary =
        shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 0.25);
      return image.toByteData();
    }))!;
  }

  double lowestContrast(ByteData pixels, Color text) {
    final a = text.computeLuminance();
    var lowest = double.infinity;
    for (var i = 0; i < pixels.lengthInBytes; i += 4) {
      final b = Color.fromARGB(
        255,
        pixels.getUint8(i),
        pixels.getUint8(i + 1),
        pixels.getUint8(i + 2),
      ).computeLuminance();
      final contrast = a > b
          ? (a + 0.05) / (b + 0.05)
          : (b + 0.05) / (a + 0.05);
      if (contrast < lowest) lowest = contrast;
    }
    return lowest;
  }

  for (final (name, palette) in [
    ('Day Panel', AppPalettes.day),
    ('Overcast', AppPalettes.overcast),
    ('Logbook', AppPalettes.logbook),
  ]) {
    testWidgets('text can be read on every background in $name', (
      tester,
    ) async {
      for (final kind in [
        ChatBackdrop.aurora,
        ChatBackdrop.ember,
        ChatBackdrop.dots,
      ]) {
        final pixels = await render(
          tester,
          ChatBackground(kind: kind),
          palette.timelineBackground,
        );
        expect(
          lowestContrast(pixels, palette.textPrimary),
          greaterThan(7),
          reason: kind.name,
        );
        expect(
          lowestContrast(pixels, palette.textMuted),
          greaterThanOrEqualTo(4.5),
          reason: kind.name,
        );
      }
    });
  }

  test('text decides what a theme in the middle tones gets', () {
    AppPalette palette(Color text) => AppPalettes.day.applyOverrides({
      ColorSlot.timelineBackground: 0xFF7F9FC8,
      ColorSlot.textPrimary: text.toARGB32(),
    });
    expect(palette(const Color(0xFF101010)).hasDarkText, isTrue);
    expect(palette(const Color(0xFFFFFFFF)).hasDarkText, isFalse);
  });

  testWidgets('a see-through theme colour leaves no hole', (tester) async {
    for (final kind in ChatBackdrop.values) {
      if (kind == ChatBackdrop.none) continue;
      final pixels = await render(
        tester,
        ChatBackground(kind: kind),
        const Color(0x40FFFFFF),
      );
      expect(pixels.getUint8(3), 255, reason: kind.name);
    }
  });

  testWidgets('a black picture is faded to light in a light theme', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('hardline_backdrop');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/black.png');
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawPaint(Paint());
      final image = await recorder.endRecording().toImage(8, 8);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      file.writeAsBytesSync(png!.buffer.asUint8List());
    });
    final background = ChatBackground(
      kind: ChatBackdrop.image,
      imagePath: file.path,
    );
    final light = await render(
      tester,
      background,
      AppPalettes.day.timelineBackground,
    );
    // 70 % of the timeline colour's 0xF6 over black.
    expect(light.getUint8(0), closeTo(0xF6 * 0.7, 3));
    final dark = await render(
      tester,
      background,
      AppPalettes.dark.timelineBackground,
      light: false,
    );
    expect(dark.getUint8(0), 0);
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
      ..choose(null, ChatBackdrop.image, imagePath: '/a.png')
      ..choose('!one:x', ChatBackdrop.image, imagePath: '/a.png')
      ..choose('!two:x', ChatBackdrop.image, imagePath: '/a.png')
      ..choose('!three:x', ChatBackdrop.image, imagePath: '/b.png');
    expect(now().images, ['/b.png', '/a.png']);

    final removed = controller.removeImage('/a.png')!;
    expect(now().images, ['/b.png']);
    expect(now().global.kind, ChatBackdrop.aurora);
    expect(now().overrides, {'!three:x': b});
    // It is gone after a restart too.
    await pumpEventQueue();
    expect(open().read(chatBackgroundsProvider).images, ['/b.png']);

    // What was chosen in between stays.
    controller.choose('!two:x', ChatBackdrop.image, imagePath: '/b.png');
    controller.restoreImage(removed);
    expect(now().images, ['/b.png', '/a.png']);
    expect(now().global, a);
    expect(now().overrides, {'!one:x': a, '!two:x': b, '!three:x': b});
  });

  test('another window\'s pictures are there once refreshed', () async {
    SharedPreferences.setMockInitialValues({'other': 'cached'});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    ChatBackgrounds now() => container.read(chatBackgroundsProvider);
    controller.addImage('/a.png');
    await pumpEventQueue();

    // Written by the other process, below this one's cache.
    Future<void> elsewhere(List<String> images) =>
        SharedPreferencesStorePlatform.instance.setValue(
          'String',
          'flutter.chat_backgrounds_v1',
          jsonEncode({'images': images}),
        );
    await elsewhere(['/b.png', '/a.png']);
    await controller.refresh();
    expect(now().images, ['/b.png', '/a.png']);

    // A change made while it reads goes on top of what it reads.
    await elsewhere(['/c.png', '/b.png', '/a.png']);
    final reading = controller.refresh();
    controller.addImage('/d.png');
    await reading;
    await pumpEventQueue();
    const all = ['/d.png', '/c.png', '/b.png', '/a.png'];
    expect(now().images, all);
    await prefs.reload();
    expect(
      ChatBackgrounds.fromJson(
        jsonDecode(prefs.getString('chat_backgrounds_v1')!),
      ).images,
      all,
    );

    // Something else has reloaded the settings: still noticed.
    await elsewhere(['/e.png']);
    await prefs.reload();
    await controller.refresh();
    expect(now().images, ['/e.png']);
  });

  test('Undo brings the picture back when only the dim moved', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    ChatBackground global() => container.read(chatBackgroundsProvider).global;

    controller
      ..addImage('/a.png')
      ..choose(null, ChatBackdrop.image, imagePath: '/a.png');
    final removed = controller.removeImage('/a.png')!;
    controller
      ..setDim(null, 0.5)
      ..restoreImage(removed);
    expect(global().imagePath, '/a.png');
    expect(global().dim, 0.5);

    // The same background as after removing, but chosen by hand.
    controller.choose('!r:x', ChatBackdrop.image, imagePath: '/a.png');
    final again = controller.removeImage('/a.png')!;
    controller
      ..choose(null, ChatBackdrop.dots)
      ..choose(null, ChatBackdrop.aurora)
      ..reset('!r:x')
      ..restoreImage(again);
    expect(global().kind, ChatBackdrop.aurora);
    expect(container.read(chatBackgroundsProvider).overrides, isEmpty);
    expect(container.read(chatBackgroundsProvider).images, ['/a.png']);
  });

  test('Undo leaves what another window chose', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    controller
      ..addImage('/a.png')
      ..choose(null, ChatBackdrop.image, imagePath: '/a.png');
    final removed = controller.removeImage('/a.png')!;
    await pumpEventQueue();
    const dots = ChatBackground(kind: ChatBackdrop.dots);
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode(const ChatBackgrounds(global: dots)),
    );
    // Undo comes while the other window's choice is still being read.
    final reading = controller.refresh();
    controller.restoreImage(removed);
    await reading;
    expect(container.read(chatBackgroundsProvider).global, dots);
    expect(container.read(chatBackgroundsProvider).images, ['/a.png']);
  });

  test('Undo works after another window moved only the dim', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier)
      ..addImage('/a.png')
      ..choose(null, ChatBackdrop.image, imagePath: '/a.png');
    final removed = controller.removeImage('/a.png')!;
    await pumpEventQueue();
    final now = container.read(chatBackgroundsProvider);
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode(now.copyWith(global: now.global.copyWith(dim: 0.7))),
    );
    await controller.refresh();
    controller.restoreImage(removed);
    final global = container.read(chatBackgroundsProvider).global;
    expect(global.showsImage('/a.png'), isTrue);
    expect(global.dim, 0.7);
  });

  test('moving the dim keeps what another window chose', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    const dots = ChatBackground(kind: ChatBackdrop.dots);
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode(
        const ChatBackgrounds(global: dots, overrides: {'!r:x': dots}),
      ),
    );
    // The slider moves while the other window's choice is still being read.
    final reading = controller.refresh();
    controller
      ..setDim(null, 0.6)
      ..setDim('!r:x', 0.7);
    await reading;
    final now = container.read(chatBackgroundsProvider);
    expect(now.global, dots.copyWith(dim: 0.6));
    expect(now.overrides, {'!r:x': dots.copyWith(dim: 0.7)});
  });

  test('Undo knows what another window had just chosen', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier)
      ..addImage('/a.png');
    await pumpEventQueue();
    const a = ChatBackground(kind: ChatBackdrop.image, imagePath: '/a.png');
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode(
        const ChatBackgrounds(
          global: a,
          overrides: {'!one:x': a, '!two:x': a},
          images: ['/a.png'],
        ),
      ),
    );
    // All of it before the other window's choice has been read.
    final reading = controller.refresh();
    final removed = controller.removeImage('/a.png')!;
    controller.reset('!two:x');
    await reading;
    var now = container.read(chatBackgroundsProvider);
    expect(now.global.kind, ChatBackdrop.aurora);
    expect(now.overrides, isEmpty);

    controller.restoreImage(removed);
    now = container.read(chatBackgroundsProvider);
    expect(now.global, a);
    expect(now.overrides, {'!one:x': a});
    expect(now.images, ['/a.png']);
  });

  test('what a refresh took over is stored for an export', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    await controller.store();
    expect(prefs.containsKey('chat_backgrounds_v1'), isFalse);

    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode({
        'images': ['/b.png'],
      }),
    );
    await controller.store();
    expect(prefs.getString('chat_backgrounds_v1'), contains('/b.png'));
  });

  test('a reset in another window is taken over', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier)
      ..addImage('/a.png');
    await pumpEventQueue();
    await SharedPreferencesStorePlatform.instance.remove(
      'flutter.chat_backgrounds_v1',
    );
    await controller.refresh();
    expect(container.read(chatBackgroundsProvider).images, isEmpty);
  });

  test('a change right after a refresh is in the cache too', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final controller = container.read(chatBackgroundsProvider.notifier);
    await SharedPreferencesStorePlatform.instance.setValue(
      'String',
      'flutter.chat_backgrounds_v1',
      jsonEncode({
        'images': ['/b.png'],
      }),
    );
    unawaited(controller.refresh());
    // Joins the one that is running.
    await controller.refresh();
    controller.addImage('/new.png');
    await pumpEventQueue();
    expect(prefs.getString('chat_backgrounds_v1'), contains('/new.png'));
    expect(prefs.getString('chat_backgrounds_v1'), contains('/b.png'));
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

  testWidgets(
    'added pictures are offered, removed and brought back',
    (tester) async {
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
                  onPressed: () => showRoomBackgroundCard(
                    context,
                    id: '!r:x',
                    name: 'Lobby',
                  ),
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

      // The last column too, where a desktop's scrollbar would be.
      await mouse.moveTo(tester.getCenter(tile(2)));
      await tester.pumpAndSettle();
      final last = find.byKey(Key('remove_image_${paths[2]}'));
      await tester.tapAt(
        tester.getCenter(last) + const Offset(6, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tile(2), findsNothing);

      // Back from another window, which has added one.
      await SharedPreferencesStorePlatform.instance.setValue(
        'String',
        'flutter.chat_backgrounds_v1',
        jsonEncode({
          'images': ['/none/new.png', ...paths],
        }),
      );
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('your_image_/none/new.png')), findsOneWidget);

      // Opened again, a chosen picture further down is in view.
      container
          .read(chatBackgroundsProvider.notifier)
          .choose('!r:x', ChatBackdrop.image, imagePath: paths[13]);
      await tester.tapAt(const Offset(990, 790));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(tile(13).hitTestable(), findsOneWidget);
    },
    variant: TargetPlatformVariant.desktop(),
  );
}
