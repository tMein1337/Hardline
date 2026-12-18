// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Video for the call overlay.
///
/// The overlay is a second Flutter engine and cannot draw a video widget of
/// the app's. Instead the app's flutter_webrtc creates a renderer whose
/// texture lives on the *overlay's* engine (a Hardline patch, see
/// `third_party/README.md`), and the overlay draws it with a plain `Texture`
/// widget. The frames go from the decoder to the overlay's raster thread
/// without passing through either isolate.
///
/// This file is the app's half: opening, pointing and closing such a renderer.
/// The overlay only ever learns the texture id and the frame size.
library;

import 'dart:async';
import 'dart:ui' show PlatformDispatcher, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show WebRTC;
import 'package:livekit_client/livekit_client.dart' as lk;

/// What a renderer last reported about its frames.
@immutable
class OverlayVideoFrame {
  const OverlayVideoFrame({this.width = 0, this.height = 0, this.rotation = 0});

  /// Zero until the first frame.
  final int width;
  final int height;

  /// Degrees clockwise, 0, 90, 180 or 270.
  final int rotation;

  @override
  bool operator ==(Object other) =>
      other is OverlayVideoFrame &&
      width == other.width &&
      height == other.height &&
      rotation == other.rotation;

  @override
  int get hashCode => Object.hash(width, height, rotation);
}

/// One video track, drawn into a texture of the overlay engine.
abstract class OverlayVideoRenderer {
  /// The texture id, valid on the overlay engine only.
  int get textureId;

  /// Changes when the frame size or rotation does.
  ValueListenable<OverlayVideoFrame> get frame;

  /// Whether this renderer still draws [track] as it is now.
  ///
  /// False once LiveKit has swapped what is behind a feed: a new track object
  /// after a resubscription, or a new media track in the same object after a
  /// camera switch. The renderer would go on drawing the dead one.
  bool shows(lk.VideoTrack track);

  /// Tells the sender how large the overlay draws this, in logical pixels,
  /// so adaptive stream sends a layer to fit rather than pausing the track.
  void setDrawnSize(Size logical);

  /// Releases the texture. Safe to call twice.
  Future<void> dispose();
}

/// Opens a renderer for [track], or null when the overlay engine cannot take
/// one (it is not running, or this platform has no overlay).
typedef OverlayVideoOpener =
    Future<OverlayVideoRenderer?> Function(lk.VideoTrack track);

/// The real opener, over flutter_webrtc's method channel.
Future<OverlayVideoRenderer?> openOverlayVideo(lk.VideoTrack track) async {
  final int textureId;
  try {
    final response = await WebRTC.invokeMethod<Map<Object?, Object?>, Object>(
      'hardlineOverlayRendererCreate',
      <String, Object?>{},
    );
    final id = response?['textureId'];
    if (id is! int) return null;
    textureId = id;
  } catch (error) {
    // Anything, not only a PlatformException: a build without the patched
    // plugin throws MissingPluginException, and the overlay has to carry on
    // with avatars rather than stop updating.
    debugPrint('[overlay] no video renderer: $error');
    return null;
  }

  final renderer = _WebRtcOverlayVideoRenderer(textureId, track);
  try {
    final stream = track.mediaStream;
    await WebRTC.invokeMethod<void, Object>(
      'hardlineOverlayRendererSetSrcObject',
      <String, Object?>{
        'textureId': textureId,
        'streamId': stream.id,
        'ownerTag': stream.ownerTag,
        'trackId': track.mediaStreamTrack.id,
      },
    );
  } catch (error) {
    debugPrint('[overlay] video renderer not attached: $error');
    await renderer.dispose();
    return null;
  }
  return renderer;
}

class _WebRtcOverlayVideoRenderer implements OverlayVideoRenderer {
  _WebRtcOverlayVideoRenderer(this.textureId, this._track)
    : _mediaTrackId = _track.mediaStreamTrack.id {
    _events = EventChannel(
      'FlutterWebRTC/OverlayTexture$textureId',
    ).receiveBroadcastStream().listen(_onEvent, onError: (Object _) {});
  }

  @override
  final int textureId;

  final lk.VideoTrack _track;
  final String? _mediaTrackId;
  late final StreamSubscription<dynamic> _events;
  final _frame = ValueNotifier(const OverlayVideoFrame());
  bool _disposed = false;

  @override
  ValueListenable<OverlayVideoFrame> get frame => _frame;

  void _onEvent(dynamic event) {
    if (_disposed || event is! Map) return;
    final current = _frame.value;
    switch (event['event']) {
      case 'didTextureChangeVideoSize':
        final width = event['width'];
        final height = event['height'];
        if (width is num && height is num) {
          _frame.value = OverlayVideoFrame(
            width: width.toInt(),
            height: height.toInt(),
            rotation: current.rotation,
          );
        }
      case 'didTextureChangeRotation':
        final rotation = event['rotation'];
        if (rotation is num) {
          _frame.value = OverlayVideoFrame(
            width: current.width,
            height: current.height,
            rotation: rotation.toInt(),
          );
        }
    }
  }

  @override
  bool shows(lk.VideoTrack track) =>
      identical(track, _track) && track.mediaStreamTrack.id == _mediaTrackId;

  @override
  void setDrawnSize(Size logical) {
    if (_disposed) return;
    // The overlay's own pixel ratio is not known here; the app window's is the
    // best guess, and is the same on a single monitor.
    final views = PlatformDispatcher.instance.views;
    final ratio = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    _track.setExternalView(this, logical * ratio);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _track.setExternalView(this, null);
    await _events.cancel();
    _frame.dispose();
    try {
      await WebRTC.invokeMethod<void, Object>(
        'hardlineOverlayRendererDispose',
        <String, Object?>{'textureId': textureId},
      );
    } catch (error) {
      debugPrint('[overlay] video renderer dispose: $error');
    }
  }
}
