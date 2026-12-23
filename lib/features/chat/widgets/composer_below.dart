// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

/// Messages with their composer below, sharing the height there is.
///
/// A composer in a plain [Column] does not know that height, and its list of
/// suggestions would push the text field out of a low panel. Here the list
/// scrolls instead.
class ComposerBelow extends StatelessWidget {
  const ComposerBelow({
    super.key,
    required this.messages,
    required this.composer,
  });

  final Widget messages;
  final Widget composer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: messages),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight),
            child: composer,
          ),
        ],
      ),
    );
  }
}
