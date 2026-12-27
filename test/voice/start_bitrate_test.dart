// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/src/core/transport.dart';

void main() {
  // ignore: invalid_use_of_internal_member
  int? start(int kbps, {required bool screen}) => computeTrackStartBitrate(
    TrackBitrateInfo(
      cid: 'a',
      transceiver: null,
      codec: 'VP8',
      maxbr: kbps,
      isScreenShare: screen,
    ),
  );

  test('a screen share does not start above what a slow line carries', () {
    expect(start(13000, screen: true), 2500);
    expect(start(2000, screen: true), 1800);
    expect(start(13000, screen: false), 1000);
  });
}
