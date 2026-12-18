// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:matrix/matrix.dart';

import '../../../core/matrix/media_limit.dart';
import '../../common/bounded_image.dart';
import 'attachment_clipboard_source.dart';

/// Above this, an image is not downloaded for the clipboard.
///
/// The ceiling the viewers apply before decrypting into memory.
const _maxCopyBytes = 60 * 1024 * 1024;

/// Thrown when the platform offers no clipboard to write an image to.
class ClipboardUnavailable implements Exception {
  const ClipboardUnavailable();

  @override
  String toString() => 'no clipboard';
}

/// Puts the full-size picture of [event] on the clipboard, as PNG.
///
/// Encrypted and unencrypted attachments alike: the bytes come from the same
/// download (and the SDK's file cache) that saving uses.
Future<void> copyImageToClipboard(Event event) async {
  final file = await downloadAttachment(event, atMost: _maxCopyBytes);
  final png = await imageAsPng(
    file.bytes,
    mimeType: event.infoMap.tryGet<String>('mimetype') ?? file.mimeType,
  );
  if (!await writeClipboardImage(png)) throw const ClipboardUnavailable();
}

/// [bytes] as PNG, re-encoded unless they already are.
///
/// PNG is the one image format every desktop clipboard carries: Windows
/// derives the bitmap that Paint and Office paste from it, and Linux and
/// macOS paste it as is. A JPEG, GIF or WebP from a chat is decoded and
/// re-encoded; an animated one keeps its first frame.
///
/// Decoded within the same bounds as the viewers ([boundedTargetSize]): the
/// file is the sender's, and a small one can claim a size that takes
/// gigabytes to decode. An ordinary photo is copied at full size; one above
/// [kMaxImageEdge] is scaled down to it, one above [kMaxImagePixels] is
/// refused.
Future<Uint8List> imageAsPng(Uint8List bytes, {String? mimeType}) async {
  if (_isPng(bytes)) return bytes;

  // The engine disposes of the buffer.
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: boundedTargetSize,
  );
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw FormatException('Could not encode ${mimeType ?? 'the image'}');
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// The eight bytes every PNG starts with. Checked rather than trusting the
/// mimetype, which the sender wrote.
bool _isPng(Uint8List bytes) {
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (bytes.length < signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  return true;
}
