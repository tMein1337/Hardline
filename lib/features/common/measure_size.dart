// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Reports its child's size whenever it changes, after the frame.
///
/// For the floating chat: the message list scrolls under the header and the
/// composer card, and has to leave room at both ends for exactly as much as
/// those cards take up — which changes as a reply or files are added.
class MeasureSize extends SingleChildRenderObjectWidget {
  const MeasureSize({super.key, required this.onChange, super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderMeasureSize).onChange = onChange;
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final now = size;
    if (now == _reported) return;
    _reported = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onChange(now);
    });
  }
}
