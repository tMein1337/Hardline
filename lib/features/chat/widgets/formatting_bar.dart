// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../composer_format.dart';

/// A row of formatting buttons over the composer. Each writes Markdown
/// around the selection; see [ComposerFormat].
class FormattingBar extends StatelessWidget {
  const FormattingBar({super.key, required this.onFormat});

  final ValueChanged<ComposerFormat> onFormat;

  static IconData iconOf(ComposerFormat format) => switch (format) {
    ComposerFormat.bold => Icons.format_bold,
    ComposerFormat.italic => Icons.format_italic,
    ComposerFormat.strike => Icons.format_strikethrough,
    ComposerFormat.code => Icons.code,
    ComposerFormat.spoiler => Icons.visibility_off_outlined,
    ComposerFormat.maths => Icons.functions,
    ComposerFormat.link => Icons.link,
    ComposerFormat.codeBlock => Icons.data_object,
    ComposerFormat.quote => Icons.format_quote,
    ComposerFormat.bullets => Icons.format_list_bulleted,
    ComposerFormat.numbers => Icons.format_list_numbered,
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      key: const Key('composer_formatting_bar'),
      height: 32,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final format in ComposerFormat.values) ...[
              if (format == ComposerFormat.link ||
                  format == ComposerFormat.codeBlock)
                Container(
                  width: 1,
                  height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: colors.divider,
                ),
              AppTooltip(
                message: format.shortcut == null
                    ? format.label
                    : '${format.label}  ${format.shortcut}',
                // Not focusable: a click must leave the cursor and the
                // selection in the text field where they were.
                child: ExcludeFocus(
                  child: IconButton(
                    key: Key('format_${format.name}'),
                    onPressed: () => onFormat(format),
                    icon: Icon(iconOf(format)),
                    iconSize: 17,
                    color: colors.textMuted,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 30,
                      height: 30,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
