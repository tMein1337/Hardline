// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/backgrounds/chat_background.dart';
import 'package:hardline/features/phone/still_backdrop.dart';

void main() {
  final shot = GlobalKey();

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: RepaintBoundary(key: shot, child: child),
    ),
  );

  Future<List<int>> pixels(WidgetTester tester) async {
    final boundary =
        shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(
        pixelRatio: tester.view.devicePixelRatio,
      );
      return image.toByteData(format: ui.ImageByteFormat.rawRgba);
    });
    return bytes!.buffer.asUint8List();
  }

  const base = Color(0xFF123456);

  for (final (kind, size, ratio) in [
    (ChatBackdrop.aurora, const Size(800, 600), 1.0),
    (ChatBackdrop.dots, const Size(800, 600), 1.0),
    // Many Android phones are not a whole number of logical pixels wide.
    (ChatBackdrop.aurora, const Size(1080, 2340), 2.625),
    (ChatBackdrop.dots, const Size(1080, 2340), 2.625),
  ]) {
    testWidgets('looks as the ${kind.name} background it stands for, also '
        'after a change, at a pixel ratio of $ratio', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      // Another one first: the picture must not outlive its background.
      await pump(
        tester,
        const StillBackdrop(
          background: ChatBackground(kind: ChatBackdrop.ember),
          base: base,
          light: false,
        ),
      );
      final background = ChatBackground(kind: kind, dim: 0.2);
      await pump(
        tester,
        StillBackdrop(background: background, base: base, light: false),
      );
      final still = await pixels(tester);
      await pump(
        tester,
        ChatBackdropView(background: background, base: base, light: false),
      );
      final live = await pixels(tester);

      var most = 0;
      for (var i = 0; i < live.length; i++) {
        final off = (live[i] - still[i]).abs();
        if (off > most) most = off;
      }
      // Out of 255: scaling the picture up rounds a little.
      expect(most, lessThanOrEqualTo(5));
    });
  }

  testWidgets('a new size is drawn directly, then kept again', (tester) async {
    addTearDown(tester.view.reset);
    await pump(
      tester,
      const StillBackdrop(
        background: ChatBackground(kind: ChatBackdrop.aurora),
        base: base,
        light: false,
      ),
    );
    SnapshotController controller() =>
        tester.widget<SnapshotWidget>(find.byType(SnapshotWidget)).controller;
    expect(controller().allowSnapshotting, isTrue);
    tester.view.physicalSize = const Size(900, 700);
    await tester.pump();
    expect(controller().allowSnapshotting, isFalse);
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller().allowSnapshotting, isTrue);
  });
}
