// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chat/backgrounds/chat_background.dart';

/// Whether [kind] is one colour or soft gradients in a browser, with nothing
/// in it that blurring would change. (A picture cannot be shown there.)
bool _isPlain(ChatBackdrop kind) => kind != ChatBackdrop.dots;

/// Whether the background behind the tabs is plain: cards over it need no
/// blur (`FloatingCard.plainBehind`).
final plainBackdropProvider = Provider<bool>(
  (ref) => _isPlain(ref.watch(chatBackgroundsProvider).global.kind),
);

/// A [ChatBackdropView] drawn once into a picture, and that picture from then
/// on.
///
/// The browser build redraws the whole screen in every frame. Working out
/// several gradients for every pixel of a phone each time is a good part of
/// what scrolling costs there; copying a picture is next to nothing.
class StillBackdrop extends StatefulWidget {
  const StillBackdrop({
    super.key,
    required this.background,
    required this.base,
    required this.light,
  });

  final ChatBackground background;
  final Color base;
  final bool light;

  @override
  State<StillBackdrop> createState() => _StillBackdropState();
}

class _StillBackdropState extends State<StillBackdrop>
    with WidgetsBindingObserver {
  final _snapshot = SnapshotController(allowSnapshotting: true);
  Timer? _settle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(StillBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.background != widget.background ||
        oldWidget.base != widget.base ||
        oldWidget.light != widget.light) {
      _snapshot.clear();
    }
  }

  /// While the keyboard slides in or the phone turns, the size changes many
  /// times in a row: drawn directly until that is over, not into a new
  /// picture each time.
  @override
  void didChangeMetrics() {
    _snapshot.allowSnapshotting = false;
    _settle?.cancel();
    _settle = Timer(
      const Duration(milliseconds: 300),
      () => _snapshot.allowSnapshotting = true,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settle?.cancel();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backdrop = ChatBackdropView(
      background: widget.background,
      base: widget.base,
      light: widget.light,
    );
    // One colour is as cheap as a picture of it.
    if (widget.background.kind == ChatBackdrop.none) return backdrop;
    final media = MediaQuery.of(context);
    final still = MediaQuery(
      // Soft gradients look the same at a third of the resolution, for a
      // ninth of the memory.
      data: _isPlain(widget.background.kind)
          ? media.copyWith(devicePixelRatio: 1)
          : media,
      child: SnapshotWidget(
        controller: _snapshot,
        mode: SnapshotMode.permissive,
        autoresize: true,
        child: backdrop,
      ),
    );
    // Rounded up to whole pixels: a picture's last column and row are partly
    // see-through otherwise, which shows as a line along the edge.
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.ceilToDouble();
          final height = constraints.maxHeight.ceilToDouble();
          return OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: width,
            maxWidth: width,
            minHeight: height,
            maxHeight: height,
            child: still,
          );
        },
      ),
    );
  }
}
