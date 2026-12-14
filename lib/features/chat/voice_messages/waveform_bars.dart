// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'voice_message_content.dart';

/// A voice message's waveform as rounded bars, filled up to [progress].
class WaveformBars extends StatelessWidget {
  const WaveformBars({
    super.key,
    required this.samples,
    required this.progress,
    required this.playedColor,
    required this.restColor,
    this.height = 28,
  });

  /// 0..1 per sample, any number of them; null for "no waveform".
  final List<double>? samples;

  /// 0..1: how much of the message has been played.
  final double progress;
  final Color playedColor;
  final Color restColor;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: CustomPaint(
      painter: _WaveformPainter(
        samples: samples,
        progress: progress.clamp(0.0, 1.0),
        playedColor: playedColor,
        restColor: restColor,
      ),
      size: Size.infinite,
    ),
  );
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.samples,
    required this.progress,
    required this.playedColor,
    required this.restColor,
  });

  final List<double>? samples;
  final double progress;
  final Color playedColor;
  final Color restColor;

  static const _barWidth = 3.0;
  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(
      1,
      ((size.width + _gap) / (_barWidth + _gap)).floor(),
    );
    final bars = resampleWaveform(samples, count);
    final played = Paint()..color = playedColor;
    final rest = Paint()..color = restColor;
    final playedUpTo = progress * size.width;
    for (var i = 0; i < bars.length; i++) {
      final left = i * (_barWidth + _gap);
      // Never thinner than a dot, so silence still reads as part of the line.
      final height = math.max(_barWidth, bars[i] * size.height);
      final top = (size.height - height) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, _barWidth, height),
          const Radius.circular(_barWidth / 2),
        ),
        left + _barWidth / 2 <= playedUpTo ? played : rest,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.progress != progress ||
      old.samples != samples ||
      old.playedColor != playedColor ||
      old.restColor != restColor;
}
