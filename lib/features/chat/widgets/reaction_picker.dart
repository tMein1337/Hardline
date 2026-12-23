// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../common/context_card.dart';
import '../../phone/phone_layout.dart';
import '../../phone/phone_sheet.dart';
import 'emoji_picker.dart';

const _pickerWidth = 372.0;

/// Opens the picker next to [anchor] (in global coordinates) and returns the
/// chosen reaction, or null if it was dismissed.
///
/// [atCorner] puts the picker's own corner on [anchor], as a context card
/// does at the mouse, instead of lining it up below.
Future<String?> showReactionPicker(
  BuildContext context, {
  required Rect anchor,
  bool atCorner = false,
}) {
  // A phone has no anchor worth opening beside: the picker is a sheet.
  if (isPhoneLayout(context)) {
    return showPhoneSheet<String>(context, builder: _picker);
  }
  final origin = rootOverlayOrigin(context);
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: l10n.closeReactionPicker,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 90),
    pageBuilder: (dialogContext, _, _) => CustomSingleChildLayout(
      delegate: _BesideAnchor(anchor.shift(-origin), atCorner: atCorner),
      child: _picker(dialogContext),
    ),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

Widget _picker(BuildContext context) =>
    EmojiPicker.reaction(onReact: (key) => Navigator.of(context).pop(key));

/// Places the picker below [anchor] when it fits and above it otherwise,
/// right-aligned with it, and never off the window. With [atCorner] it starts
/// on [anchor], or ends there where the window has no room.
class _BesideAnchor extends SingleChildLayoutDelegate {
  const _BesideAnchor(this.anchor, {required this.atCorner});

  final Rect anchor;
  final bool atCorner;

  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = constraints.deflate(const EdgeInsets.all(_margin));
    return BoxConstraints(
      minWidth: _pickerWidth.clamp(0, room.maxWidth),
      maxWidth: _pickerWidth.clamp(0, room.maxWidth),
      maxHeight: room.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final gap = atCorner ? 0.0 : 4.0;
    final below = anchor.bottom + gap;
    final top = below + child.height + _margin <= size.height
        ? below
        : anchor.top - child.height - gap;
    final left = atCorner && anchor.left + child.width + _margin <= size.width
        ? anchor.left
        : anchor.right - child.width;
    return Offset(
      left.clamp(_margin, size.width - child.width - _margin),
      top.clamp(_margin, size.height - child.height - _margin),
    );
  }

  @override
  bool shouldRelayout(_BesideAnchor oldDelegate) =>
      anchor != oldDelegate.anchor || atCorner != oldDelegate.atCorner;
}
