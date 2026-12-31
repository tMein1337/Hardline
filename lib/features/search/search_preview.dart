// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Event;

import '../people/starting_chats.dart';
import '../rooms/widgets/room_avatar.dart';
import '../../core/matrix/key_backup.dart';
import '../../core/matrix/room_buckets.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/util/display_name.dart';
import '../../theme/theme_context.dart';
import '../activity/shared_rooms_provider.dart';
import '../chat/composer_target.dart';
import '../chat/highlight_provider.dart';
import '../chat/jump_answer.dart';
import '../chat/threads/thread_summary.dart';
import '../chat/widgets/message_composer.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../common/short_space.dart';
import '../people/plain_chat.dart';
import '../people/presence_provider.dart';
import '../voice/voice_participants_provider.dart';
import '../voice/widgets/stream_badges.dart';
import 'search_card.dart';
import 'search_engine.dart';
import 'search_index.dart';
import 'search_indexer.dart';
import 'search_query.dart';
import 'search_text.dart';
import '../../l10n/l10n.dart';
import '../common/emoji_text.dart';

/// The right half of the search card: what the chosen result is, before it is
/// opened.
///
/// It follows the selection, which follows the mouse, so moving down the
/// list is enough to read through the hits. Opening still takes a click or
/// Enter.
class SearchPreview extends StatelessWidget {
  const SearchPreview({
    super.key,
    required this.result,
    required this.words,
    required this.onAction,
    required this.onBack,
  });

  final SearchResult? result;
  final List<String> words;
  final ValueChanged<SearchAction> onAction;

  /// Back to the search field, from the composer.
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return switch (result) {
      null => Center(
        child: Text(
          l10n.nothingChosen,
          style: context.text.timestamp.copyWith(
            color: context.colors.textFaint,
          ),
        ),
      ),
      MessageResult() && final r => _MessagePreview(
        result: r,
        words: words,
        onAction: onAction,
      ),
      PersonResult() && final r => _PersonPreview(
        person: r,
        onAction: onAction,
      ),
      CallResult() && final r => _CallPreview(call: r, onAction: onAction),
      RoomResult() && final r => _RoomPreview(result: r, onAction: onAction),
    };
  }
}

/// The hit with the messages around it, and a composer that answers it.
class _MessagePreview extends ConsumerStatefulWidget {
  const _MessagePreview({
    required this.result,
    required this.words,
    required this.onAction,
  });

  final MessageResult result;
  final List<String> words;
  final ValueChanged<SearchAction> onAction;

  @override
  ConsumerState<_MessagePreview> createState() => _MessagePreviewState();
}

class _MessagePreviewState extends ConsumerState<_MessagePreview> {
  Future<List<IndexedMessage>>? _context;
  int _seen = -1;

  /// Kept for [dispose], which may not use `ref` any more.
  late final LiveComposers _live;

  /// [LiveComposers.touches] when this preview went away.
  int? _touchesAtClose;

  @override
  void initState() {
    super.initState();
    _live = ref.read(liveComposersProvider);
    ref.read(composerTargetsProvider.notifier).givenUp = null;
  }

  @override
  void dispose() {
    _touchesAtClose = _live.touches;
    super.dispose();
  }

  IndexedMessage get _message => widget.result.message;

  void _load() {
    _context = () async {
      if (widget.result.fromServer) return [_message];
      final index = await ref.read(searchIndexProvider.future);
      if (index == null) return [_message];
      return index.around(_message, before: 2, after: 3);
    }();
  }

