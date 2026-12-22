// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../../phone/phone_layout.dart';
import '../attachments/attachment_picker_source.dart';
import 'chat_background.dart';
import '../../../l10n/l10n.dart';

/// Tiles for the backgrounds and a slider for the dim.
///
/// [value] null means "as everywhere else" — only offered with [onReset],
/// for a room or space.
class ChatBackgroundPicker extends StatelessWidget {
  const ChatBackgroundPicker({
    super.key,
    required this.value,
    required this.fallback,
    required this.onChanged,
    this.onReset,
    this.showDim = true,
  });

  final ChatBackground? value;

  /// What is shown when [value] is null.
  final ChatBackground fallback;
  final ValueChanged<ChatBackground> onChanged;
  final VoidCallback? onReset;
  final bool showDim;

  Future<void> _pickImage() async {
    final path = await pickImagePath();
    if (path == null) return;
    onChanged(
      (value ?? fallback).copyWith(kind: ChatBackdrop.image, imagePath: path),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shown = value ?? fallback;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onReset != null)
              _Tile(
                key: const Key('chat_background_default'),
                label: l10n.defaultLabel,
                selected: value == null,
                onTap: onReset!,
                child: ChatBackdropView(
                  background: fallback,
                  base: colors.timelineBackground,
                ),
              ),
            // A picked image is kept by its path, and a browser hands out
            // only a `blob:` address that is gone after a reload.
            for (final kind in ChatBackdrop.values)
              if (!kIsWeb || kind != ChatBackdrop.image)
                _Tile(
                  key: Key('chat_background_${kind.name}'),
                  label: kind == ChatBackdrop.image ? l10n.image2 : kind.label,
                  selected: value != null && shown.kind == kind,
                  onTap: kind == ChatBackdrop.image
                      ? () => unawaited(_pickImage())
                      : () => onChanged(shown.copyWith(kind: kind)),
                  child: kind == ChatBackdrop.image && shown.imagePath == null
                      ? Center(
                          child: Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 20,
                            color: colors.textMuted,
                          ),
                        )
                      : ChatBackdropView(
                          background: shown.copyWith(kind: kind, dim: 0),
                          base: colors.timelineBackground,
                        ),
                ),
          ],
        ),
        if (showDim && value != null && shown.kind != ChatBackdrop.none)
          ChatBackgroundDim(value: shown, onChanged: onChanged),
      ],
    );
  }
}

/// The dim slider on its own, for where it sits behind a "more" row.
class ChatBackgroundDim extends StatelessWidget {
  const ChatBackgroundDim({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final ChatBackground value;
  final ValueChanged<ChatBackground> onChanged;

  @override
  Widget build(BuildContext context) {
    final percent = '${(value.dim * 100).round()}%';
    final phone = isPhoneLayout(context);
    final label = Text(l10n.dimBackground, style: context.text.messageBody);
    final row = Row(
      children: [
        if (!phone) SizedBox(width: 120, child: label),
        Expanded(
          child: Slider(
            key: const Key('chat_background_dim'),
            value: value.dim,
            max: ChatBackground.maxDim,
            divisions: 16,
            label: percent,
            onChanged: (dim) => onChanged(value.copyWith(dim: dim)),
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            percent,
            textAlign: TextAlign.right,
            style: context.text.timestamp,
          ),
        ),
      ],
    );
    // A phone has no width for a label column: the label goes on top.
    return phone
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [label, row],
          )
        : row;
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 88,
        padding: const EdgeInsets.all(5),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : colors.elevatedSurface,
          shape: shapes.rounded(
            12,
            BorderSide(
              color: selected ? colors.textHeader : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Column(
          spacing: 5,
          children: [
            ClipPath(
              clipper: ShapeBorderClipper(shape: shapes.rounded(8)),
              child: SizedBox(height: 44, width: double.infinity, child: child),
            ),
            Text(
              label,
              style: context.text.timestamp.copyWith(
                color: colors.textHeader,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A card to give one room or space its own background.
Future<void> showRoomBackgroundCard(
  BuildContext context, {
  required String id,
  required String name,
}) => showContextCard<void>(
  context,
  width: 520,
  builder: (_) => Consumer(
    builder: (context, ref, _) {
      final all = ref.watch(chatBackgroundsProvider);
      final controller = ref.read(chatBackgroundsProvider.notifier);
      return ContextCardSurface(
        padding: const EdgeInsets.all(14),
        child: Column(
          key: const Key('room_background_card'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text(
              l10n.backgroundName(name),
              style: context.text.messageBody.copyWith(
                color: context.colors.textHeader,
                fontWeight: FontWeight.w600,
              ),
            ),
            ChatBackgroundPicker(
              value: all.overrides[id],
              fallback: all.global,
              onChanged: (background) => controller.setFor(id, background),
              onReset: () => controller.setFor(id, null),
            ),
          ],
        ),
      );
    },
  ),
);
