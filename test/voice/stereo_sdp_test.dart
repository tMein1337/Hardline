// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// The SDP rewriting behind stereo screen share audio, a Hardline patch to
// livekit_client (third_party/README.md). Tested from here because the
// copy's own tests are not carried.
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:livekit_client/src/support/stereo_sdp.dart';

import 'package:hardline/features/voice/livekit_call_controller.dart';

/// Trimmed from a real publisher offer: a microphone, a screen share's audio
/// and a video section, as libwebrtc writes them.
const _offer =
    'v=0\r\n'
    'o=- 1 2 IN IP4 127.0.0.1\r\n'
    's=-\r\n'
    't=0 0\r\n'
    'a=group:BUNDLE 0 1 2\r\n'
    'm=audio 9 UDP/TLS/RTP/SAVPF 111 63\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=mid:0\r\n'
    'a=sendonly\r\n'
    'a=msid:stream-mic mic-track\r\n'
    'a=rtpmap:111 opus/48000/2\r\n'
    'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
    'a=rtpmap:63 red/48000/2\r\n'
    'a=fmtp:63 111/111\r\n'
    'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=mid:1\r\n'
    'a=sendonly\r\n'
    'a=msid:stream-screen screen-audio-track\r\n'
    'a=rtpmap:111 opus/48000/2\r\n'
    'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=mid:2\r\n'
    'a=sendonly\r\n'
    'a=msid:stream-screen screen-video-track\r\n'
    'a=rtpmap:96 VP8/90000\r\n';

/// The `a=fmtp` line for [payload] in the m-section whose mid is [mid].
String? fmtpOf(String sdp, String mid, int payload) {
  final sections = sdp.split('m=');
  final section = sections.firstWhere(
    (s) => s.contains('a=mid:$mid\r\n'),
    orElse: () => '',
  );
  final line = section
      .split('\r\n')
      .where((l) => l.startsWith('a=fmtp:$payload '))
      .firstOrNull;
  return line?.substring('a=fmtp:$payload '.length);
}

void main() {
  group('publisher', () {
    test('marks only the stereo track, for sending and receiving', () {
      final result = mungePublisherForStereo(_offer, {'screen-audio-track'});

      expect(result.mids, {'1'});
      final screen = fmtpOf(result.sdp, '1', 111)!.split(';');
      expect(screen, containsAll(['stereo=1', 'sprop-stereo=1']));
      // What was there stays.
      expect(screen, containsAll(['minptime=10', 'useinbandfec=1']));

      // The microphone stays mono.
      expect(fmtpOf(result.sdp, '0', 111), 'minptime=10;useinbandfec=1');
    });

    test("asserts stereo in the server's answer by mid", () {
      final answer = _offer.replaceAll('a=sendonly', 'a=recvonly');
      final result = mungePublisherForStereo(answer, const {}, mids: {'1'});

      expect(fmtpOf(result.sdp, '1', 111), contains('stereo=1'));
      expect(fmtpOf(result.sdp, '0', 111), isNot(contains('stereo')));
    });

    test('leaves the description alone without stereo tracks', () {
      final result = mungePublisherForStereo(_offer, const {});
      expect(result.sdp, _offer);
      expect(result.mids, isEmpty);
    });

    test('does not repeat a parameter that is already set', () {
      final once = mungePublisherForStereo(_offer, {'screen-audio-track'}).sdp;
      final twice = mungePublisherForStereo(once, {'screen-audio-track'}).sdp;
      final params = fmtpOf(twice, '1', 111)!.split(';');
      expect(params.where((p) => p == 'stereo=1'), hasLength(1));
      expect(params.where((p) => p == 'sprop-stereo=1'), hasLength(1));
    });
  });

  group('subscriber', () {
    test('asks for stereo on every Opus section, and only there', () {
      final answer = _offer.replaceAll('a=sendonly', 'a=recvonly');
      final munged = mungeAnswerForStereoReceive(answer);

      for (final mid in ['0', '1']) {
        final params = fmtpOf(munged, mid, 111)!.split(';');
        expect(params, contains('stereo=1'));
        // Receiving only: we do not claim to send stereo.
        expect(params, isNot(contains('sprop-stereo=1')));
      }
      // RED's own fmtp and the video section are untouched.
      expect(fmtpOf(munged, '0', 63), '111/111');
      expect(munged, contains('a=rtpmap:96 VP8/90000'));
    });

    test('adds an fmtp line where Opus had none', () {
      final bare = _offer.replaceAll(
        'a=fmtp:111 minptime=10;useinbandfec=1\r\n',
        '',
      );
      final munged = mungeAnswerForStereoReceive(bare);
      expect(fmtpOf(munged, '1', 111), 'stereo=1');
    });
  });

  test('screen share audio is sent as stereo music', () {
    expect(kScreenAudioPublishOptions.stereo, isTrue);
    expect(kScreenAudioPublishOptions.dtx, isFalse);
    expect(kScreenAudioPublishOptions.encoding?.maxBitrate, 128000);
  });
}