  /// Replying is the default: the first time the composer is used, it answers
  /// the hit, unless a reply somebody chose, an edit or something written for
  /// another message is already in there.
  Future<void> _replyOnFocus(bool focused) async {
    if (!focused) return;
    final roomId = _message.roomId;
    final before = ref.read(composerTargetsProvider)[roomId];
    if (before?.event.eventId == _message.eventId) return;
    // Taken back here, and the focus is only back from a file dialog, say.
    if (before == null &&
        ref.read(composerTargetsProvider.notifier).givenUp ==
            _message.eventId) {
      return;
    }
    if (before != null && !(before is ReplyTarget && before.automatic)) return;
    // Asked before the message is fetched: what is typed here meanwhile is
    // meant for it, and never for the one answered before. That one was only
    // a suggestion, so it is not put back if this hit cannot be answered.
    if (before != null && unsentIn(ref, roomId)) return;
    // `ref` may be gone by the time the message is there.
    final providers = ProviderScope.containerOf(context, listen: false);
    final live = _live;
    final touches = live.touches;
    final targets = ref.read(composerTargetsProvider.notifier)..clear(roomId);
    final jumps = ref.read(highlightedEventProvider.notifier);
    final jumpsBefore = jumps.count;
    Event? event;
    try {
      final room = ref.read(clientProvider).getRoomById(roomId);
      event = await room?.getEventById(_message.eventId);
      if (event != null) event = await readableEvent(event);
    } catch (error) {
      debugPrint('search: could not fetch ${_message.eventId}: $error');
    }
    final jumped = jumps.count != jumpsBefore;
    if (jumped) {
      // Closing with a jump leaves the answer to that, except for what was
      // typed here before: it moves to the chat as unsent text, which the
      // jump does not touch.
      final typed = (_touchesAtClose ?? live.touches) != touches;
      // Typed or sent in the chat since: that is past this answer.
      final since = _touchesAtClose != null && _touchesAtClose != live.touches;
      if (!typed || since || jumps.lastEventId != _message.eventId) return;
      // The jump has opened the thread, with the caret there.
      if (event != null && isThreadReply(event)) return;
    } else if (!mounted) {
      return;
    }
    if (event == null || !canAnswer(event)) return;
    if (providers.read(composerTargetsProvider)[roomId] != null) return;
    targets.replyTo(event, automatic: true);
  }

