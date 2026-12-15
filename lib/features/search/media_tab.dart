// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/avatar_uri_provider.dart';
import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../chat/widgets/attachment_image.dart';
import '../common/hoverable.dart';
import '../shell/selection_providers.dart';
import 'search_engine.dart';
import 'search_index.dart';
import 'search_indexer.dart';
import 'search_query.dart';
import 'search_text.dart';
import '../../l10n/l10n.dart';

/// What the media tab lists.
enum MediaKind {
  photos,
  files,
  links;

  const MediaKind();

  String get label => switch (this) {
    MediaKind.photos => l10n.photos,
    MediaKind.files => l10n.files,
    MediaKind.links => l10n.links,
  };
}

/// Most entries the media tab lists at once.
const kMediaTabMax = 60;

/// The open room's photos, files and links, newest first.
///
/// Shares the search: the same index, the same words and filters as the
/// search card, with `in:` fixed to the open room and `has:` to the chosen
/// kind.
class MediaTab extends ConsumerStatefulWidget {
  const MediaTab({super.key});

  @override
  ConsumerState<MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends ConsumerState<MediaTab> {
  MediaKind _kind = MediaKind.photos;
  String _words = '';

  @override
  Widget build(BuildContext context) {
    final roomId = ref.watch(selectedRoomIdProvider);
    final index = ref.watch(searchIndexProvider).value;
    // Rebuilt as the index grows, so a photo sent a moment ago shows up.
    ref.watch(searchIndexerProvider.select((s) => s.messages));
    final text = context.text;

    if (roomId == null) {
      return Center(child: Text(l10n.noRoomOpen, style: text.timestamp));
    }

    var query = SearchQuery.parse(_words, complete: true);
    if (_kind == MediaKind.links) {
      query = query.withFilter(const HasFilter(SearchHas.link));
    }
    final kinds = switch (_kind) {
      MediaKind.photos => {IndexedKind.image, IndexedKind.video},
      MediaKind.files => {IndexedKind.file},
      MediaKind.links => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: Row(
            children: [
              for (final kind in MediaKind.values)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: _KindChip(
                    key: Key('media_kind_${kind.name}'),
                    label: kind.label,
                    selected: kind == _kind,
                    onTap: () => setState(() => _kind = kind),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: TextField(
            key: const Key('media_search'),
            onChanged: (value) => setState(() => _words = value),
            style: text.messageBody,
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 16),
              prefixIconConstraints: const BoxConstraints(minWidth: 28),
              hintText: l10n.searchMediaKind(_kind.name),
              border: InputBorder.none,
            ),
          ),
        ),
        Expanded(
          child: index == null
              ? Center(
                  child: Text(l10n.needsSearchIndex, style: text.timestamp),
                )
              : FutureBuilder<List<IndexHit>>(
                  future: index.search(
                    query,
                    roomIds: {roomId},
                    kinds: kinds,
                    limit: kMediaTabMax,
                  ),
                  builder: (context, snapshot) {
                    final hits = snapshot.data ?? const <IndexHit>[];
                    if (hits.isEmpty) {
                      return Center(
                        child: Text(
                          snapshot.connectionState == ConnectionState.done
                              ? l10n.noMediaKindYet(_kind.name)
                              : '',
                          key: const Key('media_empty'),
                          style: text.timestamp,
                        ),
                      );
                    }
                    final client = ref.read(clientProvider);
                    final results = messageResults(client, hits);
                    if (_kind == MediaKind.photos) {
                      return GridView.count(
                        crossAxisCount: 3,
                        mainAxisSpacing: 4,
                        crossAxisSpacing: 4,
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                        children: [
                          for (final r in results) _PhotoTile(result: r),
                        ],
                      );
                    }
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                      children: [
                        for (final r in results)
                          _MediaRow(result: r, link: _kind == MediaKind.links),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _KindChip extends StatelessWidget {
  const _KindChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: selected
              ? colors.cardSelected
              : hovered
              ? colors.listItemHover
              : null,
          shape: context.shapes.row(),
        ),
        child: Text(
          label,
          style: context.text.timestamp.copyWith(
            color: selected || hovered ? colors.textPrimary : colors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _PhotoTile extends ConsumerStatefulWidget {
  const _PhotoTile({required this.result});

  final MessageResult result;

  @override
  ConsumerState<_PhotoTile> createState() => _PhotoTileState();
}

class _PhotoTileState extends ConsumerState<_PhotoTile> {
  late final Future<ImageProvider?> _image = _load();

  Future<ImageProvider?> _load() async {
    final message = widget.result.message;
    final room = ref.read(clientProvider).getRoomById(message.roomId);
    final Event? event = await room?.getEventById(message.eventId);
    if (event == null) return null;
    return resolveAttachmentImage(
      event,
      headers: ref.read(mediaRequestHeaders),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final message = widget.result.message;
    return Hoverable(
      key: Key('media_photo_${message.eventId}'),
      onTap: () => jumpToMessage(ref, message.roomId, message.eventId),
      builder: (context, hovered) => ClipPath(
        clipper: ShapeBorderClipper(shape: context.shapes.row()),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: colors.listItemHover),
            FutureBuilder<ImageProvider?>(
              future: _image,
              builder: (context, snapshot) => snapshot.data == null
                  ? Icon(Icons.image_outlined, color: colors.textFaint)
                  : Image(image: snapshot.data!, fit: BoxFit.cover),
            ),
            if (message.kind == IndexedKind.video)
              Center(
                child: Icon(
                  Icons.play_circle_outline,
                  color: colors.textPrimary,
                  size: 26,
                ),
              ),
            if (hovered) ColoredBox(color: colors.scrim.withValues(alpha: 0.2)),
          ],
        ),
      ),
    );
  }
}

class _MediaRow extends ConsumerWidget {
  const _MediaRow({required this.result, required this.link});

  final MessageResult result;
  final bool link;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final text = context.text;
    final message = result.message;
    return Hoverable(
      key: Key('media_row_${message.eventId}'),
      onTap: () => jumpToMessage(ref, message.roomId, message.eventId),
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: context.shapes.row(),
        ),
        child: Row(
          children: [
            Icon(
              link
                  ? Icons.link
                  : message.kind == IndexedKind.video
                  ? Icons.movie_outlined
                  : Icons.description_outlined,
              size: 18,
              color: colors.textMuted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    link ? _firstLink(message.body) : message.body,
                    style: text.messageBody,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${result.senderName} · ${searchDate(message.timestamp)}',
                    style: text.timestamp,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _firstLink(String body) =>
      RegExp(r'https?://\S+').firstMatch(body)?[0] ?? body;
}
