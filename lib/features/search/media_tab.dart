// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../core/matrix/key_backup.dart';
import '../../core/matrix/avatar_uri_provider.dart';
import '../../core/providers/injected_providers.dart';
import '../people/encryption_down.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../chat/widgets/attachment_image.dart';
import '../common/hoverable.dart';
import '../shell/split_view.dart';
import 'search_engine.dart';
import 'search_index.dart';
import 'search_indexer.dart';
import 'search_query.dart';
import 'search_text.dart';
import '../../l10n/l10n.dart';
import '../common/emoji_text.dart';

/// Server pages the media tab may still load on its own, per room. See
/// `_MediaTabState._burst`.
final mediaHistoryBudgetProvider = Provider<Map<String, int>>((ref) {
  ref.watch(clientProvider);
  return {};
});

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

/// How many more entries the media tab lists each time it reaches the end.
const kMediaTabMax = 60;

/// Pages of server history the media tab loads on its own in one go before
/// it waits for a click on "Load older messages". Keeps a large room with
/// few photos from being downloaded whole just by opening the tab.
const kMediaHistoryBurst = 12;

/// The open room's photos, files and links, newest first.
///
/// Shares the search: the same index, the same words and filters as the
/// search card, with `in:` fixed to the open room and `has:` to the chosen
/// kind. The index only holds what the app has seen, so at the end of the
/// list the tab fetches older history of the room from the server.
class MediaTab extends ConsumerStatefulWidget {
  const MediaTab({super.key});

