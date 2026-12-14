// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/settings/verification/qr_view.dart';

void main() {
  testWidgets('draws a verification payload as a QR code', (tester) async {
    // The size of a real one: "MATRIX", version, mode, transaction id, two
    // 32-byte keys and a shared secret.
    final bytes = Uint8List.fromList(List.generate(120, (i) => i % 256));
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: QrView(data: bytes)),
      ),
    );
    expect(find.byKey(const Key('verification_qr')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
