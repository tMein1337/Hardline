// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:hardline/features/voice/call_logging.dart';

StatsReport _report(String id, String type, Map<String, Object?> values) =>
    StatsReport(id, type, 0, {...values});

void main() {
  test('the pair the transport names wins', () {
    final reports = [
      _report('p1', 'candidate-pair', {
        'nominated': true,
        'currentRoundTripTime': 0.120,
      }),
      _report('p2', 'candidate-pair', {'currentRoundTripTime': 0.024}),
      _report('t', 'transport', {'selectedCandidatePairId': 'p2'}),
    ];
    expect(roundTripOf(reports), 24);
  });

  test('without a transport report, the selected or nominated pair', () {
    expect(
      roundTripOf([
        _report('p1', 'candidate-pair', {'currentRoundTripTime': 0.5}),
        _report('p2', 'candidate-pair', {
          'nominated': true,
          'currentRoundTripTime': 0.0314,
        }),
      ]),
      31,
    );
    expect(
      roundTripOf([
        _report('p1', 'candidate-pair', {
          'nominated': true,
          'currentRoundTripTime': 0.2,
        }),
        _report('p2', 'candidate-pair', {
          'selected': true,
          'currentRoundTripTime': 0.04,
        }),
      ]),
      40,
    );
  });

  test('no figure before a pair has measured one', () {
    expect(roundTripOf(const []), isNull);
    expect(
      roundTripOf([
        _report('p1', 'candidate-pair', {'nominated': true}),
      ]),
      isNull,
    );
  });
}
