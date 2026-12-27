// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../voice/call_grid_layout.dart';
import '../../voice/call_view_prefs.dart';

/// The call layouts as tiles, each with a small picture of what it does.
class CallLayoutTiles extends StatelessWidget {
  const CallLayoutTiles({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final CallLayout selected;
  final ValueChanged<CallLayout> onChanged;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final layout in CallLayout.values) ...[
          if (layout != CallLayout.values.first) const SizedBox(width: 10),
          Expanded(
            child: _LayoutTile(
              key: Key('call_layout_${layout.name}'),
              layout: layout,
              selected: layout == selected,
              onTap: () => onChanged(layout),
            ),
          ),
        ],
      ],
    ),
  );
}

class _LayoutTile extends StatefulWidget {
  const _LayoutTile({
    super.key,
    required this.layout,
    required this.selected,
    required this.onTap,
  });

  final CallLayout layout;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LayoutTile> createState() => _LayoutTileState();
}

class _LayoutTileState extends State<_LayoutTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: widget.selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.textHeader.withValues(
                alpha: _hovered ? 0.08 : 0.05,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: widget.selected
                    ? colors.textHeader
                    : colors.textHeader.withValues(alpha: 0),
                width: 2,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: CustomPaint(
                      painter: _LayoutPainter(
                        layout: widget.layout,
                        background: colors.timelineBackground,
                        tile: colors.textHeader.withValues(alpha: 0.12),
                        screen: colors.textLink,
                        arrow: colors.textMuted,
                        people: colors.avatarPaletteAwayFromAccent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.layout.label,
                  style: text.messageBody.copyWith(
                    fontSize: text.sized(13),
                    fontWeight: FontWeight.w600,
                    color: colors.textHeader,
                  ),
                ),
                Text(
                  switch (widget.layout) {
                    CallLayout.auto => l10n.focusWhileScreenShared,
                    CallLayout.grid => l10n.everyoneSameSize,
                    CallLayout.focus => l10n.oneLargeRestBelow,
                  },
                  style: text.subtitle.copyWith(
                    fontSize: text.sized(12),
                    color: colors.textMuted,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Four people in [layout]; for auto, the grid and what it turns into once
/// somebody shares a screen.
class _LayoutPainter extends CustomPainter {
  const _LayoutPainter({
    required this.layout,
    required this.background,
    required this.tile,
    required this.screen,
    required this.arrow,
    required this.people,
  });

  final CallLayout layout;
  final Color background;
  final Color tile;
  final Color screen;
  final Color arrow;
  final List<Color> people;

  static const _count = 4;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    // Drawn for a tile 188 wide, and scaled with it.
    final unit = size.width / 188;
    final area = (Offset.zero & size).deflate(7 * unit);
    switch (layout) {
      case CallLayout.grid:
        _grid(canvas, area, 5 * unit);
      case CallLayout.focus:
        _focus(canvas, area, 5 * unit, strip: 0.23);
      case CallLayout.auto:
        final half = Size(78 * unit, 56 * unit);
        final top = (size.height - half.height) / 2;
        final left = Offset(6 * unit, top) & half;
        final right = Offset(size.width - 6 * unit - half.width, top) & half;
        _grid(canvas, left, 3 * unit);
        _focus(canvas, right, 2 * unit, strip: 0.175, shared: true);
        final center = size.center(Offset.zero);
        canvas.drawPath(
          Path()
            ..moveTo(center.dx - 1.5 * unit, center.dy - 3 * unit)
            ..relativeLineTo(3 * unit, 3 * unit)
            ..relativeLineTo(-3 * unit, 3 * unit),
          Paint()
            ..color = arrow
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3 * unit
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
    }
  }

  void _grid(Canvas canvas, Rect area, double gap) {
    final shape = chooseGrid(_count, area.size, spacing: gap);
    if (shape.isEmpty) return;
    final step = Offset(shape.tile.width + gap, shape.tile.height + gap);
    final origin =
        area.center -
        Offset(
          (step.dx * shape.columns - gap) / 2,
          (step.dy * shape.rows - gap) / 2,
        );
    for (var i = 0; i < _count; i++) {
      final at = Offset(
        step.dx * (i % shape.columns),
        step.dy * (i ~/ shape.columns),
      );
      _person(canvas, (origin + at) & shape.tile, i);
    }
  }

  /// One large tile over a row of small ones, [strip] of the height. When
  /// [shared], the large one is a screen and everybody is in the row.
  void _focus(
    Canvas canvas,
    Rect area,
    double gap, {
    required double strip,
    bool shared = false,
  }) {
    final small = Size(area.height * strip * 16 / 9, area.height * strip);
    final large = Rect.fromLTRB(
      area.left,
      area.top,
      area.right,
      area.bottom - small.height - gap,
    );
    if (shared) {
      _screen(canvas, large);
    } else {
      _person(canvas, large, 0);
    }
    final first = shared ? 0 : 1;
    final count = _count - first;
    final left = area.center.dx - (count * small.width + (count - 1) * gap) / 2;
    for (var i = 0; i < count; i++) {
      final at = Offset(
        left + i * (small.width + gap),
        area.bottom - small.height,
      );
      _person(canvas, at & small, first + i);
    }
  }

  void _tile(Canvas canvas, Rect rect, Color color) => canvas.drawRRect(
    RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide * 0.09)),
    Paint()..color = color,
  );

  void _person(Canvas canvas, Rect rect, int index) {
    _tile(canvas, rect, tile);
    canvas.drawCircle(
      rect.center,
      rect.shortestSide * 0.23,
      Paint()..color = people[index % people.length],
    );
  }

  /// A shared screen: a window with a few lines of text.
  void _screen(Canvas canvas, Rect rect) {
    _tile(canvas, rect, screen.withValues(alpha: 0.25));
    final width = math.min(rect.width, rect.height * 16 / 9) * 0.62;
    final window = Rect.fromCenter(
      center: rect.center,
      width: width,
      height: width * 0.56,
    );
    _tile(canvas, window, screen);
    final line = Paint()
      ..color = background
      ..strokeWidth = width * 0.05
      ..strokeCap = StrokeCap.round;
    for (final (i, length) in const [0.42, 0.62, 0.3].indexed) {
      final start =
          window.topLeft + Offset(width * 0.1, width * (0.16 + i * 0.12));
      canvas.drawLine(start, start + Offset(width * length, 0), line);
    }
  }

  @override
  bool shouldRepaint(_LayoutPainter old) =>
      layout != old.layout ||
      background != old.background ||
      tile != old.tile ||
      screen != old.screen ||
      arrow != old.arrow ||
      !listEquals(people, old.people);
}
