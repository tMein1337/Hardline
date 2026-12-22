// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Lays [child] out at least [height] tall, and scrolls it where there is
/// less room than that. For a card that can be dragged very short.
class AtLeastHeight extends StatelessWidget {
  const AtLeastHeight({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      primary: false,
      child: SizedBox(
        height: math.max(height, constraints.maxHeight),
        child: child,
      ),
    ),
  );
}

/// A chat's [messages] with its [composer] below. A composer taller than the
/// space (a long draft, the people to mention) scrolls, with the field and its
/// buttons in view, instead of being cut off.
class MessagesAndComposer extends StatelessWidget {
  const MessagesAndComposer({
    super.key,
    required this.messages,
    required this.composer,
  });

  final Widget messages;
  final Widget composer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: messages),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: SingleChildScrollView(
            primary: false,
            reverse: true,
            child: composer,
          ),
        ),
      ],
    ),
  );
}