  @override
  ConsumerState<MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends ConsumerState<MediaTab> {
  MediaKind _kind = MediaKind.photos;
  String _words = '';
  int _limit = kMediaTabMax;

  /// The room the history state below is about.
  String? _historyRoom;

  /// Counts room switches; a load started before one leaves the state alone.
  int _historyRun = 0;

  /// False once the server has nothing older for [_historyRoom].
  bool _moreHistory = true;
  bool _loading = false;

  /// Set when the index could not take older history (not ready, or
  /// switched off): the indexer state then, so the tab tries again only
  /// once that state changes.
  IndexerState? _waitingOn;

  /// Server pages left in the open room before the tab stops and offers a
  /// button. Kept outside the widget, so reopening the tab does not refill
  /// it, and not refilled when the indexer starts the room over either (a
  /// busy room does that on every gap): only a click does.
  int get _burst =>
      ref.read(mediaHistoryBudgetProvider)[_historyRoom] ?? kMediaHistoryBurst;
  set _burst(int pages) {
    if (_historyRoom case final room?) {
      ref.read(mediaHistoryBudgetProvider)[room] = pages;
    }
  }

  /// [SearchIndexer.historyEpoch] of the open room, last seen.
  int? _seenEpoch;

  void _resetFor(String roomId) {
    if (_historyRoom == roomId) return;
    _historyRoom = roomId;
    _forgetLoads();
    _limit = kMediaTabMax;
    _atEnd = false;
  }

  /// Leaves loads in flight without a say, and asks the indexer afresh.
  void _forgetLoads() {
    _historyRun++;
    _moreHistory = true;
    _loading = false;
    _waitingOn = null;
  }

  /// Whether the list is scrolled to (near) its end.
  bool _atEnd = false;

  bool _scrolled(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return false;
    final atEnd = metrics.extentAfter < 300;
    if (atEnd != _atEnd) setState(() => _atEnd = atEnd);
    return false;
  }

  /// Whether older history may still turn up, now or later.
  bool get _canLoad => _moreHistory && _waitingOn == null;

  /// The end of the list is in view with [shown] of at most [_limit] entries.
  void _reachedEnd(String roomId, int shown) {
    if (shown >= _limit) {
      // The index has more than is listed; list more.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _historyRoom == roomId && shown >= _limit) {
          setState(() => _limit += kMediaTabMax);
        }
      });
      return;
    }
    if (_canLoad && !_loading && _burst > 0) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_loadOlder(roomId)),
      );
    }
  }

  Future<void> _loadOlder(String roomId) async {
    if (!mounted || _loading || _historyRoom != roomId || !_canLoad) {
      return;
    }
    final run = _historyRun;
    setState(() {
      _loading = true;
      _burst--;
    });
    final indexerBefore = ref.read(searchIndexerProvider);
    final notifier = ref.read(searchIndexerProvider.notifier);
    final epochBefore = notifier.historyEpoch(roomId);
    bool? more;
    var failed = false;
    try {
      more = await ref.read(loadOlderMediaProvider)(roomId);
    } catch (error) {
      // Offline or refused: stop here, the button tries again.
      debugPrint('media tab: older history of $roomId: $error');
      failed = true;
    }
    if (!mounted || run != _historyRun) return;
    setState(() {
      _loading = false;
      if (failed) {
        _burst = 0;
      } else if (more == null) {
        // Nothing was asked of the server: no page spent.
        _burst++;
        _waitingOn = indexerBefore;
      } else {
        // A reset or gap meanwhile: there may be more than this load saw.
        _moreHistory = more || notifier.historyEpoch(roomId) != epochBefore;
      }
    });
  }

  void _loadOlderByHand(String roomId) {
    setState(() => _burst = kMediaHistoryBurst);
    unawaited(_loadOlder(roomId));
  }

  @override
  Widget build(BuildContext context) {
    final roomId = ref.watch(activeRoomIdProvider);
    final index = ref.watch(searchIndexProvider).value;
    // Rebuilt as the index grows, so a photo sent a moment ago shows up.
    final indexer = ref.watch(searchIndexerProvider);
    if (_waitingOn != null && !identical(_waitingOn, indexer)) {
      // Switched on, or ready now: worth asking again.
      _waitingOn = null;
    }
    if (roomId != null) {
      final epoch = ref
          .read(searchIndexerProvider.notifier)
          .historyEpoch(roomId);
      if (_historyRoom == roomId && _seenEpoch != epoch) {
        // The indexer forgot how far it got in this room (index cleared), or
        // a gap gave it newer history to fill in: the start of the room seen
        // before may no longer be. A load still running stays: the indexer
        // would only hand back the same one.
        _moreHistory = true;
        _waitingOn = null;
      }
      _seenEpoch = epoch;
    }
    final text = context.text;

    if (roomId == null) {
      return Center(child: Text(l10n.noRoomOpen, style: text.timestamp));
    }
    _resetFor(roomId);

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
                    onTap: () => setState(() {
                      _kind = kind;
                      _limit = kMediaTabMax;
                      _atEnd = false;
                    }),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: TextField(
            key: const Key('media_search'),
            onChanged: (value) => setState(() {
              _words = value;
              _limit = kMediaTabMax;
              _atEnd = false;
            }),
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
                    limit: _limit,
                  ),
                  builder: (context, snapshot) {
                    final done =
                        snapshot.connectionState == ConnectionState.done;
                    final hits = snapshot.data ?? const <IndexHit>[];
                    final footer = _HistoryFooter(
                      loading: _loading || (_canLoad && _burst > 0),
                      more: _canLoad,
                      onLoad: () => _loadOlderByHand(roomId),
                    );
                    if (hits.isEmpty) {
                      if (done) _reachedEnd(roomId, 0);
                      if (done && !_canLoad && !_loading) {
                        return Center(
                          child: Text(
                            l10n.noMediaKindYet(_kind.name),
                            key: const Key('media_empty'),
                            style: text.timestamp,
                          ),
                        );
                      }
                      return Center(child: done ? footer : null);
                    }
                    final client = ref.read(clientProvider);
                    final results = messageResults(client, hits);
                    if (done && _atEnd) _reachedEnd(roomId, hits.length);
                    final end = hits.length >= _limit
                        ? const SizedBox(height: 1)
                        : footer;

                    // A new scroll position for each list, so a short one
                    // reports its metrics (and so its end) afresh.
                    final listKey = ValueKey((roomId, _kind, _words));
                    final Widget list;
                    if (_kind == MediaKind.photos) {
                      list = CustomScrollView(
                        key: listKey,
                        slivers: [
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                            sliver: SliverGrid.count(
                              crossAxisCount: 3,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                              children: [
                                for (final r in results) _PhotoTile(result: r),
                              ],
                            ),
                          ),
                          SliverToBoxAdapter(child: end),
                          const SliverPadding(
                            padding: EdgeInsets.only(bottom: 10),
                          ),
                        ],
                      );
                    } else {
                      list = ListView(
                        key: listKey,
                        padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
                        children: [
                          for (final r in results)
                            _MediaRow(
                              result: r,
                              link: _kind == MediaKind.links,
                            ),
                          end,
                        ],
                      );
                    }
                    // Scrolled near the end, or a list too short to scroll.
                    return NotificationListener<ScrollMetricsNotification>(
                      onNotification: (n) => _scrolled(n.metrics),
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) => _scrolled(n.metrics),
                        child: list,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// The end of the list: a spinner while older history loads, a button once
/// the tab stopped loading on its own, nothing at the start of the room.
class _HistoryFooter extends StatelessWidget {
  const _HistoryFooter({
    required this.loading,
    required this.more,
    required this.onLoad,
  });

  final bool loading;
  final bool more;
  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    if (!more) return const SizedBox(height: 1);
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: loading
            ? SizedBox.square(
                key: const Key('media_history_loading'),
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.textMuted,
                ),
              )
            : TextButton(
                key: const Key('media_history_more'),
                onPressed: onLoad,
                child: Text(l10n.loadOlderMessages),
              ),
      ),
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
  late Future<ImageProvider?> _image = _load();

  Future<ImageProvider?> _load() async {
    final message = widget.result.message;
    final room = ref.read(clientProvider).getRoomById(message.roomId);
    // Photos from server history are not in the store: the indexer kept
    // them, which saves one request per tile.
    final Event? event =
        ref
            .read(searchIndexerProvider.notifier)
            .historyEvent(message.roomId, message.eventId) ??
        await room?.getEventById(message.eventId);
    if (event == null) return null;
    return resolveAttachmentImage(
      await readableEvent(event),
      headers: ref.read(mediaRequestHeaders),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final message = widget.result.message;
    // It could not be decrypted before.
    ref.listen(encryptionDownProvider(message.roomId), (_, down) {
      if (down) return;
      setState(() {
        _image = _load();
      });
    });
    return Hoverable(
      key: Key('media_photo_${message.eventId}'),
      // Deep: the tab lists messages from far back in the room.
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
      // Deep: the tab lists messages from far back in the room.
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
                  EmojiText(
                    link ? _firstLink(message.body) : message.body,
                    style: text.messageBody,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  EmojiText(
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
