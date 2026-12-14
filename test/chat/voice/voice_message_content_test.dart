// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/voice_messages/ogg_opus_info.dart';
import 'package:hardline/features/chat/voice_messages/voice_message_content.dart';

import 'ogg_fixture.dart';

/// What Element sends for a voice message.
const _element = <String, Object?>{
  'msgtype': 'm.audio',
  'body': 'Voice message',
  'filename': 'Voice message.ogg',
  'url': 'mxc://example.org/abc',
  'info': {'mimetype': 'audio/ogg', 'size': 6400, 'duration': 4200},
  'org.matrix.msc1767.audio': {
    'duration': 4250,
    'waveform': [0, 512, 1024, 2048, -5],
  },
  'org.matrix.msc3245.voice': <String, Object?>{},
};

void main() {
  group('reading a voice message', () {
    test('recognises the MSC3245 marker', () {
      expect(isVoiceMessageContent(_element), isTrue);
      expect(
        isVoiceMessageContent(
          {..._element}..remove('org.matrix.msc3245.voice'),
        ),
        isFalse,
      );
      expect(
        isVoiceMessageContent({..._element, 'msgtype': 'm.file'}),
        isFalse,
      );
    });

    test('plays Ogg/Opus and nothing else', () {
      expect(isPlayableVoiceContent(_element), isTrue);
      expect(
        isPlayableVoiceContent({
          'msgtype': 'm.audio',
          'body': 'song.mp3',
          'info': {'mimetype': 'audio/mpeg'},
        }),
        isFalse,
      );
      expect(
        isPlayableVoiceContent({
          'msgtype': 'm.audio',
          'body': 'memo.opus',
          'info': <String, Object?>{},
        }),
        isTrue,
      );
      expect(
        isPlayableVoiceContent({
          'msgtype': 'm.audio',
          'body': 'x',
          'info': {'mimetype': 'audio/ogg; codecs=opus'},
        }),
        isTrue,
      );
    });

    test('prefers the MSC1767 duration over info.duration', () {
      expect(voiceDurationOf(_element), const Duration(milliseconds: 4250));
      expect(
        voiceDurationOf({..._element}..remove('org.matrix.msc1767.audio')),
        const Duration(milliseconds: 4200),
      );
      expect(voiceDurationOf(const {'msgtype': 'm.audio'}), isNull);
    });

    test('scales the waveform to 0..1 and clamps what is out of range', () {
      expect(voiceWaveformOf(_element), [0, 0.5, 1, 1, 0]);
      expect(voiceWaveformOf(const {'msgtype': 'm.audio'}), isNull);
    });
  });

  group('resampleWaveform', () {
    test('keeps the peak of each slice', () {
      expect(resampleWaveform([0.1, 0.9, 0.2, 0.3], 2), [0.9, 0.3]);
    });

    test('repeats samples when there are fewer than bars', () {
      expect(resampleWaveform([0.2, 0.8], 4), [0.2, 0.2, 0.8, 0.8]);
    });

    test('draws a flat line without a waveform', () {
      expect(resampleWaveform(null, 3), [0.15, 0.15, 0.15]);
    });
  });

  group('sending', () {
    test('normalises the recorder waveform to the loudest sample', () {
      expect(waveformForWire([0, 64, 128]), [0, 512, 1024]);
      expect(waveformForWire([0, 0]), [0, 0]);
      expect(waveformForWire(const []), isEmpty);
    });

    test('marks the content the way Element reads it', () {
      final content = voiceMessageContent(
        duration: const Duration(milliseconds: 1500),
        waveform: const [1, 2],
      );
      expect(content['org.matrix.msc3245.voice'], isEmpty);
      expect(content['org.matrix.msc1767.audio'], {
        'duration': 1500,
        'waveform': [1, 2],
      });
    });
  });

  test('formats durations as m:ss', () {
    expect(formatVoiceDuration(const Duration(seconds: 7)), '0:07');
    expect(formatVoiceDuration(const Duration(seconds: 83)), '1:23');
    expect(
      formatVoiceDuration(const Duration(minutes: 12, seconds: 5)),
      '12:05',
    );
  });

  group('oggOpusDuration', () {
    test('is the last granule minus the pre-skip, at 48 kHz', () {
      final bytes = oggOpusFixture(granule: 48000 * 3 + 312);
      expect(oggOpusDuration(bytes), const Duration(seconds: 3));
    });

    test('refuses what is not Ogg/Opus', () {
      expect(oggOpusDuration(Uint8List.fromList('RIFF....'.codeUnits)), isNull);
      expect(oggOpusDuration(Uint8List(0)), isNull);
    });

    test('has no length without an audio page', () {
      final bytes = oggOpusFixture(granule: 48000);
      // Cut after the two header pages.
      final headersOnly = bytes.sublist(0, bytes.length - (27 + 1 + 40));
      expect(oggOpusDuration(headersOnly), isNull);
    });
  });
}
