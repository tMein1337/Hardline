// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';

/// The app's mark on a tile, as the floating Updates and About pages show it:
/// a step in the accent colour over two short dashes.
///
/// Drawn rather than bundled, so it follows the theme's accent and adds no
/// asset to the build.
class HardlineMark extends StatelessWidget {
  const HardlineMark({super.key, this.size = 54});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(
        color: colors.spaceRail,
        shape: context.shapes.rounded(size * 0.24),
      ),
      child: CustomPaint(painter: _MarkPainter(colors.accent)),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 54;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4 * u
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    final step = Path()
      ..moveTo(10 * u, 30 * u)
      ..lineTo(27 * u, 30 * u)
      ..lineTo(27 * u, 21 * u)
      ..lineTo(44 * u, 21 * u);
    canvas.drawPath(step, paint);
    paint.strokeWidth = 2.5 * u;
    canvas
      ..drawLine(Offset(10 * u, 38 * u), Offset(20 * u, 38 * u), paint)
      ..drawLine(Offset(26 * u, 38 * u), Offset(34 * u, 38 * u), paint);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}
