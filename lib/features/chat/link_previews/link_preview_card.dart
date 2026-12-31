// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/plain_sends.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mxc_image.dart';
import '../message_links.dart';
import '../widgets/attachment_card.dart';
import '../widgets/message_link_opener.dart';
import '../widgets/reply_preview.dart';
import 'link_preview.dart';
import 'preview_image.dart';
import 'link_preview_prefs.dart';
import 'template_card_view.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// The web links of a message that could get a preview, in order, once each.
List<Uri> previewableLinks(String body) {
  final seen = <Uri>{};
  return [
    for (final span in splitBodyLinks(body))
      if (span.target case final url?)
        if ({'http', 'https'}.contains(url.scheme) &&
            parseMatrixTo(url) == null &&
            seen.add(url))
          url,
  ];
}

/// Changes when a sync is through, and the rooms may be known.
final _syncedProvider = StreamProvider.autoDispose(
  (ref) => ref
      .watch(clientProvider)
      .onSyncStatus
      .stream
      .where((update) => update.status == SyncStatus.finished),
);

/// The previews under a message in the floating layouts: the first link's,
/// and a line to show the rest. Closing one with × hides them for this
/// message on this computer.
class LinkPreviews extends ConsumerStatefulWidget {
  const LinkPreviews({super.key, required this.event});

  final Event event;

  @override
  ConsumerState<LinkPreviews> createState() => _LinkPreviewsState();
}

class _LinkPreviewsState extends ConsumerState<LinkPreviews> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final prefs = ref.watch(linkPreviewPrefsProvider);
    final encrypted = event.room.encrypted;
    // Either setting could be the wrong one.
    if (!encrypted && event.room.mayBeEncrypted) {
      ref.watch(_syncedProvider);
      return const SizedBox.shrink();
    }
    if (prefs.sourceFor(encrypted: encrypted) == PreviewSource.off) {
      return const SizedBox.shrink();
    }
    if (prefs.hidden.contains(event.eventId)) return const SizedBox.shrink();
    final links = previewableLinks(editableText(event));
    if (links.isEmpty) return const SizedBox.shrink();

    final shown = _all ? links : links.take(1).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final url in shown)
          _PreviewSlot(
            url: url,
            encrypted: encrypted,
            onClose: () =>
                ref.read(linkPreviewPrefsProvider.notifier).hide(event.eventId),
          ),
        if (links.length > 1 && !_all)
          Hoverable(
            key: Key('link_previews_more_${event.eventId}'),
            onTap: () => setState(() => _all = true),
            builder: (context, hovered) => Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.showLinksCountLinkPreviews(links.length),
                style: context.text.timestamp.copyWith(
                  color: hovered
                      ? context.colors.textHeader
                      : context.colors.textMuted,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PreviewSlot extends ConsumerWidget {
  const _PreviewSlot({
    required this.url,
    required this.encrypted,
    required this.onClose,
  });

  final Uri url;
  final bool encrypted;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref
        .watch(
          linkPreviewProvider(LinkPreviewRequest(url, encrypted: encrypted)),
        )
        .value;
    // Nothing while loading or when there is no preview: a message with a
    // link and no card is the ordinary case, not a failure worth a line.
    if (preview == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LinkPreviewCard(preview: preview, onClose: onClose),
    );
  }
}

class LinkPreviewCard extends ConsumerWidget {
  const LinkPreviewCard({
    super.key,
    required this.preview,
    required this.onClose,
  });

  final LinkPreview preview;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final card = preview.card;
    final side = card == null ? null : sideThumbnail(card);
    final image = card == null ? preview.image : side?.image;
    final edge = card?.edge == null
        ? colors.textLink
        : templateColor(context, card!.edge!);
    final shape = shapes.rounded(
      shapes.rowRadius + 4,
      BorderSide(color: colors.attachmentCardBorder),
    );

    Widget? picture;
    if (image != null) {
      picture = SizedBox(
        width: 88,
        height: 88,
        child: image.scheme == 'mxc'
            ? MxcThumbnail(mxc: image.toString(), size: 88)
            : PreviewNetworkImage(
                url: image,
                fallback: const SizedBox.shrink(),
              ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kFileCardMaxWidth),
      child: Hoverable(
        key: Key('link_preview_${preview.url}'),
        onTap: () => unawaited(openMessageLink(context, ref, preview.url)),
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          decoration: ShapeDecoration(
            color: hovered ? colors.listItemHover : colors.attachmentCard,
            shape: shape,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 3,
                height: 44,
                margin: const EdgeInsets.only(right: 10, top: 2),
                decoration: BoxDecoration(
                  color: edge,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: card != null
                    ? TemplateCardBody(card: card)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 2,
                        children: [
                          EmojiText(
                            preview.siteName ?? preview.url.host,
                            style: context.text.timestamp.copyWith(
                              color: colors.textMuted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (preview.title case final title?)
                            EmojiText(
                              title,
                              style: context.text.messageBody.copyWith(
                                color: colors.textLink,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (preview.description case final description?)
                            EmojiText(
                              description,
                              style: context.text.timestamp.copyWith(
                                color: colors.textPrimary,
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
              ),
              if (picture != null) ...[
                const SizedBox(width: 10),
                ClipPath(
                  clipper: ShapeBorderClipper(shape: shapes.rounded(8)),
                  child: picture,
                ),
              ],
              IconButton(
                tooltip: l10n.hidePreviewsMessage,
                iconSize: 14,
                visualDensity: VisualDensity.compact,
                color: colors.textMuted,
                onPressed: onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