  @override
  Widget build(BuildContext context) {
    // Reloaded when the index grows, so a reply sent from here shows up
    // under the hit.
    final count = ref.watch(searchIndexerProvider.select((s) => s.messages));
    if (count != _seen) {
      _seen = count;
      _load();
    }
    final colors = context.colors;
    final text = context.text;
    final r = widget.result;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: EmojiText(
                  '${r.place}  ·  ${searchDate(_message.timestamp)}',
                  style: text.username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _SmallButton(
                key: const Key('search_preview_jump'),
                label: l10n.jump2,
                onTap: () => widget.onAction(
                  JumpAction(_message.roomId, _message.eventId),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: MessagesAndComposer(
            messages: FutureBuilder<List<IndexedMessage>>(
              future: _context,
              builder: (context, snapshot) {
                final lines = snapshot.data ?? [_message];
                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  children: [
                    for (final line in lines)
                      _ContextLine(
                        message: line,
                        hit: line.eventId == _message.eventId,
                        words: widget.words,
                      ),
                  ],
                );
              },
            ),
            composer:
                ref.watch(
                  heldBackRoomsProvider.select(
                    (rooms) => rooms.contains(_message.roomId),
                  ),
                )
                ? const SizedBox.shrink()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Flexible(
                        child: Focus(
                          onFocusChange: (focused) =>
                              unawaited(_replyOnFocus(focused)),
                          skipTraversal: true,
                          canRequestFocus: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                            child: PlainChatNote(
                              roomId: _message.roomId,
                              composer: MessageComposer(
                                key: ValueKey(
                                  'search_composer_${_message.roomId}',
                                ),
                                roomId: _message.roomId,
                                roomName: r.roomName,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: Text(
                          l10n.enterSendsHereSearch,
                          style: text.timestamp.copyWith(
                            color: colors.textFaint,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _ContextLine extends ConsumerWidget {
  const _ContextLine({
    required this.message,
    required this.hit,
    required this.words,
  });

  final IndexedMessage message;
  final bool hit;
  final List<String> words;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final text = context.text;
    final room = ref.read(clientProvider).getRoomById(message.roomId);
    final user = room?.unsafeGetUserFromMemoryOrFallback(message.senderId);
    final name = displaySafeName(user?.calcDisplayname());

    return Opacity(
      opacity: hit ? 1 : 0.6,
      child: Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.all(8),
        decoration: ShapeDecoration(
          color: hit ? colors.listItemHover : null,
          shape: context.shapes.row(),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MxAvatar(
              name: name,
              seed: message.senderId,
              mxcUri: user?.avatarUrl?.toString(),
              size: 28,
              borderRadius: BorderRadius.circular(14),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: EmojiText(
                          name,
                          style: text.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        searchDate(message.timestamp),
                        style: text.timestamp,
                      ),
                    ],
                  ),
                  if (hit)
                    HitText(
                      markWords(message.body, words),
                      style: text.messageBody,
                    )
                  else
                    EmojiText(
                      message.body,
                      style: text.messageBody,
                      maxLines: 3,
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
}

/// Who someone is, whether they are in a call, and what they wrote lately
/// where you could already read it.
class _PersonPreview extends ConsumerWidget {
  const _PersonPreview({required this.person, required this.onAction});

  final PersonResult person;
  final ValueChanged<SearchAction> onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final text = context.text;
    final presence = ref.watch(presenceProvider(person.userId)).value;
    final (presenceText, presenceColor) = presenceLook(presence, colors);
    final common = ref.watch(sharedRoomsProvider(person.userId));
    final status = presence?.statusMsg;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            MxAvatar(
              name: person.displayName,
              seed: person.userId,
              mxcUri: person.avatarMxc,
              size: 56,
              borderRadius: BorderRadius.circular(28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EmojiText(
                    person.displayName,
                    style: text.title.copyWith(fontSize: text.sized(17)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(person.userId, style: text.timestamp),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: person.call != null
                              ? colors.voiceConnected
                              : presenceColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: EmojiText(
                          [
                            person.call != null ? l10n.call2 : presenceText,
                            if (status != null && status.isNotEmpty) status,
                          ].join(' · '),
                          style: text.timestamp,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (person.call case final call?) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: ShapeDecoration(
              color: colors.voiceConnected.withValues(alpha: 0.12),
              shape: context.shapes.row(),
            ),
            child: Row(
              children: [
                Icon(Icons.graphic_eq, size: 18, color: colors.voiceConnected),
                const SizedBox(width: 8),
                Expanded(
                  child: EmojiText(
                    call.name,
                    style: text.messageBody,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                JoinPill(
                  key: const Key('search_preview_join'),
                  onTap: () => onAction(JoinPersonCallAction(person)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(l10n.recentACTIVITY, style: _headStyle(context)),
        const SizedBox(height: 4),
        _RecentMessages(
          senderId: person.userId,
          onAction: onAction,
          emptyText: l10n.nothingIndexedThemYet,
        ),
        const SizedBox(height: 12),
        if (common.isNotEmpty)
          EmojiText(
            l10n.inCommonRooms(
              common.length > 4
                  ? '${common.take(4).join(l10n.listSeparator)} +${common.length - 4}'
                  : common.join(l10n.listSeparator),
            ),
            style: text.timestamp,
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            _SmallButton(
              key: const Key('search_preview_message'),
              label: l10n.message2,
              strong: true,
              onTap: () => onAction(MessagePersonAction(person)),
            ),
            const SizedBox(width: 8),
            _SmallButton(
              label: l10n.profile,
              onTap: () => onAction(ProfileAction(person)),
            ),
          ],
        ),
      ],
    );
  }
}

/// Who is in a call, and a way in.
class _CallPreview extends ConsumerWidget {
  const _CallPreview({required this.call, required this.onAction});

  final CallResult call;
  final ValueChanged<SearchAction> onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.text;
    final people = ref.watch(voiceParticipantsProvider(call.room.id)).items;
    final space = _spaceName(ref, call.room.id);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        EmojiText(
          call.room.name,
          style: text.title.copyWith(fontSize: text.sized(17)),
        ),
        EmojiText([?space, l10n.voiceRoom].join(' · '), style: text.timestamp),
        const SizedBox(height: 12),
        for (final p in people)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                MxAvatar(
                  name: p.displayName,
                  seed: p.userId,
                  mxcUri: p.avatarMxc,
                  size: 28,
                  borderRadius: BorderRadius.circular(14),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: EmojiText(
                    displaySafeName(p.displayName),
                    style: text.messageBody,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                StreamBadges(participant: p, unknown: true),
              ],
            ),
          ),
        if (people.any((p) => p.streams == null)) ...[
          const SizedBox(height: 8),
          Text(l10n.liveCAMShownPeople, style: text.timestamp),
        ],
        ...[
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: JoinPill(
              key: const Key('search_preview_join'),
              onTap: () => onAction(JoinCallAction(call)),
            ),
          ),
        ],
      ],
    );
  }
}

/// A room: what it is and what was said there lately.
class _RoomPreview extends ConsumerWidget {
  const _RoomPreview({required this.result, required this.onAction});

  final RoomResult result;
  final ValueChanged<SearchAction> onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = context.text;
    final room = ref.read(clientProvider).getRoomById(result.room.id);
    final topic = room?.topic ?? '';
    final members = room?.summary.mJoinedMemberCount;
    final space = _spaceName(ref, result.room.id);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            RoomAvatar(
              name: result.room.name,
              seed: result.room.id,
              mxcUri: result.room.avatarMxc,
              faces: result.room.faces,
              size: 44,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EmojiText(
                    result.room.name,
                    style: text.title.copyWith(fontSize: text.sized(17)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  EmojiText(
                    [
                      ?space,
                      if (members != null)
                        '$members ${members == 1 ? 'member' : 'members'}',
                      if (result.room.isEncrypted) 'encrypted',
                    ].join(' · '),
                    style: text.timestamp,
                  ),
                ],
              ),
            ),
            _SmallButton(
              label: l10n.open2,
              strong: true,
              onTap: () => onAction(OpenRoomAction(result.room.id)),
            ),
          ],
        ),
        if (topic.isNotEmpty) ...[
          const SizedBox(height: 10),
          EmojiText(topic, style: text.messageBody, maxLines: 4),
        ],
        const SizedBox(height: 16),
        Text(l10n.latest, style: _headStyle(context)),
        const SizedBox(height: 4),
        _RecentMessages(
          roomId: result.room.id,
          onAction: onAction,
          emptyText: l10n.nothingIndexedHereYet,
        ),
      ],
    );
  }
}

/// The last few indexed messages of a sender or a room.
class _RecentMessages extends ConsumerWidget {
  const _RecentMessages({
    this.senderId,
    this.roomId,
    required this.onAction,
    required this.emptyText,
  });

  final String? senderId;
  final String? roomId;
  final ValueChanged<SearchAction> onAction;
  final String emptyText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.read(clientProvider);
    final index = ref.watch(searchIndexProvider).value;
    final text = context.text;
    if (index == null) {
      return Text(emptyText, style: text.timestamp);
    }
    final rooms = roomId != null
        ? {roomId!}
        : joinedRoomsById(client).keys.toSet();
    return FutureBuilder<List<IndexHit>>(
      future: index.search(
        const SearchQuery(),
        roomIds: rooms,
        senderIds: senderId == null ? null : {senderId!},
        limit: 4,
      ),
      builder: (context, snapshot) {
        final hits = messageResults(client, snapshot.data ?? const []);
        if (hits.isEmpty) {
          return Text(
            snapshot.connectionState == ConnectionState.done ? emptyText : '',
            style: text.timestamp,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final hit in hits)
              Hoverable(
                onTap: () => onAction(
                  JumpAction(hit.message.roomId, hit.message.eventId),
                ),
                builder: (context, hovered) => AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: ShapeDecoration(
                    color: hovered ? context.colors.listItemHover : null,
                    shape: context.shapes.row(),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmojiText(
                        [
                          if (senderId == null) hit.senderName,
                          if (roomId == null) hit.place,
                          searchDate(hit.message.timestamp),
                        ].join(' · '),
                        style: text.timestamp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      EmojiText(
                        hit.message.body,
                        style: text.messageBody,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

TextStyle _headStyle(BuildContext context) => context.text.timestamp.copyWith(
  fontWeight: FontWeight.w700,
  letterSpacing: 0.6,
);

String? _spaceName(WidgetRef ref, String roomId) {
  final client = ref.read(clientProvider);
  final room = client.getRoomById(roomId);
  if (room == null) return null;
  for (final parent in room.spaceParents) {
    final space = client.getRoomById(parent.roomId ?? '');
    if (space != null) return displaySafeName(space.getLocalizedDisplayname());
  }
  return null;
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({
    super.key,
    required this.label,
    required this.onTap,
    this.strong = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: hovered
              ? colors.cardSelected
              : strong
              ? colors.listItemHover
              : null,
          shape: context.shapes.row(BorderSide(color: colors.cardBorder)),
        ),
        child: Text(
          label,
          style: context.text.timestamp.copyWith(
            color: colors.textPrimary,
            fontWeight: strong ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}
