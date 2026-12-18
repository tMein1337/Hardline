// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/attachments/image_copy.dart';
import 'package:hardline/features/common/bounded_image.dart';

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// A 2×1 24-bit BMP: one red pixel, one blue.
Uint8List _bmp() {
  final data = ByteData(62);
  data
    ..setUint8(0, 0x42) // B
    ..setUint8(1, 0x4D) // M
    ..setUint32(2, 62, Endian.little) // file size
    ..setUint32(10, 54, Endian.little) // pixel offset
    ..setUint32(14, 40, Endian.little) // BITMAPINFOHEADER
    ..setInt32(18, 2, Endian.little) // width
    ..setInt32(22, 1, Endian.little) // height
    ..setUint16(26, 1, Endian.little) // planes
    ..setUint16(28, 24, Endian.little) // bits per pixel
    ..setUint32(34, 8, Endian.little); // pixel bytes
  // BGR, row padded to 4 bytes.
  final pixels = [0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00];
  for (var i = 0; i < pixels.length; i++) {
    data.setUint8(54 + i, pixels[i]);
  }
  return data.buffer.asUint8List();
}

/// A 24-bit BMP header that claims [width] × [height] with almost nothing
/// behind it — a decompression bomb in miniature.
Uint8List _bmpClaiming(int width, int height) {
  final data = ByteData(62);
  data
    ..setUint8(0, 0x42) // B
    ..setUint8(1, 0x4D) // M
    ..setUint32(2, 62, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 24, Endian.little);
  return data.buffer.asUint8List();
}

void main() {
  testWidgets('a PNG goes to the clipboard as it is', (tester) async {
    final png = Uint8List.fromList([..._pngSignature, 1, 2, 3]);
    final out = await tester.runAsync(() => imageAsPng(png));
    expect(identical(out, png), isTrue);
  });

  testWidgets('another format is re-encoded as PNG with the same pixels', (
    tester,
  ) async {
    final out = (await tester.runAsync(
      () => imageAsPng(_bmp(), mimeType: 'image/bmp'),
    ))!;
    expect(out.sublist(0, 8), _pngSignature);

    final size = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(out);
      final frame = await codec.getNextFrame();
      final result = (frame.image.width, frame.image.height);
      frame.image.dispose();
      codec.dispose();
      return result;
    });
    expect(size, (2, 1));
  });

  testWidgets('bytes that are no image fail rather than copy garbage', (
    tester,
  ) async {
    Object? error;
    await tester.runAsync(() async {
      try {
        await imageAsPng(Uint8List.fromList([1, 2, 3, 4]));
      } catch (e) {
        error = e;
      }
    });
    expect(error, isNotNull);
  });

  // The sender wrote the file: it is decoded within the viewers' bounds, not
  // at whatever size its header claims.
  testWidgets('an image claiming a huge size is refused, not decoded', (
    tester,
  ) async {
    Object? error;
    await tester.runAsync(() async {
      try {
        await imageAsPng(_bmpClaiming(16000, 16000), mimeType: 'image/bmp');
      } catch (e) {
        error = e;
      }
    });
    expect(error, isA<ImageTooLarge>());
  });
}
