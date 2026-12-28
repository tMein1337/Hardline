// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:hardline/features/voice/call_quality.dart';

/// A report at [at] milliseconds, with the microsecond timestamp the native
/// plugins give it.
StatsReport _report(
  String id,
  String type,
  Map<String, Object?> values, {
  double at = 0,
}) => StatsReport(id, type, at * 1000, {...values});

void main() {
  group('routeOf', () {
    test('names both ends of the chosen pair and its round trip', () {
      final reports = [
        _report('l1', 'local-candidate', {
          'candidateType': 'relay',
          'protocol': 'udp',
          'relayProtocol': 'tcp',
        }),
        _report('l2', 'local-candidate', {
          'candidateType': 'host',
          'protocol': 'udp',
        }),
        _report('r1', 'remote-candidate', {'candidateType': 'host'}),
        _report('p1', 'candidate-pair', {
          'localCandidateId': 'l1',
          'remoteCandidateId': 'r1',
          'currentRoundTripTime': 0.031,
        }),
        _report('p2', 'candidate-pair', {
          'nominated': true,
          'localCandidateId': 'l2',
          'remoteCandidateId': 'r1',
        }),
        _report('t', 'transport', {'selectedCandidatePairId': 'p1'}),
      ];
      expect(routeOf(reports), 'relay udp (via tcp) -> host, round trip 31 ms');
    });

    test('a direct route has no relay protocol', () {
      final reports = [
        _report('l', 'local-candidate', {
          'candidateType': 'srflx',
          'protocol': 'udp',
        }),
        _report('r', 'remote-candidate', {'candidateType': 'host'}),
        _report('p', 'candidate-pair', {
          'selected': true,
          'localCandidateId': 'l',
          'remoteCandidateId': 'r',
        }),
      ];
      expect(routeOf(reports), 'srflx udp -> host');
    });

    test('nothing before a pair is chosen', () {
      expect(routeOf([_report('p', 'candidate-pair', {})]), isNull);
    });
  });

  group('TroubleThrottle', () {
    const fine = AudioStreamQuality(sending: true, name: 'mic', kbps: 96);
    const lossy = AudioStreamQuality(
      sending: false,
      name: 'them',
      lossPercent: 5,
    );
    const late = AudioStreamQuality(
      sending: false,
      name: 'other',
      bufferMs: 200,
    );
    final start = DateTime(2026);
    DateTime after(int seconds) => start.add(Duration(seconds: seconds));

    test('a troubled stream is due once a minute', () {
      final throttle = TroubleThrottle();
      expect(throttle.due('subscriber', [fine, lossy], start), [lossy]);
      expect(throttle.due('subscriber', [fine, lossy], after(10)), isEmpty);
      expect(throttle.due('subscriber', [fine, lossy], after(50)), isEmpty);
      expect(throttle.due('subscriber', [fine, lossy], after(60)), [lossy]);
    });

    test('one stream in trouble does not hide another', () {
      final throttle = TroubleThrottle();
      expect(throttle.due('subscriber', [late], start), [late]);
      expect(throttle.due('subscriber', [late, lossy], after(10)), [lossy]);
      // Nor the same name on the other connection.
      expect(throttle.due('publisher', [lossy], after(20)), [lossy]);
    });

    test('a stream that was gone is due at once when it is back', () {
      final throttle = TroubleThrottle();
      throttle.due('subscriber', [lossy], start);
      throttle.due('subscriber', const [], after(10));
      expect(throttle.due('subscriber', [lossy], after(20)), [lossy]);
    });
  });

  group('CallQualityMeter', () {
    List<StatsReport> receiving({
      required double at,
      required int received,
      required int lost,
      required int bytes,
      required double waited,
      required int emitted,
      required int concealed,
      required int samples,
      int? silent,
    }) => [
      _report('c', 'codec', {
        'mimeType': 'audio/opus',
        'clockRate': 48000,
        'channels': 2,
        'sdpFmtpLine': 'minptime=10;useinbandfec=1',
      }),
      _report('in', 'inbound-rtp', at: at, {
        'kind': 'audio',
        'trackIdentifier': 'TR_mic',
        'codecId': 'c',
        'packetsReceived': received,
        'packetsLost': lost,
        'bytesReceived': bytes,
        'jitter': 0.004,
        'jitterBufferDelay': waited,
        'jitterBufferEmittedCount': emitted,
        'concealedSamples': concealed,
        'silentConcealedSamples': ?silent,
        'totalSamplesReceived': samples,
      }),
      _report('video', 'inbound-rtp', at: at, {
        'kind': 'video',
        'packetsReceived': 5,
      }),
    ];

    test('a first reading has nothing to compare with', () {
      final streams = CallQualityMeter().read(
        receiving(
          at: 1000,
          received: 500,
          lost: 50,
          bytes: 80000,
          waited: 30,
          emitted: 480000,
          concealed: 1000,
          samples: 480000,
        ),
      );
      expect(streams, hasLength(1));
      final stream = streams.single;
      expect(stream.sending, isFalse);
      expect(stream.name, 'TR_mic');
      expect(stream.codec, 'opus 48000 Hz 2 ch (minptime=10;useinbandfec=1)');
      expect(stream.jitterMs, closeTo(4, 1e-9));
      expect(stream.kbps, isNull);
      expect(stream.lossPercent, isNull);
      expect(stream.bufferMs, isNull);
      expect(stream.concealedPercent, isNull);
      expect(stream.troubled, isFalse);
    });

    test('later readings say what happened since the one before', () {
      final meter = CallQualityMeter();
      meter.read(
        receiving(
          at: 1000,
          // A bad start, which the second reading must not carry along.
          received: 500,
          lost: 400,
          bytes: 80000,
          waited: 300,
          emitted: 480000,
          concealed: 200000,
          samples: 480000,
        ),
      );
      final stream = meter
          .read(
            receiving(
              at: 11000,
              received: 990,
              lost: 410,
              bytes: 180000,
              waited: 29100,
              emitted: 960000,
              concealed: 204800,
              samples: 960000,
            ),
          )
          .single;
      // 100 kB in 10 s.
      expect(stream.kbps, closeTo(80, 1e-9));
      // 10 lost of 500 sent.
      expect(stream.lossPercent, closeTo(2, 1e-9));
      // 480000 samples waited 28800 s between them.
      expect(stream.bufferMs, closeTo(60, 1e-6));
      // 4800 of 480000 samples.
      expect(stream.concealedPercent, closeTo(1, 1e-9));
      expect(stream.troubled, isTrue);
      expect(
        stream.toString(),
        'receiving TR_mic: opus 48000 Hz 2 ch (minptime=10;useinbandfec=1), '
        '80 kbit/s, 2.0% lost, jitter 4 ms, buffered 60 ms, 1.0% concealed',
      );
    });

    test('what we send is judged by what the server missed', () {
      List<StatsReport> sending({
        required double at,
        required int sent,
        required int bytes,
        required int lostAtServer,
      }) => [
        _report('out', 'outbound-rtp', at: at, {
          'kind': 'audio',
          'mid': '0',
          'packetsSent': sent,
          'bytesSent': bytes,
        }),
        _report('remote', 'remote-inbound-rtp', at: at, {
          'kind': 'audio',
          'localId': 'out',
          'packetsLost': lostAtServer,
          'jitter': 0.002,
        }),
      ];
      final meter = CallQualityMeter();
      meter.read(sending(at: 0, sent: 0, bytes: 0, lostAtServer: 0));
      final stream = meter
          .read(sending(at: 10000, sent: 500, bytes: 160000, lostAtServer: 5))
          .single;
      expect(stream.sending, isTrue);
      expect(stream.name, '0');
      expect(stream.kbps, closeTo(128, 1e-9));
      expect(stream.lossPercent, closeTo(1, 1e-9));
      expect(stream.jitterMs, closeTo(2, 1e-9));
      expect(stream.bufferMs, isNull);
      expect(stream.troubled, isFalse);
      expect(
        stream.toString(),
        'sending 0: 128 kbit/s, 1.0% lost on the way to the server, '
        'jitter 2 ms',
      );
    });

    test('a browser counts in milliseconds', () {
      final meter = CallQualityMeter(microsecondTimestamps: false);
      List<StatsReport> at(double ms, int bytes) => [
        StatsReport('in', 'inbound-rtp', ms, {
          'kind': 'audio',
          'bytesReceived': bytes,
        }),
      ];
      meter.read(at(1000, 0));
      expect(meter.read(at(11000, 100000)).single.kbps, closeTo(80, 1e-9));
    });

    test('silence while nobody sends is not concealment', () {
      final meter = CallQualityMeter();
      List<StatsReport> muted(double at, int samples) => receiving(
        at: at,
        // Nothing arrives, and everything played is made up.
        received: 100,
        lost: 0,
        bytes: 1000,
        waited: 1,
        emitted: 1000,
        concealed: samples,
        // All of it silence but the 4800 samples of fading into it.
        silent: samples == 0 ? 0 : samples - 4800,
        samples: samples,
      );
      meter.read(muted(0, 0));
      final stream = meter.read(muted(10000, 480000)).single;
      expect(stream.concealedPercent, closeTo(1, 1e-9));
      expect(stream.troubled, isFalse);
    });

    test('concealment alone is not trouble', () {
      const stream = AudioStreamQuality(
        sending: false,
        name: 'a',
        lossPercent: 0,
        concealedPercent: 40,
      );
      expect(stream.troubled, isFalse);
    });

    test('a stream that came back starts over', () {
      final meter = CallQualityMeter();
      final first = receiving(
        at: 0,
        received: 100,
        lost: 0,
        bytes: 1000,
        waited: 1,
        emitted: 1000,
        concealed: 0,
        samples: 1000,
      );
      meter.read(first);
      meter.read(const []);
      expect(meter.read(first).single.kbps, isNull);
    });

    test('a long wait in the buffer is trouble', () {
      const stream = AudioStreamQuality(
        sending: false,
        name: 'a',
        bufferMs: 150,
      );
      expect(stream.troubled, isTrue);
    });
  });
}
