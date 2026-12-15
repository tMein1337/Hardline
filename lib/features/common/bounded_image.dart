// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Images from other people, decoded with a ceiling.
///
/// An image file says how large it is only once it is decoded, and a small
/// file can claim a huge size: a 16,000 × 16,000 PNG of one colour is under a
/// megabyte and takes a gigabyte to decode. In an encrypted room the
/// thumbnail comes from the sender, not the server, so nothing has shrunk it
/// on the way. A handful of such images would take the app down every time
/// the room is opened.
///
/// [BoundedImage] reads the dimensions from the file header first, refuses
/// anything above [kMaxImagePixels], and decodes the rest at no more than
/// [kMaxImageEdge] pixels on the longer side.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// The largest image, in pixels, that is decoded at all. 50 megapixels covers
/// photos from any phone camera's default setting.
const kMaxImagePixels = 50 * 1000 * 1000;

/// The longest side an image is decoded at. Enough for a full-screen image on
/// a 4K display; anything larger is scaled down while decoding.
const kMaxImageEdge = 4096;

/// The image claims more pixels than [kMaxImagePixels].
class ImageTooLarge implements Exception {
  const ImageTooLarge(this.width, this.height);

  final int width;
  final int height;

  @override
  String toString() => 'Image too large to show ($width × $height)';
}

/// The size [width] × [height] is decoded at, or [ImageTooLarge].
///
/// [requested] is what the widget asked for, if anything; the result never
/// exceeds it or [maxEdge].
@visibleForTesting
ui.TargetImageSize boundedTargetSize(
  int width,
  int height, {
  ui.TargetImageSize? requested,
  int maxPixels = kMaxImagePixels,
  int maxEdge = kMaxImageEdge,
}) {
  if (width <= 0 || height <= 0 || width * height > maxPixels) {
    throw ImageTooLarge(width, height);
  }
  final wanted = requested ?? const ui.TargetImageSize();
  if (wanted.width != null || wanted.height != null) {
    final w = wanted.width;
    final h = wanted.height;
    if ((w == null || w <= maxEdge) && (h == null || h <= maxEdge)) {
      return wanted;
    }
  }
  if (width <= maxEdge && height <= maxEdge) return wanted;
  // Only one side is given, so the decoder keeps the aspect ratio.
  return width >= height
      ? ui.TargetImageSize(width: maxEdge)
      : ui.TargetImageSize(height: maxEdge);
}

/// [inner], decoded within [kMaxImagePixels] and [kMaxImageEdge].
@immutable
class BoundedImage extends ImageProvider<BoundedImageKey> {
  const BoundedImage(this.inner);

  final ImageProvider<Object> inner;

  @override
  Future<BoundedImageKey> obtainKey(ImageConfiguration configuration) {
    final completer = Completer<BoundedImageKey>();
    // Stay synchronous when the inner provider is, as ResizeImage does, so a
    // cached image shows in the same frame.
    BoundedImageKey? sync;
    inner.obtainKey(configuration).then((key) {
      final bounded = BoundedImageKey._(key);
      if (completer.isCompleted) return;
      sync = bounded;
      completer.complete(bounded);
    }, onError: completer.completeError);
    if (sync != null) return SynchronousFuture<BoundedImageKey>(sync!);
    return completer.future;
  }

  @override
  ImageStreamCompleter loadImage(
    BoundedImageKey key,
    ImageDecoderCallback decode,
  ) {
    Future<ui.Codec> bounded(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) => decode(
      buffer,
      getTargetSize: (width, height) => boundedTargetSize(
        width,
        height,
        requested: getTargetSize?.call(width, height),
      ),
    );
    // ignore: invalid_use_of_protected_member
    return inner.loadImage(key._inner, bounded);
  }

  @override
  bool operator ==(Object other) =>
      other is BoundedImage && other.inner == inner;

  @override
  int get hashCode => Object.hash(BoundedImage, inner);
}

/// The cache key of a [BoundedImage]: its inner key, kept apart from the same
/// image loaded without bounds.
@immutable
class BoundedImageKey {
  const BoundedImageKey._(this._inner);

  final Object _inner;

  @override
  bool operator ==(Object other) =>
      other is BoundedImageKey && other._inner == _inner;

  @override
  int get hashCode => Object.hash(BoundedImageKey, _inner);
}
