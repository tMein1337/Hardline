// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../../../theme/palettes.dart';
import '../../../theme/theme_context.dart';
import '../../common/mxc_image.dart';
import 'preview_templates.dart';
import '../../common/bounded_image.dart';

/// What a colour named in a template looks like in the current theme.
Color templateColor(BuildContext context, TemplateColor color) {
  final colors = context.colors;
  return switch (color) {
    TemplateColor.green => colors.success,
    TemplateColor.red => colors.danger,
    TemplateColor.yellow => colors.warning,
    TemplateColor.purple => PreviewTemplateColors.purple,
    TemplateColor.blue => PreviewTemplateColors.blue,
    TemplateColor.accent => colors.accent,
    TemplateColor.muted => colors.textMuted,
    TemplateColor.link => colors.textLink,
    TemplateColor.text => colors.textPrimary,
  };
}

const _icons = <String, IconData>{
  'comment': Icons.chat_bubble_outline,
  'star': Icons.star_border,
  'fork': Icons.call_split,
  'eye': Icons.visibility_outlined,
  'download': Icons.download,
  'heart': Icons.favorite_border,
  'clock': Icons.schedule,
  'user': Icons.person_outline,
  'tag': Icons.sell_outlined,
  'issue': Icons.adjust,
  'check': Icons.check_circle_outline,
  'play': Icons.play_arrow,
};

/// A square thumbnail of [card], shown beside the text like the plain card.
ThumbnailBlock? sideThumbnail(TemplateCard card) =>
    card.blocks.whereType<ThumbnailBlock>().where((t) => !t.wide).firstOrNull;

/// The text column of a templated card (everything but a side thumbnail).
class TemplateCardBody extends StatelessWidget {
  const TemplateCardBody({super.key, required this.card});

  final TemplateCard card;

  @override
  Widget build(BuildContext context) {
    final side = sideThumbnail(card);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 3,
      children: [
        for (final block in card.blocks)
          if (!identical(block, side)) _block(context, block),
      ],
    );
  }

  Widget _block(BuildContext context, TemplateBlock block) {
    final colors = context.colors;
    final small = context.text.timestamp;
    switch (block) {
      case HeaderBlock(:final text):
        return Text(
          text,
          style: small.copyWith(color: colors.textMuted),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      case TitleBlock(:final text):
        return Text(
          text,
          style: context.text.messageBody.copyWith(
            color: colors.textLink,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );
      case TextBlock(:final text, :final lines, :final color):
        return Text(
          text,
          style: small.copyWith(
            color: color == null
                ? colors.textPrimary
                : templateColor(context, color),
          ),
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
        );
      case BadgeBlock(:final text, :final color):
        final tint = color == null
            ? colors.textMuted
            : templateColor(context, color);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: ShapeDecoration(
            color: tint.withValues(alpha: 0.18),
            shape: context.shapes.rounded(8),
          ),
          child: Text(
            text.isEmpty ? text : text[0].toUpperCase() + text.substring(1),
            style: small.copyWith(color: tint, fontWeight: FontWeight.w700),
          ),
        );
      case DiffBlock(:final added, :final removed):
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (added != null)
              Text(
                added,
                style: small.copyWith(
                  color: colors.success,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (removed != null)
              Text(
                removed,
                style: small.copyWith(
                  color: colors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        );
      case StatBlock(:final text, :final icon):
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 3,
          children: [
            if (_icons[icon] case final data?)
              Icon(data, size: 13, color: colors.textMuted),
            Text(text, style: small.copyWith(color: colors.textMuted)),
          ],
        );
      case RowBlock(:final items):
        return Wrap(
          spacing: 10,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [for (final item in items) _block(context, item)],
        );
      case ThumbnailBlock():
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: TemplateThumbnail(block: block),
        );
    }
  }
}

class TemplateThumbnail extends StatelessWidget {
  const TemplateThumbnail({super.key, required this.block});

  final ThumbnailBlock block;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final image = block.image;
    final picture = image.scheme == 'mxc'
        ? MxcThumbnail(mxc: image.toString(), size: block.wide ? 360 : 88)
        : Image(
            image: BoundedImage(NetworkImage(image.toString())),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => ColoredBox(color: colors.divider),
          );
    final content = Stack(
      fit: StackFit.expand,
      children: [
        picture,
        if (block.play)
          Center(
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: colors.scrim,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.play_arrow, color: colors.textHeader),
            ),
          ),
        if (block.corner case final corner?)
          Positioned(
            right: 6,
            bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: ShapeDecoration(
                color: colors.scrim,
                shape: context.shapes.rounded(4),
              ),
              child: Text(
                corner,
                style: context.text.timestamp.copyWith(
                  color: colors.textHeader,
                ),
              ),
            ),
          ),
      ],
    );
    return ClipPath(
      clipper: ShapeBorderClipper(shape: context.shapes.rounded(8)),
      child: block.wide
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: AspectRatio(aspectRatio: 16 / 9, child: content),
            )
          : SizedBox(width: 88, height: 88, child: content),
    );
  }
}
