// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';
import '../../phone/phone_layout.dart';

/// A button showing the current choice, opening the others in a menu.
///
/// For a choice with too many options for a `SettingsChoice`. Not a
/// `DropdownButton`: that one keeps a square grey focus fill after every pick
/// and opens Material's own menu instead of the app's context card.
class SettingsMenuButton<T> extends StatelessWidget {
  const SettingsMenuButton({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.expanded = false,
    this.menuWidth = 220,
    this.menuLabelOf,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  /// As wide as its parent, with the arrow at the far end, rather than as
  /// wide as its label.
  final bool expanded;

  /// The menu's width, unless the button is wider.
  final double menuWidth;

  /// What the menu calls an option, where it has room to say more than the
  /// button does.
  final String Function(T)? menuLabelOf;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      labelOf(selected),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final focusRing = BorderSide(color: context.colors.inputBorderFocused);
    return OutlinedButton(
      // Only the keyboard brings the focus here, so a click leaves no ring.
      style: ButtonStyle(
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused) ? focusRing : null,
        ),
      ),
      onPressed: () => showSettingsMenu<T>(
        context,
        values: values,
        selected: selected,
        labelOf: menuLabelOf ?? labelOf,
        onChanged: onChanged,
        width: menuWidth,
      ),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (expanded) Expanded(child: label) else Flexible(child: label),
          const SizedBox(width: 6),
          Icon(Icons.expand_more, size: 16, color: context.colors.textMuted),
        ],
      ),
    );
  }
}

/// Opens the menu of a [SettingsMenuButton] for the control [context] belongs
/// to, [width] wide or as wide as the control if that is wider.
void showSettingsMenu<T>(
  BuildContext context, {
  required List<T> values,
  required T selected,
  required String Function(T) labelOf,
  required ValueChanged<T> onChanged,
  double width = 220,
}) {
  const gap = 6.0;
  const maxHeight = 320.0;
  final box = context.findRenderObject()! as RenderBox;
  final control = box.localToGlobal(Offset.zero) & box.size;
  final menuWidth = math.max(width, control.width);
  // 32 a row and the card's own padding.
  final height = math.min(maxHeight, values.length * 32.0 + 12);
  // Under the control with their right edges in line, or over it where the
  // window ends too soon.
  final below = control.bottom + gap;
  final fits = below + height <= MediaQuery.sizeOf(context).height - 8;
  final above = control.top - gap - height;
  showContextCard<void>(
    context,
    at: Offset(control.right - menuWidth, fits || above < 8 ? below : above),
    width: menuWidth,
    builder: (_) => _ChoiceMenu<T>(
      values: values,
      selected: selected,
      labelOf: labelOf,
      onChanged: onChanged,
      maxHeight: maxHeight,
    ),
  );
}

/// The options, scrolled to the current one when there are many.
class _ChoiceMenu<T> extends StatefulWidget {
  const _ChoiceMenu({
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    required this.maxHeight,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;
  final double maxHeight;

  @override
  State<_ChoiceMenu<T>> createState() => _ChoiceMenuState<T>();
}

class _ChoiceMenuState<T> extends State<_ChoiceMenu<T>> {
  final _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _current.currentContext;
      if (row != null) Scrollable.ensureVisible(row, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.values.indexOf(widget.selected);
    final menu = Shortcuts(
      // In a browser the arrow keys would only scroll.
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
          TraversalDirection.up,
        ),
        SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
          TraversalDirection.down,
        ),
      },
      child: ContextMenuCard(
        actions: [
          for (final (index, value) in widget.values.indexed)
            CardAction(
              key: index == current ? _current : null,
              label: widget.labelOf(value),
              checked: index == current,
              onTap: () => widget.onChanged(value),
            ),
        ],
      ),
    );
    // A phone's sheet has a height of its own.
    if (isPhoneLayout(context)) return menu;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: menu,
    );
  }
}
