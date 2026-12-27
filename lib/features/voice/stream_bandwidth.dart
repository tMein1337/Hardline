// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// How much bandwidth a stream can take, for the limits in the call.
library;

import 'dart:math';

import 'call_view_prefs.dart';

/// One quality a stream is sent in, with the most it takes in kbit/s.
typedef StreamLayer = ({int height, int kbps});

/// The most a screen share is sent with at 360p, 720p and its own size, in
/// kbit/s. More frames need more bits for the same sharpness, but not in
/// proportion: neighbouring frames are more alike.
({int p360, int p720, int full}) screenShareKbps(ScreenShareFps fps) =>
    switch (fps) {
      ScreenShareFps.fps15 => (p360: 400, p720: 1500, full: 2500),
      ScreenShareFps.fps30 => (p360: 700, p720: 2500, full: 5000),
      ScreenShareFps.fps60 => (p360: 1000, p720: 4000, full: 8000),
    };

/// The most a stream in [layers] takes under these limits, in kbit/s. Null
/// when the sender did not say what its layers take.
int? expectedKbps(
  List<StreamLayer> layers,
  ReceiveLimit limit,
  ReceiveFps fps,
) {
  if (layers.isEmpty) return null;
  final sorted = [...layers]..sort((a, b) => a.height.compareTo(b.height));
  // As the server chooses: the smallest layer that is high enough, give or
  // take a tenth, and the largest when none is. It compares heights only, in
  // portrait too.
  final wanted = _lines(limit);
  final layer = wanted == null
      ? sorted.last
      : sorted.firstWhere(
          (l) => l.height >= (wanted * 0.9).floor(),
          orElse: () => sorted.last,
        );
  if (layer.kbps <= 0) return null;
  return (layer.kbps * _share(_sentFps(sorted.last.kbps), fps.value)).round();
}

/// The most any stream sent by Hardline takes under these limits, in kbit/s.
/// A share sent in one quality only is not counted: no limit applies to it.
int expectedKbpsOfAny(ReceiveLimit limit, ReceiveFps fps) => ScreenShareFps
    .values
    .map((sent) => expectedKbps(_layersOf(sent), limit, fps)!)
    .reduce(max);

/// The frame rate to ask the server for, or null when there is nothing to
/// change; [requested] is what was asked for last, 0 for never.
///
/// The server ignores 0, so a limit it once got is only lifted by one that no
/// stream reaches.
int? fpsToRequest(ReceiveFps fps, {required int requested}) {
  final wanted = fps.value ?? (requested == 0 ? 0 : 1000);
  return wanted == requested ? null : wanted;
}

/// The most my own screen share takes, in kbit/s: every quality it is sent
/// in, as when somebody receives each.
int uploadKbps(ScreenShareFps fps, {required bool layers}) {
  final kbps = screenShareKbps(fps);
  return layers ? kbps.full + kbps.p720 + kbps.p360 : kbps.full;
}

/// `2.5` or `13`, in Mbit/s.
String formatMbps(num kbps) {
  final text = (kbps / 1000).toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

List<StreamLayer> _layersOf(ScreenShareFps fps) {
  final kbps = screenShareKbps(fps);
  return [
    (height: 360, kbps: kbps.p360),
    (height: 720, kbps: kbps.p720),
    (height: 1080, kbps: kbps.full),
  ];
}

int? _lines(ReceiveLimit limit) => switch (limit) {
  ReceiveLimit.none => null,
  ReceiveLimit.p1080 => 1080,
  ReceiveLimit.p720 => 720,
  ReceiveLimit.p360 => 360,
};

/// Nobody announces a frame rate. Hardline's own shares give it away by what
/// their full size takes; cameras and other apps send 30 as a rule.
int _sentFps(int fullKbps) => ScreenShareFps.values
    .firstWhere(
      (fps) => screenShareKbps(fps).full == fullKbps,
      orElse: () => ScreenShareFps.fps30,
    )
    .value;

/// What is left of a stream's bits at [limit] frames a second. Frames are
/// dropped in halves (VP8's temporal layers), and the ones that stay are the
/// ones the others build on, so half the frames keep more than half the bits:
/// WebRTC gives them 60%, and a quarter of them 40%.
double _share(int sent, int? limit) {
  if (limit == null || limit >= sent) return 1;
  return limit * 2 >= sent ? 0.6 : 0.4;
}
