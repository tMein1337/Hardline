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
import '../../rooms/room_cards_open.dart';
import '../../shell/floating/floating_card.dart';
import '../attachments/attachment_picker_source.dart';
import 'chat_background.dart';
import '../../../l10n/l10n.dart';

const _kTileWidth = 88.0;
const _kTileGap = 8.0;
const _kCardPadding = 14.0;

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
    this.stackDim = false,
  });

  final ChatBackground? value;

  /// What is shown when [value] is null.
  final ChatBackground fallback;
  final ValueChanged<ChatBackground> onChanged;
  final VoidCallback? onReset;
  final bool showDim;

  /// The dim's name above its slider, where there is no room beside it.
  final bool stackDim;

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
          spacing: _kTileGap,
          runSpacing: _kTileGap,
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
          ChatBackgroundDim(
            value: shown,
            onChanged: onChanged,
            stacked: stackDim,
          ),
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
    this.stacked = false,
  });

  final ChatBackground value;
  final ValueChanged<ChatBackground> onChanged;

  /// The name above the slider, as on a phone.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final percent = '${(value.dim * 100).round()}%';
    final stacked = this.stacked || isPhoneLayout(context);
    final label = Text(l10n.dimBackground, style: context.text.messageBody);
    final row = Row(
      children: [
        if (!stacked) SizedBox(width: 120, child: label),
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
    // No width for a label column: the label goes on top.
    return stacked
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
        width: _kTileWidth,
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

/// The room or space whose background card is open, so its row can stay
/// highlighted meanwhile. Null when none is.
class BackgroundCardRoom extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? id) {
    if (ref.mounted) state = id;
  }
}

final backgroundCardRoomProvider =
    NotifierProvider<BackgroundCardRoom, String?>(BackgroundCardRoom.new);

/// A card to give one room or space its own background.
///
/// It opens beside the card that [context], the room's row, is in: not at the
/// mouse, which is on the menu entry by now, away from the room.
Future<void> showRoomBackgroundCard(
  BuildContext context, {
  required String id,
  required String name,
}) async {
  final open = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(backgroundCardRoomProvider.notifier);
  open.set(id);
  try {
    await whileRoomCardOpen(
      context,
      () => showContextCard<void>(
        context,
        // Three tiles in a row.
        width: 3 * _kTileWidth + 2 * _kTileGap + 2 * _kCardPadding,
        beside: rowInFloatingCard(context),
        builder: (_) => _RoomBackgroundCard(id: id, name: name),
      ),
    );
  } finally {
    open.set(null);
  }
}

class _RoomBackgroundCard extends ConsumerWidget {
  const _RoomBackgroundCard({required this.id, required this.name});

  final String id;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(chatBackgroundsProvider);
    final controller = ref.read(chatBackgroundsProvider.notifier);
    return ContextCardSurface(
      padding: const EdgeInsets.all(_kCardPadding),
      child: SingleChildScrollView(
        child: Column(
          key: const Key('room_background_card'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text(
              l10n.backgroundName(name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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
              stackDim: true,
            ),
          ],
        ),
      ),
    );
  }
}
