// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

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
/// [value] null means "as everywhere else" — only offered with an [id], for a
/// room or space.
class ChatBackgroundPicker extends ConsumerWidget {
  const ChatBackgroundPicker({
    super.key,
    this.id,
    required this.value,
    required this.fallback,
    this.showDim = true,
    this.stackDim = false,
  });

  /// The room or space to choose for; null for everywhere.
  final String? id;
  final ChatBackground? value;

  /// What is shown when [value] is null.
  final ChatBackground fallback;
  final bool showDim;

  /// The dim's name above its slider, where there is no room beside it.
  final bool stackDim;

  Future<void> _addImage(ChatBackgroundsController controller) async {
    final path = await pickImagePath();
    if (path == null) return;
    // The dialog may have been open while another window added some.
    await controller.refresh();
    controller
      ..addImage(path)
      ..choose(id, ChatBackdrop.image, imagePath: path, fresh: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shown = value ?? fallback;
    final controller = ref.read(chatBackgroundsProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Wrap(
          spacing: _kTileGap,
          runSpacing: _kTileGap,
          children: [
            if (id case final id?)
              _Tile(
                key: const Key('chat_background_default'),
                label: l10n.defaultLabel,
                selected: value == null,
                onTap: () => controller.reset(id),
                child: ChatBackdropView(
                  background: fallback,
                  base: colors.timelineBackground,
                  light: colors.hasDarkText,
                ),
              ),
            for (final kind in ChatBackdrop.values)
              if (kind != ChatBackdrop.image)
                _Tile(
                  key: Key('chat_background_${kind.name}'),
                  label: kind.label,
                  selected: value != null && shown.kind == kind,
                  onTap: () => controller.choose(id, kind),
                  child: ChatBackdropView(
                    background: shown.copyWith(kind: kind, dim: 0),
                    base: colors.timelineBackground,
                    light: colors.hasDarkText,
                  ),
                ),
            // A picked image is kept by its path, and a browser hands out
            // only a `blob:` address that is gone after a reload.
            if (!kIsWeb)
              _Tile(
                key: const Key('chat_background_image'),
                label: l10n.image2,
                selected: false,
                onTap: () => unawaited(_addImage(controller)),
                child: Center(
                  child: Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 20,
                    color: colors.textMuted,
                  ),
                ),
              ),
          ],
        ),
        if (!kIsWeb)
          _YourImages(
            selected: value?.kind == ChatBackdrop.image
                ? value?.imagePath
                : null,
            onSelected: (path) =>
                controller.choose(id, ChatBackdrop.image, imagePath: path),
          ),
        if (showDim && value != null && shown.kind != ChatBackdrop.none)
          ChatBackgroundDim(id: id, value: shown, stacked: stackDim),
      ],
    );
  }
}

/// The dim slider on its own, for where it sits behind a "more" row.
class ChatBackgroundDim extends ConsumerWidget {
  const ChatBackgroundDim({
    super.key,
    this.id,
    required this.value,
    this.stacked = false,
  });

  /// The room or space it is for; null for everywhere.
  final String? id;
  final ChatBackground value;

