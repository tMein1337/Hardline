// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/direct_calls/direct_calls.dart';

void main() {
  // What the SDK asks for (`UserMediaConstraints`).
  const asked = <String, dynamic>{
    'audio': {
      'echoCancellation': true,
      'noiseSuppression': true,
      'autoGainControl': false,
    },
    'video': false,
  };

  test('nothing chosen: as the SDK asked', () {
    expect(
      directCallConstraints(
        asked,
        microphone: null,
        strongNoiseSuppression: false,
      ),
      same(asked),
    );
  });

  test('the chosen microphone is asked for', () {
    expect(
      directCallConstraints(
        asked,
        microphone: 'mic-1',
        strongNoiseSuppression: false,
        web: false,
      )['audio'],
      {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': false,
        'optional': [
          {'sourceId': 'mic-1'},
        ],
      },
    );
    expect(
      (directCallConstraints(
            asked,
            microphone: 'mic-1',
            strongNoiseSuppression: false,
            web: true,
          )['audio']
          as Map)['deviceId'],
      {'ideal': 'mic-1'},
    );
  });

  test('the noise filter takes the place of the suppressor of WebRTC', () {
    final constraints = directCallConstraints(
      asked,
      microphone: null,
      strongNoiseSuppression: true,
      web: false,
    );
    expect(constraints['audio'], {
      'echoCancellation': true,
      'noiseSuppression': false,
      'autoGainControl': false,
    });
    expect(constraints['video'], isFalse);
  });

  test('a request without a microphone is left alone', () {
    const camera = <String, dynamic>{'audio': false, 'video': true};
    expect(wantsMicrophone(camera), isFalse);
    expect(wantsMicrophone(asked), isTrue);
    expect(
      directCallConstraints(
        camera,
        microphone: 'mic-1',
        strongNoiseSuppression: true,
      ),
      same(camera),
    );
  });
}
