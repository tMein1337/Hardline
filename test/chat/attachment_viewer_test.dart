// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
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
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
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

  group('a click beside the picture', () {
    var chatClicks = 0;
    setUp(() => chatClicks = 0);

    /// Opens the viewer on a 400 × 200 picture, the first of two, over a page
    /// to go back to.
    Future<void> open(WidgetTester tester, {bool wait = true}) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = FakeMatrixClient()..addRoom('!r:x', name: 'Lobby');
      final bytes = (await tester.runAsync(() => _png(400, 200)))!;
      final room = client.getRoomById('!r:x')!;
      final pictures = [
        _Picture('one', bytes, room),
        _Picture('two', bytes, room),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            prefsProvider.overrideWithValue(prefs),
            clientProvider.overrideWithValue(client),
          ],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => chatClicks++,
              child: const Text('chat'),
            ),
          ),
        ),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => AttachmentViewer(items: pictures, start: 0),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => precacheImage(
          tester.widget<Image>(_image).image,
          tester.element(_image),
        ),
      );
      await tester.pump();
      if (wait) await tester.pump(const Duration(seconds: 1));
      expect(tester.getSize(_image), const Size(400, 200));
    }

    testWidgets('closes the viewer', (tester) async {
      await open(tester);
      await tester.tapAt(
        tester.getRect(_image).centerRight + const Offset(40, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_viewer, findsNothing);
      expect(find.text('chat'), findsOneWidget);
    });

    testWidgets('closes it when the mouse slips a little', (tester) async {
      await open(tester);
      final gesture = await tester.startGesture(
        tester.getRect(_image).centerRight + const Offset(40, 0),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(5, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_viewer, findsNothing);
    });

    testWidgets('is ignored right after opening', (tester) async {
      await open(tester, wait: false);
      final beside = tester.getRect(_image).centerRight + const Offset(40, 0);
      await tester.pump(const Duration(milliseconds: 350));
      // Released after the time is up, but pressed before.
      final gesture = await tester.startGesture(
        beside,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });

    testWidgets('does not reach the chat with its second half', (tester) async {
      await open(tester);
      final beside = tester.getRect(_image).centerRight + const Offset(40, 0);
      await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_viewer, findsNothing);
      expect(chatClicks, 0);
      await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
      expect(chatClicks, 1);
    });

    testWidgets('on the picture itself does not', (tester) async {
      await open(tester);
      await tester.tapAt(
        tester.getRect(_image).centerRight - const Offset(10, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });

    testWidgets('is judged by the zoomed picture', (tester) async {
      await open(tester);
      final beside = tester.getRect(_image).centerRight + const Offset(20, 0);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(_image),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();
      expect(tester.getRect(_image).contains(beside), isTrue);
      await tester.tapAt(beside, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });

    testWidgets('released on the next picture does not close it', (
      tester,
    ) async {
      await open(tester);
      final gesture = await tester.startGesture(
        tester.getRect(_image).centerRight + const Offset(40, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });

    testWidgets('that drags and comes back does not close it', (tester) async {
      await open(tester);
      final gesture = await tester.startGesture(
        tester.getRect(_image).centerRight + const Offset(40, 0),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(60, 0));
      await gesture.moveBy(const Offset(-60, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });

    testWidgets('that moves the zoomed picture does not close it', (
      tester,
    ) async {
      await open(tester);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(_image),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();
      final gesture = await tester.startGesture(
        tester.getRect(_image).bottomCenter + const Offset(0, 40),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 8));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });

    testWidgets('that turns into a drag does not close it', (tester) async {
      await open(tester);
      await tester.dragFrom(
        tester.getRect(_image).centerRight + const Offset(40, 0),
        const Offset(-60, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_viewer, findsOneWidget);
    });
  });
}

final _viewer = find.byKey(const Key('attachment_viewer'));
final _image = find.byKey(const Key('viewer_image'));

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// A picture whose file is already here, as after decrypting it.
class _Picture extends Event {
  _Picture(String id, this.bytes, Room room)
    : super(
        eventId: id,
        senderId: '@lena:x',
        type: EventTypes.Message,
        content: {
          'msgtype': 'm.image',
          'body': 'a.png',
          'url': 'mxc://x/picture',
        },
        originServerTs: DateTime(2026, 12, 27),
        room: room,
      );

  final Uint8List bytes;

  @override
  Future<Uri?> getAttachmentUri({
    bool getThumbnail = false,
    bool useThumbnailMxcUrl = false,
    double width = 800.0,
    double height = 800.0,
    ThumbnailMethod method = ThumbnailMethod.scale,
    int minNoThumbSize = 0,
    bool animated = false,
    bool skipScanner = false,
  }) async => null;

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    bool skipScanner = false,
    void Function(int)? onDownloadProgress,
  }) async => MatrixFile(bytes: bytes, name: 'a.png');
}
