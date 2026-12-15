// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/bounded_image.dart';

/// A grey PNG of [width] × [height]: tiny on disk, huge once decoded.
Uint8List _png(int width, int height) {
  final raw = BytesBuilder(copy: false);
  final row = Uint8List(width + 1); // filter byte 0, then grey pixels
  final compressed = BytesBuilder(copy: false);
  final sink = ZLibEncoder().startChunkedConversion(
    ByteConversionSink.withCallback(compressed.add),
  );
  for (var y = 0; y < height; y++) {
    sink.add(row);
  }
  sink.close();
  raw.add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    raw
      ..add(_u32(data.length))
      ..add(body)
      ..add(_u32(_crc(body)));
  }

  chunk('IHDR', [..._u32(width), ..._u32(height), 8, 0, 0, 0, 0]);
  chunk('IDAT', compressed.takeBytes());
  chunk('IEND', const []);
  return raw.takeBytes();
}

List<int> _u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];

int _crc(List<int> bytes) {
  var c = 0xffffffff;
  for (final b in bytes) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = c & 1 != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xffffffff;
}

Future<ui.Image> _load(ImageProvider provider) {
  final completer = Completer<ui.Image>();
  provider
      .resolve(ImageConfiguration.empty)
      .addListener(
        ImageStreamListener(
          (info, _) => completer.complete(info.image),
          onError: (error, _) => completer.completeError(error),
        ),
      );
  return completer.future;
}

void main() {
  test('sizes past the pixel limit are refused before decoding', () {
    expect(
      () => boundedTargetSize(16000, 16000),
      throwsA(isA<ImageTooLarge>()),
    );
    expect(() => boundedTargetSize(0, 10), throwsA(isA<ImageTooLarge>()));
  });

  test('large images are decoded at the edge limit, keeping proportions', () {
    final wide = boundedTargetSize(8000, 2000);
    expect((wide.width, wide.height), (kMaxImageEdge, null));
    final tall = boundedTargetSize(2000, 8000);
    expect((tall.width, tall.height), (null, kMaxImageEdge));
    final small = boundedTargetSize(800, 600);
    expect((small.width, small.height), (null, null));
    final asked = boundedTargetSize(
      800,
      600,
      requested: const ui.TargetImageSize(width: 200),
    );
    expect(asked.width, 200);
  });

  testWidgets('an image bomb fails instead of taking the memory', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bomb = _png(9000, 9000); // 81 megapixels
      expect(bomb.length, lessThan(200 * 1024));
      await expectLater(
        _load(BoundedImage(MemoryImage(bomb))),
        throwsA(isA<ImageTooLarge>()),
      );
    });
  });

  testWidgets('a wide image arrives scaled to the edge limit', (tester) async {
    await tester.runAsync(() async {
      final image = await _load(BoundedImage(MemoryImage(_png(6000, 300))));
      expect(image.width, kMaxImageEdge);
      expect(image.height, closeTo(300 * kMaxImageEdge / 6000, 1));
    });
  });
}
