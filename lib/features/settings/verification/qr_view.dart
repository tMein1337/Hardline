// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// A QR code for [data], drawn black on white whatever the theme: scanners
/// expect dark modules on a light ground, with a quiet zone around them.
class QrView extends StatelessWidget {
  const QrView({super.key, required this.data, this.size = 220});

  final Uint8List data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
      QrCode(
        payload: QrPayload.fromTypedData(data),
        errorCorrectLevel: QrErrorCorrectLevel.low,
      ),
    );
    return Container(
      key: const Key('verification_qr'),
      width: size,
      height: size,
      color: Colors.white,
      padding: EdgeInsets.all(size / 14),
      child: CustomPaint(painter: _QrPainter(image)),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.shortestSide / count;
    final paint = Paint()..color = Colors.black;
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (!image.isDark(row, col)) continue;
        // A hair over one cell, so neighbours meet without seams.
        canvas.drawRect(
          Rect.fromLTWH(col * cell, row * cell, cell + 0.5, cell + 0.5),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
