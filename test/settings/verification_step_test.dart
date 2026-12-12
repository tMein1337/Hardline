// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/verification/verification_dialog.dart';
import 'package:matrix/encryption.dart';

void main() {
  test('every verification state belongs to one of the three steps', () {
    expect(verificationStep(KeyVerificationState.askAccept), 0);
    expect(verificationStep(KeyVerificationState.waitingAccept), 0);
    expect(verificationStep(KeyVerificationState.askSas), 1);
    expect(verificationStep(KeyVerificationState.waitingSas), 1);
    expect(verificationStep(KeyVerificationState.askSSSS), 2);
    expect(verificationStep(KeyVerificationState.done), 2);
    expect(verificationStep(KeyVerificationState.error), 2);
  });
}