  /// The name above the slider, as on a phone.
  final bool stacked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = value.imagePath;
    final shown = value.shownDim(
      light: context.colors.hasDarkText,
      imageBrightness: path == null || value.dim != null
          ? null
          : ref.watch(imageBrightnessProvider(path)).value,
    );
    final percent = '${(shown * 100).round()}%';
    final stacked = this.stacked || isPhoneLayout(context);
    final label = Text(l10n.dimBackground, style: context.text.messageBody);
    final row = Row(
      children: [
        if (!stacked) SizedBox(width: 120, child: label),
        Expanded(
          child: Slider(
            key: const Key('chat_background_dim'),
            value: shown,
            max: ChatBackground.maxDim,
            divisions: 16,
            label: percent,
            onChanged: (dim) =>
                ref.read(chatBackgroundsProvider.notifier).setDim(id, dim),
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
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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

/// The pictures added so far, the same ones wherever a background is chosen.
/// More than two rows scroll in place, with half a row showing there is more.
class _YourImages extends ConsumerStatefulWidget {
  const _YourImages({required this.selected, required this.onSelected});

  final String? selected;
  final ValueChanged<String> onSelected;

  @override
  ConsumerState<_YourImages> createState() => _YourImagesState();
}

class _YourImagesState extends ConsumerState<_YourImages> {
  static const _tileHeight = 60.0;
  static const _step = _tileHeight + _kTileGap;
  static const _maxHeight = _step * 2 + _tileHeight / 2;

  ScrollController? _scroll;

  /// The ones removed since this opened, for Undo: the last one first back.
  final _removed = <RemovedImage>[];

  /// Another window can only have changed the list while it was in front.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _refresh();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  void _refresh() =>
      unawaited(ref.read(chatBackgroundsProvider.notifier).refresh());

  @override
  void dispose() {
    _lifecycle.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  /// Opens with the chosen picture in view.
  ScrollController _controller(List<String> images, int perRow, double max) {
    final selected = widget.selected;
    final index = selected == null ? -1 : images.indexOf(selected);
    final offset = index < 0 ? 0.0 : (index ~/ perRow - 1) * _step;
    return _scroll ??= ScrollController(
      initialScrollOffset: offset.clamp(0.0, max),
    );
  }

  @override
  Widget build(BuildContext context) {
    final images = ref.watch(chatBackgroundsProvider.select((b) => b.images));
    final controller = ref.read(chatBackgroundsProvider.notifier);
    // One that has been added again needs no Undo.
    _removed.removeWhere((removed) => images.contains(removed.path));
    if (images.isEmpty && _removed.isEmpty) return const SizedBox.shrink();
    final muted = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
    );

    return Column(
      key: const Key('your_images'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        SizedBox(
          height: 28,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.yourImages,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.messageBody.copyWith(
                    color: context.colors.textHeader,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_removed.isEmpty)
                Text('${images.length}', style: muted)
              else ...[
                Text(l10n.imageRemoved, style: muted),
                const SizedBox(width: 4),
                TextButton(
                  key: const Key('your_images_undo'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () =>
                      controller.restoreImage(_removed.removeLast()),
                  child: Text(l10n.undo),
                ),
              ],
            ],
          ),
        ),
        if (images.isNotEmpty)
          LayoutBuilder(
            builder: (context, constraints) {
              final perRow =
                  ((constraints.maxWidth + _kTileGap) /
                          (_kTileWidth + _kTileGap))
                      .floor()
                      .clamp(1, 1000);
              final rows = (images.length / perRow).ceil();
              final full = rows * _step - _kTileGap;
              final height = rows > 2 ? _maxHeight : full;
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                  width: perRow * (_kTileWidth + _kTileGap) - _kTileGap,
                  height: height,
                  // A scrollbar would lie over the last column and take the
                  // clicks on its crosses.
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: GridView.builder(
                      controller: _controller(images, perRow, full - height),
                      padding: EdgeInsets.zero,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: perRow,
                        mainAxisExtent: _tileHeight,
                        mainAxisSpacing: _kTileGap,
                        crossAxisSpacing: _kTileGap,
                      ),
                      itemCount: images.length,
                      itemBuilder: (context, index) {
                        final path = images[index];
                        return _ImageTile(
                          key: Key('your_image_$path'),
                          path: path,
                          selected: path == widget.selected,
                          onTap: () => widget.onSelected(path),
                          onRemove: () {
                            if (controller.removeImage(path) case final gone?) {
                              _removed.add(gone);
                            }
                          },
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// One of the added pictures, with a cross on hover to take it off the list.
class _ImageTile extends StatelessWidget {
  const _ImageTile({
    super.key,
    required this.path,
    required this.selected,
    required this.onTap,
    required this.onRemove,
  });

  final String path;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => Stack(
        fit: StackFit.expand,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 120),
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
            child: ClipPath(
              clipper: ShapeBorderClipper(shape: shapes.rounded(8)),
              child: Image.file(
                File(path),
                fit: BoxFit.cover,
                // Photos are far larger than the tile.
                cacheWidth:
                    (_kTileWidth * MediaQuery.devicePixelRatioOf(context))
                        .ceil(),
                errorBuilder: (context, _, _) => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.hide_image_outlined,
                        size: 18,
                        color: colors.textMuted,
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          l10n.fileMissing,
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Nothing hovers on a phone.
          if (hovered || isPhoneLayout(context))
            Positioned(
              top: 0,
              right: 0,
              child: Semantics(
                button: true,
                label: l10n.removeImage,
                child: GestureDetector(
                  key: Key('remove_image_$path'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onRemove,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: ShapeDecoration(
                      color: colors.textHeader,
                      shape: const CircleBorder(),
                    ),
                    child: Icon(
                      Icons.close,
                      size: 14,
                      color: colors.menuSurface.withValues(alpha: 1),
                    ),
                  ),
                ),
              ),
            ),
        ],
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
/// It opens beside the card that [row], the room's entry, is in: not at the
/// mouse, which is on the menu entry by now, away from the room. Without a
/// [row] on screen it does open at the mouse.
Future<void> showRoomBackgroundCard(
  BuildContext context, {
  required String id,
  required String name,
  BuildContext? row,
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
        beside: row != null && row.mounted ? rowInFloatingCard(row) : null,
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
              id: id,
              value: all.overrides[id],
              fallback: all.global,
              stackDim: true,
            ),
          ],
        ),
      ),
    );
  }
}
