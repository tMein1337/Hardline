// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../theme/theme_context.dart';

/// Opens [builder] in a sheet from the bottom of the screen: the phone
/// layout's version of a side card or a context card.
///
/// It closes by swiping it down, by tapping above it, or by what it offers
/// itself, so nothing about it needs the gesture.
Future<T?> showPhoneSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool tall = false,
}) {
  final colors = context.colors;
  final radius = context.shapes.cardRadius.clamp(12.0, 28.0).toDouble();
  final height = MediaQuery.sizeOf(context).height;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: colors.floatingSurface,
    barrierColor: colors.scrim.withValues(alpha: 0.45),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
      side: BorderSide(color: colors.cardBorder),
    ),
    constraints: BoxConstraints(
      maxHeight: height * 0.9,
      minHeight: tall ? height * 0.75 : 0,
    ),
    // Above the keyboard, so a search field in the sheet and what it finds
    // stay in view.
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: PhoneSheetScope(
        child: SafeArea(top: false, child: builder(sheetContext)),
      ),
    ),
  );
}

/// Marks what is inside a [showPhoneSheet] sheet, so a card built for the
/// desktop leaves out its own surface there: the sheet already is one.
class PhoneSheetScope extends InheritedWidget {
  const PhoneSheetScope({super.key, required super.child});

  static bool inSheet(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PhoneSheetScope>() != null;

  @override
  bool updateShouldNotify(PhoneSheetScope oldWidget) => false;
}
