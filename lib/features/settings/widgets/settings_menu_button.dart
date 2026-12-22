// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';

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
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  static const _menuWidth = 220.0;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: () => _open(context),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              labelOf(selected),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          Icon(Icons.expand_more, size: 16, color: context.colors.textMuted),
        ],
      ),
    );
  }

  void _open(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    // Under the button, their right edges in line: the button sits at the
    // right end of its row.
    final corner = box.localToGlobal(box.size.bottomRight(Offset.zero));
    showContextCard<void>(
      context,
      at: corner + const Offset(-_menuWidth, 6),
      width: _menuWidth,
      builder: (_) => ContextMenuCard(
        actions: [
          for (final value in values)
            CardAction(
              label: labelOf(value),
              checked: value == selected,
              onTap: () => onChanged(value),
            ),
        ],
      ),
    );
  }
}
