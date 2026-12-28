// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';

// Windows' own echo canceller records at 16 kHz only, and WebRTC prefers it to
// its own. The patched flutter_webrtc refuses it while WebRTC starts; see
// `third_party/flutter_webrtc/windows/system_echo_canceller_block.h`.
//
// Whether a microphone then really records at 48 kHz needs a microphone. What
// is checked here is the step everything hangs on: that WebRTC, in the real
// app, asked for the system's canceller and was refused.

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WebRTC does not get the 16 kHz echo canceller of Windows', (
    tester,
  ) async {
    final refusals = await rtc.WebRTC.invokeMethod<int, void>(
      'hardlineSystemEchoCancellerRefusals',
    );
    expect(refusals, greaterThan(0));
  });
}
