// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../call_grid_layout.dart';
import '../call_view_prefs.dart';
import '../live_participant.dart';
import '../livekit_call_controller.dart';

/// Gap between tiles.
const kTileGap = 8.0;

/// Room the top bar takes when it shows.
const kTopBarSpace = 56.0;

/// Room the control bar takes when it shows.
const kControlBarSpace = 76.0;

/// Room left at an edge whose bar is hidden.
const kBareEdge = 8.0;

/// How close to the bottom the pointer has to be for the control bar.
const kControlZone = 140.0;

/// How long the pointer rests before the bars go.
const kBarRest = Duration(milliseconds: 2500);

/// One entry of the stage: a person's video or avatar, or a stream hidden
/// for you.
sealed class StageEntry {
  const StageEntry();

  String get key;
  bool get isScreen;
}

class LiveEntry extends StageEntry {
  const LiveEntry(this.tile);

  final CallTile tile;

  @override
  String get key => tile.key;

  @override
  bool get isScreen => tile.feed?.isScreenShare ?? false;
}

class HiddenEntry extends StageEntry {
  const HiddenEntry(this.stream, this.name);

  final HiddenStream stream;
  final String name;

  @override
  String get key => stream.key;

  @override
  bool get isScreen => stream.screen;
}

/// The stage entries for [controller], placeholders included when wanted.
List<StageEntry> stageEntries(
  LiveKitCallController controller,
  HiddenStreamDisplay display,
) {
  final people = controller.participants;
  final entries = <StageEntry>[
    for (final tile in tilesFor(people)) LiveEntry(tile),
  ];
  if (display == HiddenStreamDisplay.placeholder) {
    for (final hidden in controller.hiddenStreams) {
      final person = people.where((p) => p.identity == hidden.identity);
      entries.add(
        HiddenEntry(
          hidden,
          person.isEmpty ? hidden.userId : person.first.displayName,
        ),
      );
    }
  }
  return entries;
}

/// What the layout setting means for these entries.
CallLayout effectiveLayout(
  CallLayout chosen, {
  required bool hasScreen,
  required bool hasFocus,
}) => switch (chosen) {
  CallLayout.auto => hasScreen || hasFocus ? CallLayout.focus : CallLayout.grid,
  _ => chosen,
};

/// The entry in the big tile: the chosen one, else the first screen, else the
/// first entry.
StageEntry mainEntry(List<StageEntry> entries, String? focused) =>
    entries.where((e) => e.key == focused).firstOrNull ??
    entries.where((e) => e.isScreen).firstOrNull ??
    entries.first;

/// Height of the row of small tiles under the big one.
double focusStripHeight(Size area) =>
    (area.height * 0.2).clamp(72.0, 150.0).toDouble();

/// The area the biggest tile gets with these margins, in square pixels.
double _tileArea(
  Size size,
  int count,
  CallLayout layout,
  double top,
  double bottom,
) {
  final area = Size(size.width - 2 * kBareEdge, size.height - top - bottom);
  if (area.width <= 0 || area.height <= 0) return 0;
  if (layout == CallLayout.focus && count > 1) {
    final height = area.height - focusStripHeight(area) - kTileGap;
    if (height <= 0) return 0;
    final width = math.min(area.width, height * 16 / 9);
    return width * width * 9 / 16;
  }
  final shape = chooseGrid(count, area, spacing: kTileGap);
  return shape.tile.width * shape.tile.height;
}

/// Which bars show.
///
/// A bar that is wanted shows. One that is not wanted still shows when the
/// tiles would not get any bigger without it: hiding it would only leave a
/// gap. The top bar is considered first, then the control bar with the top
/// bar's answer in place.
({bool top, bool controls}) decideBars({
  required Size size,
  required int count,
  required CallLayout layout,
  required bool wantTop,
  required bool wantControls,
}) {
  double area(double top, double bottom) =>
      _tileArea(size, count, layout, top, bottom);
  const helps = 1.0;
  final top =
      wantTop ||
      area(kBareEdge, kControlBarSpace) <=
          area(kTopBarSpace, kControlBarSpace) + helps;
  final topSpace = top ? kTopBarSpace : kBareEdge;
  final controls =
      wantControls ||
      area(topSpace, kBareEdge) <= area(topSpace, kControlBarSpace) + helps;
  return (top: top, controls: controls);
}
