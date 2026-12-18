// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/widgets/system_event_tile.dart';

void main() {
  test('a beacon timeout from the wire never throws', () {
    final start = DateTime.utc(2026, 1, 1);
    expect(beaconEnd(start, 60000), start.add(const Duration(minutes: 1)));
    expect(beaconEnd(start, null), isNull);
    expect(beaconEnd(start, '60000'), isNull);
    expect(beaconEnd(start, -1), isNull);
    // Would overflow DateTime.add.
    expect(beaconEnd(start, 9007199254740991), isNull);
  });
}
