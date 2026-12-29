// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/noise_filter.dart';
import 'package:integration_test/integration_test.dart';

// The strong noise suppression is RNNoise, compiled into the patched
// flutter_webrtc and hung into WebRTC's audio processing; see
// `third_party/flutter_webrtc/common/cpp/src/flutter_noise_filter.cc`.
//
// What it does to a voice needs a microphone. What is checked here is that
// the real app has it and that WebRTC took it: the switch arrives and stays.

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the noise filter is in the app and switches', (tester) async {
    expect((await NoiseFilter.state())?.enabled, isFalse);

    const call = 'this test';
    await NoiseFilter.open(call, MicSuppression.filter);
    expect((await NoiseFilter.state())?.enabled, isTrue);

    // Given back: it is one for the whole process.
    await NoiseFilter.close(call);
    final after = await NoiseFilter.state();
    expect(after?.enabled, isFalse);
    // No microphone was opened, so nothing went through it.
    expect(after?.filtered, 0);
  });
}
