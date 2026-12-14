// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/voice/direct_calls/direct_call_card.dart';
import 'package:matrix/matrix.dart';

void main() {
  test('the card says what each call state means', () {
    expect(
      directCallPhase(CallState.kRinging, outgoing: false),
      DirectCallPhase.incoming,
    );
    expect(
      directCallPhase(CallState.kInviteSent, outgoing: true),
      DirectCallPhase.outgoing,
    );
    expect(
      directCallPhase(CallState.kCreateAnswer, outgoing: false),
      DirectCallPhase.connecting,
    );
    expect(
      directCallPhase(CallState.kConnected, outgoing: true),
      DirectCallPhase.connected,
    );
    expect(
      directCallPhase(CallState.kEnded, outgoing: false),
      DirectCallPhase.ending,
    );
  });
}
