// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/call_view_prefs.dart';
import 'package:hardline/features/voice/livekit_call_controller.dart';
import 'package:hardline/features/voice/stream_bandwidth.dart';

void main() {
  const share60 = [
    (height: 1080, kbps: 8000),
    (height: 360, kbps: 1000),
    (height: 720, kbps: 4000),
  ];

  test('the limits pick a layer and drop frames in halves', () {
    int? kbps(ReceiveLimit limit, ReceiveFps fps) =>
        expectedKbps(share60, limit, fps);
    expect(kbps(ReceiveLimit.none, ReceiveFps.none), 8000);
    expect(kbps(ReceiveLimit.p720, ReceiveFps.none), 4000);
    expect(kbps(ReceiveLimit.p360, ReceiveFps.none), 1000);
    expect(kbps(ReceiveLimit.none, ReceiveFps.fps30), 4800);
    expect(kbps(ReceiveLimit.none, ReceiveFps.fps15), 3200);
  });

  test('a layer a little under the limit still counts, by its height', () {
    // A maximised window of 1920x1040.
    const window = [
      (height: 346, kbps: 700),
      (height: 693, kbps: 2500),
      (height: 1040, kbps: 5000),
    ];
    int? kbps(ReceiveLimit limit) =>
        expectedKbps(window, limit, ReceiveFps.none);
    expect(kbps(ReceiveLimit.p1080), 5000);
    expect(kbps(ReceiveLimit.p720), 2500);
    expect(kbps(ReceiveLimit.p360), 700);
  });

  test('a frame rate limit can be lifted again', () {
    expect(fpsToRequest(ReceiveFps.none, requested: 0), isNull);
    expect(fpsToRequest(ReceiveFps.fps15, requested: 0), 15);
    expect(fpsToRequest(ReceiveFps.fps15, requested: 15), isNull);
    // The server ignores 0.
    expect(fpsToRequest(ReceiveFps.none, requested: 15), 1000);
    expect(fpsToRequest(ReceiveFps.none, requested: 1000), isNull);
  });

  test('a limit above what is sent changes nothing', () {
    const small = [(height: 360, kbps: 700)];
    expect(expectedKbps(small, ReceiveLimit.p1080, ReceiveFps.fps30), 700);
  });

  test('a sender that says nothing gives no figure', () {
    expect(expectedKbps(const [], ReceiveLimit.none, ReceiveFps.none), isNull);
    expect(
      expectedKbps(
        const [(height: 360, kbps: 0)],
        ReceiveLimit.none,
        ReceiveFps.none,
      ),
      isNull,
    );
  });

  test('the settings count the most demanding share, and every layer', () {
    expect(expectedKbpsOfAny(ReceiveLimit.none, ReceiveFps.none), 8000);
    expect(expectedKbpsOfAny(ReceiveLimit.p720, ReceiveFps.fps30), 2500);
    expect(uploadKbps(ScreenShareFps.fps30, layers: true), 8200);
    expect(uploadKbps(ScreenShareFps.fps30, layers: false), 5000);
    expect(formatMbps(8200), '8.2');
    expect(formatMbps(5000), '5');
  });

  test('a share is captured and sent at the chosen frame rate', () {
    for (final fps in ScreenShareFps.values) {
      final capture = screenCaptureOptions(fps, sourceId: 'x');
      expect(capture.maxFrameRate, fps.value);
      expect(capture.params.encoding!.maxFramerate, fps.value);

      final publish = screenPublishOptions(fps, layers: true);
      expect(publish.simulcast, isTrue);
      expect(publish.screenShareEncoding!.maxFramerate, fps.value);
      expect(
        publish.screenShareSimulcastLayers.map((l) => l.encoding!.maxFramerate),
        everyElement(fps.value),
      );
    }
    expect(
      screenPublishOptions(ScreenShareFps.fps15, layers: false).simulcast,
      isFalse,
    );
  });
}
