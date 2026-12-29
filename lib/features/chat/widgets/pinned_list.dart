// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/avatar_uri_provider.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/util/byte_format.dart';
import '../../../core/util/display_name.dart';
import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../l10n/matrix_localizations.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/app_tooltip.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../common/short_space.dart';
import '../../shell/chat_windows.dart';
import '../../shell/split_view.dart';
import '../attachments/attachment_kind.dart';
import '../composer_target.dart';
import '../highlight_provider.dart';
import '../message_permalink.dart';
import '../pinned_messages.dart';
import '../threads/open_thread.dart';
import '../threads/thread_summary.dart';
import '../timeline_controller.dart';
import '../timeline_provider.dart';
import 'attachment_icons.dart';
import 'attachment_image.dart';
import 'forward_dialog.dart';
import 'reply_preview.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

/// How many pins it takes before the list gets a search field. Below that the
/// whole list fits on screen and a field would only push it down.
const kPinnedSearchFrom = 6;

/// Every message pinned in [roomId], last pinned first.
///
/// The side card's "Pinned" tab, and the card at the pointer where there is no
/// side card (the classic layout, a chat in its own window). Each entry jumps
/// to its message; whoever may change the pins can unpin one, with a moment to
/// take it back, or all of them after a question.
class PinnedMessagesList extends ConsumerStatefulWidget {
  const PinnedMessagesList({
    super.key,
    required this.roomId,
    this.onJump,
    this.shortBelow,
  });

  final String roomId;

  /// Called after an entry has asked the chat to jump. The card at the
  /// pointer closes itself here; the side card stays.
  final VoidCallback? onJump;

  /// In less height than this, as in a short side card, everything above the
  /// footers scrolls with the pins. Null: never.
  final double? shortBelow;

  @override
  ConsumerState<PinnedMessagesList> createState() => _PinnedMessagesListState();
}

/// What was just unpinned, so that it can be put back.
class _Undo {
  const _Undo({required this.before, required this.removed, required this.all});

  /// The whole list as it was, for the order to put [removed] back in.
  final List<String> before;

  /// What this unpinning took away: all that Undo puts back.
  final Set<String> removed;
  final bool all;
}

class _PinnedMessagesListState extends ConsumerState<PinnedMessagesList> {
  final _search = TextEditingController();

  /// Keeps the search field, and so the keyboard, as the head moves in and out
  /// of the scrolling part: the keyboard itself can make the list short.
  final _head = GlobalKey();
  final Set<String> _expanded = {};

  /// What the notice on screen offers to put back, and that offer.
  _Undo? _undo;
  NoticeAction? _offer;
  Notices? _notices;

  bool _confirmAll = false;

  /// While "Unpin all" is on its way: a second press would find nothing left
  /// and leave an Undo that puts nothing back.
  bool _unpinningAll = false;

  @override
  void didUpdateWidget(PinnedMessagesList old) {
    super.didUpdateWidget(old);
    // Another room: what was open, searched or undoable was about the old one.
    if (old.roomId != widget.roomId) {
      _search.clear();
      _expanded.clear();
      _prefetched.clear();
      _withdrawOffer();
      _confirmAll = false;
    }
  }

  @override
  void dispose() {
    _listened?.removeListener(_onTimeline);
    _withdrawOffer();
    _search.dispose();
    super.dispose();
  }

  Room? get _room => ref.read(clientProvider).getRoomById(widget.roomId);

  /// The pins as they are about to be: what was sent last, or the room's.
  List<String> _current(Room room) =>
      ref.read(sentPinsProvider.notifier).current(room);

  /// Changes the room's pins by [apply]. Null when done, else what went wrong.
  Future<String?> _send(
    Room room,
    List<String> Function(List<String> pins) apply, {
    required bool pin,
  }) async {
    try {
      await ref.read(sentPinsProvider.notifier).change(room, apply);
      return null;
    } catch (error) {
      return pin
          ? l10n.couldNotPinMessage(error)
          : l10n.couldNotUnpinMessage(error);
    }
  }

  /// Says what was unpinned, or with [error] why it could not be put back,
  /// and offers to put it back.
  void _offerUndo(
    List<String> before,
    Set<String> removed, {
    required bool all,
    String? error,
  }) {
    // Unpinned one after another: Undo takes back all of them.
    final earlier = _undo;
    final merge = earlier != null && !earlier.all && !all;
    final undo = _Undo(
      before: merge ? earlier.before : before,
      removed: merge ? {...earlier.removed, ...removed} : removed,
      all: all,
    );
    final offer = NoticeAction(
      label: l10n.undo,
      onPressed: _takeBack,
      onGone: () {
        if (identical(_undo, undo)) _undo = null;
      },
    );
    setState(() => _confirmAll = false);
    _undo = undo;
    _offer = offer;
    final notices = _notices = Notices.maybeOf(context);
    if (error != null) {
      notices?.failed(error, action: offer);
    } else {
      notices?.done(
        all ? l10n.allPinsRemovedForEveryone : l10n.unpinnedForEveryone,
        action: offer,
      );
    }
  }

  /// The offer is about this list: it goes when the list does.
  void _withdrawOffer() {
    _undo = null;
    if (_offer case final offer?) _notices?.withdraw(offer);
    _offer = null;
  }

  Future<void> _unpin(String eventId) async {
    final room = _room;
    if (room == null) return;
    final before = List<String>.of(_current(room));
    final next = withoutPin(before, eventId);
    if (listEquals(next, before)) return;
    final notices = Notices.maybeOf(context);
    final error = await _send(
      room,
      (pins) => withoutPin(pins, eventId),
      pin: false,
    );
    if (error != null) notices?.failed(error);
    if (!mounted || error != null) return;
    _offerUndo(before, {eventId}, all: false);
  }

  Future<void> _unpinAll() async {
    final room = _room;
    if (room == null) return;
    if (_unpinningAll) return;
    final before = List<String>.of(_current(room));
    if (before.isEmpty) return;
    // What was shown goes; a pin somebody makes meanwhile stays.
    final gone = before.toSet();
    setState(() => _unpinningAll = true);
    final notices = Notices.maybeOf(context);
    final error = await _send(
      room,
      (pins) => [
        for (final id in pins)
          if (!gone.contains(id)) id,
      ],
      pin: false,
    );
    if (error != null) notices?.failed(error);
    if (!mounted) return;
    setState(() => _unpinningAll = false);
    if (error != null) {
      setState(() => _confirmAll = false);
      return;
    }
    _offerUndo(before, gone, all: true);
  }

  /// Puts back what this unpinning took away, where it was. Changes anyone
  /// made in the meantime stay: a pin they removed is not brought back, one
  /// they added is kept.
  Future<void> _takeBack() async {
    final undo = _undo;
    final room = _room;
    if (undo == null || room == null) return;
    _undo = null;
    final notices = _notices;
    final error = await _send(
      room,
      (pins) =>
          restoredPins(before: undo.before, removed: undo.removed, now: pins),
      pin: true,
    );
    if (error == null) return;
    if (!mounted) {
      notices?.failed(error);
      return;
    }
    // The offer comes back with the error, so that what was unpinned is not
    // lost with it. Anything unpinned meanwhile joins it.
    final meanwhile = _undo;
    _undo = null;
    _offerUndo(
      undo.before,
      {...undo.removed, ...?meanwhile?.removed},
      all: undo.all || (meanwhile?.all ?? false),
      error: error,
    );
  }

  Future<void> _jump(String eventId, Event? event) async {
    final roomId = widget.roomId;
    // Not loaded yet: whether it sits in a thread decides where to go.
    if (event == null) {
      final controller = ref.read(timelineControllerProvider(roomId));
      if (controller.timeline != null) {
        await controller.fetchEvent(eventId);
        if (!mounted) return;
        event = controller.knownOriginal(eventId);
      }
    }
    // A message in a thread is read in its thread. Opened over the window,
    // so that the side card stays on the pins.
    final rootId = event == null ? null : threadRootIdOf(event);
    if (rootId != null) {
      // Opens synchronously; the card at the pointer, if that is where the
      // list is, then closes itself from under the thread.
      unawaited(
        openThread(
          Navigator.of(context, rootNavigator: true).context,
          ref,
          roomId: roomId,
          rootId: rootId,
          overWindow: true,
        ),
      );
      widget.onJump?.call();
      return;
    }
    // A room already on screen (either side of a split) is scrolled where it
    // is: opening it would put it in the first pane and close the split. One
    // in a window of its own is only a note here; opening brings its window
    // to the front.
    if (ref.read(visibleRoomIdsProvider).contains(roomId) &&
        !ref.read(roomsInWindowsProvider).contains(roomId)) {
      ref
          .read(highlightedEventProvider.notifier)
          .request(roomId: roomId, eventId: eventId);
    } else {
      jumpToMessage(ref, roomId, eventId);
    }
    widget.onJump?.call();
  }

  /// Pins being asked for so that search can see them, or not found lately.
  final Set<String> _prefetched = {};

  /// Fetches every pin, so that search finds the ones the list has not
  /// drawn yet. Each answer rebuilds the list once. Nothing is asked before
  /// the room's timeline has opened; a pin that could not be found is
  /// asked for again after a while, as the controller allows.
  void _prefetch(TimelineController controller, List<String> ids) {
    if (controller.timeline == null) return;
    for (final id in ids) {
      if (controller.knownEvent(id) != null || !_prefetched.add(id)) continue;
      unawaited(
        controller.fetchEvent(id).then((event) {
          if (!mounted) return;
          // Found: known from here on, until the controller forgets it
          // (deleted, edited), when it is asked for again.
          if (event == null) {
            Timer(_refetchAfter, () => _prefetched.remove(id));
          } else {
            _prefetched.remove(id);
          }
          setState(() {});
        }),
      );
    }
  }

  static const _refetchAfter = Duration(seconds: 30);

  /// The timeline listened to, so that search sees the room once it has
  /// opened and what it loads later.
  TimelineController? _listened;

  void _listen(TimelineController controller) {
    if (identical(controller, _listened)) return;
    _listened?.removeListener(_onTimeline);
    _listened = controller..addListener(_onTimeline);
  }

  void _onTimeline() {
    final pins = ref.read(pinnedMessagesProvider(widget.roomId)).newestFirst;
    if (pins.length >= kPinnedSearchFrom && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final pins = ref.watch(pinnedMessagesProvider(widget.roomId));
    final colors = context.colors;
    final order = pins.newestFirst;
    final count = order.length;
    final searching = count >= kPinnedSearchFrom;
    final query = searching ? _search.text.trim().toLowerCase() : '';
    final controller = ref.watch(timelineControllerProvider(widget.roomId));
    _listen(controller);
    if (searching) _prefetch(controller, order);
    final shown = query.isEmpty
        ? order
        : [
            for (final id in order)
              if (_matches(controller.knownEvent(id), query)) id,
          ];

    final head = [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                count == 0
                    ? l10n.pinnedMessages
                    : count == 1
                    ? l10n.pinnedMessage2
                    : l10n.idscountPinnedMessages(count),
                style: context.text.channelNameActive.copyWith(
                  color: colors.textHeader,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (pins.canEdit && count > 1)
              Builder(
                builder: (anchor) => _SmallIconButton(
                  key: const Key('pinned_list_more'),
                  icon: Icons.more_horiz,
                  tooltip: l10n.more,
                  onTap: () => showContextCard<void>(
                    anchor,
                    width: 200,
                    builder: (_) => ContextMenuCard(
                      actions: [
                        CardAction(
                          key: const Key('pinned_unpin_all'),
                          label: l10n.unpinAllEllipsis,
                          icon: Icons.push_pin_outlined,
                          danger: true,
                          onTap: () => setState(() => _confirmAll = true),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      if (count > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
          child: Text(l10n.pinnedListHint, style: context.text.timestamp),
        ),
      if (searching)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: TextField(
            key: const Key('pinned_search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: context.text.subtitle,
            decoration: InputDecoration(
              isDense: true,
              hintText: l10n.searchPinnedMessages,
              prefixIcon: const Icon(Icons.search, size: 16),
            ),
          ),
        ),
    ];
    final empty = count == 0
        ? _Empty(canEdit: pins.canEdit)
        : shown.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(20),
            child: EmojiText(
              l10n.noPinnedMessageContains(_search.text.trim()),
              textAlign: TextAlign.center,
              style: context.text.subtitle,
            ),
          )
        : null;
    const padding = EdgeInsets.fromLTRB(6, 0, 6, 8);
    Widget gap(BuildContext context, int index) => const SizedBox(height: 6);
    Widget entry(BuildContext context, int index) {
      final id = shown[index];
      return PinnedEntry(
        key: ValueKey(id),
        roomId: widget.roomId,
        eventId: id,
        expanded: _expanded.contains(id),
        onToggleExpanded: () => setState(() {
          if (!_expanded.remove(id)) _expanded.add(id);
        }),
        onJump: (event) => _jump(id, event),
        onUnpin: pins.canEdit ? () => _unpin(id) : null,
      );
    }

    final footers = [
      if (!pins.canEdit && count > 0)
        _Footer(
          key: const Key('pinned_read_only'),
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 14, color: colors.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.onlyModeratorsCanPin,
                  style: context.text.timestamp,
                ),
              ),
            ],
          ),
        ),
      if (_confirmAll && count > 0)
        _Footer(
          key: const Key('pinned_confirm_all'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.unpinAllCountMessages(count),
                style: context.text.channelNameActive.copyWith(
                  color: colors.textHeader,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(l10n.unpinAllExplain, style: context.text.timestamp),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('pinned_confirm_cancel'),
                    onPressed: () => setState(() => _confirmAll = false),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('pinned_confirm_unpin_all'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.danger,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _unpinningAll ? null : _unpinAll,
                    child: Text(l10n.unpinAll),
                  ),
                ],
              ),
            ],
          ),
        ),
    ];
    final headColumn = Column(
      key: _head,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: head,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final short = constraints.maxHeight < (widget.shortBelow ?? 0);
        return MessagesAndComposer(
          key: const Key('pinned_list'),
          // As small as the pins need at the pointer; the side card
          // stretches it.
          shrink: true,
          messages: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!short) headColumn,
              Flexible(
                key: const ValueKey('pins'),
                child: CustomScrollView(
                  primary: false,
                  shrinkWrap: true,
                  slivers: [
                    if (short) SliverToBoxAdapter(child: headColumn),
                    if (empty != null)
                      SliverToBoxAdapter(child: empty)
                    else
                      SliverPadding(
                        padding: padding,
                        sliver: SliverList.separated(
                          itemCount: shown.length,
                          separatorBuilder: gap,
                          itemBuilder: entry,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          composer: ShortSpaceScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: footers,
            ),
          ),
        );
      },
    );
  }
}

/// Whether a pin matches [query], by its text or its sender. A pin that has
/// not arrived yet cannot be searched and is left out until it has.
bool _matches(Event? event, String query) {
  if (event == null) return false;
  final sender = event.senderFromMemoryOrFallback.calcDisplayname();
  return sender.toLowerCase().contains(query) ||
      (!event.redacted && messageSnippet(event).toLowerCase().contains(query));
}

/// One pinned message: who, when, what, and what can be done with it.
class PinnedEntry extends ConsumerWidget {
  const PinnedEntry({
    super.key,
    required this.roomId,
    required this.eventId,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onJump,
    required this.onUnpin,
  });

  final String roomId;
  final String eventId;
  final bool expanded;
  final VoidCallback onToggleExpanded;

  /// Given the message, where it has arrived.
  final void Function(Event? event) onJump;

  /// Null for whoever may not change the pins.
  final VoidCallback? onUnpin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(timelineControllerProvider(roomId));
    // Heard, not only read: until the room's timeline has opened there is
    // nothing to fetch with, and edits arrive as it changes.
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final loaded = controller.loadedDisplayEvent(eventId);
        if (loaded != null) {
          return _card(context, ref, controller, loaded, done: true);
        }
        if (controller.timeline == null) {
          return _card(
            context,
            ref,
            controller,
            null,
            done: controller.status == TimelineStatus.error,
          );
        }
        return FutureBuilder<Event?>(
          future: controller.fetchEvent(eventId),
          builder: (context, snapshot) => _card(
            context,
            ref,
            controller,
            snapshot.data,
            done: snapshot.connectionState == ConnectionState.done,
          ),
        );
      },
    );
  }

  Widget _card(
    BuildContext context,
    WidgetRef ref,
    TimelineController controller,
    Event? event, {
    required bool done,
  }) {
    // The message as sent: what a reply, its thread and its time go by. The
    // edited form in [event] is only for what is read.
    final original = event == null
        ? null
        : controller.knownOriginal(eventId) ?? event;
    final colors = context.colors;
    final shapes = context.shapes;
    final deleted = event?.redacted ?? false;
    final undecryptable = event?.type == EventTypes.Encrypted;
    final missing = event == null || undecryptable;
    final name = event == null
        ? ''
        : displaySafeName(event.senderFromMemoryOrFallback.calcDisplayname());
    final date = event == null
        ? ''
        : formatMessageTimestamp(original!.originServerTs.toLocal());
    final kind = event == null || deleted ? null : attachmentKindOf(event);
    final text = event == null || deleted || missing
        ? ''
        : kind == null
        ? _fullText(event)
        : '';
    final long = text.split('\n').length > 4 || text.length > 190;

    void openMenu(BuildContext anchor) {
      final host = Navigator.of(anchor, rootNavigator: true).context;
      final shown = event;
      final sent = original;
      showContextCard<void>(
        anchor,
        width: 220,
        builder: (_) => ContextMenuCard(
          actions: [
            if (!deleted)
              CardAction(
                key: const Key('pinned_menu_jump'),
                label: l10n.jumpToMessage,
                icon: Icons.arrow_forward,
                onTap: () => onJump(original),
              ),
            if (shown != null && sent != null && !deleted && !missing) ...[
              CardAction(
                key: const Key('pinned_menu_reply'),
                label: l10n.reply,
                icon: Icons.reply,
                onTap: () {
                  final root = threadRootIdOf(sent);
                  ref
                      .read(composerTargetsProvider.notifier)
                      .replyTo(
                        sent,
                        scope: root == null
                            ? null
                            : composerScopeKey(roomId, threadRootId: root),
                      );
                  onJump(sent);
                },
              ),
              CardAction(
                key: const Key('pinned_menu_forward'),
                label: l10n.forward,
                icon: Icons.shortcut,
                onTap: () => ForwardDialog.show(host, shown),
              ),
              CardAction(
                key: const Key('pinned_menu_copy_link'),
                label: l10n.copyLink,
                icon: Icons.link,
                onTap: () => copyMessageLink(host, sent),
              ),
            ],
            if (onUnpin case final unpin?)
              CardAction(
                key: const Key('pinned_menu_unpin'),
                label: l10n.unpinForEveryone,
                icon: Icons.push_pin_outlined,
                danger: true,
                onTap: unpin,
              ),
          ],
        ),
      );
    }

    return Builder(
      builder: (anchor) => Hoverable(
        key: Key('pinned_entry_$eventId'),
        onTap: deleted ? null : () => onJump(original),
        onSecondaryTap: () => openMenu(anchor),
        focusable: true,
        cursor: deleted ? SystemMouseCursors.basic : SystemMouseCursors.click,
        builder: (context, hovered) => Semantics(
          button: !deleted,
          label: deleted ? null : l10n.jumpToMessageFrom(name, date),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            decoration: ShapeDecoration(
              color: hovered
                  ? colors.listItemHover
                  : colors.listItemHover.withValues(
                      alpha: colors.listItemHover.a * 0.5,
                    ),
              shape: shapes.row(),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(12, 10, 12, long ? 4 : 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (event != null) ...[
                            MxAvatar(
                              name: name,
                              seed: event.senderId,
                              mxcUri: event.senderFromMemoryOrFallback.avatarUrl
                                  ?.toString(),
                              size: 24,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: EmojiText(
                              name,
                              style: context.text.username.copyWith(
                                fontSize: context.text.sized(13),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(date, style: context.text.timestamp),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (event == null || deleted || undecryptable)
                        Text(
                          deleted
                              ? l10n.messageDeleted
                              : done
                              ? l10n.messageNotAvailable
                              : l10n.loading,
                          style: context.text.subtitle.copyWith(
                            fontStyle: FontStyle.italic,
                          ),
                        )
                      else if (kind != null)
                        _Attachment(
                          event: event,
                          source: attachmentSource(event, original),
                          kind: kind,
                        )
                      else
                        EmojiText(
                          text,
                          style: context.text.messageBody.copyWith(
                            fontSize: context.text.sized(13),
                          ),
                          maxLines: long && !expanded ? 4 : null,
                          overflow: long && !expanded
                              ? TextOverflow.ellipsis
                              : null,
                        ),
                      if (long)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Hoverable(
                            key: Key('pinned_more_$eventId'),
                            onTap: onToggleExpanded,
                            focusable: true,
                            builder: (context, moreHovered) => Container(
                              height: 26,
                              padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
                              decoration: ShapeDecoration(
                                color: moreHovered
                                    ? colors.listItemHover
                                    : null,
                                shape: shapes.row(),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    expanded
                                        ? Icons.keyboard_arrow_up
                                        : Icons.keyboard_arrow_down,
                                    size: 16,
                                    color: moreHovered
                                        ? colors.textHeader
                                        : colors.textMuted,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    expanded ? l10n.showLess : l10n.showMore,
                                    style: context.text.timestamp.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: moreHovered
                                          ? colors.textHeader
                                          : colors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (hovered)
                  Positioned(
                    top: 6,
                    right: 8,
                    child: Material(
                      color: colors.floatingSurface,
                      elevation: 2,
                      shape: shapes.row(BorderSide(color: colors.divider)),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!deleted)
                              _SmallIconButton(
                                key: Key('pinned_jump_$eventId'),
                                icon: Icons.arrow_forward,
                                tooltip: l10n.jumpToMessage,
                                onTap: () => onJump(original),
                              ),
                            if (onUnpin case final unpin?)
                              _SmallIconButton(
                                key: Key('pinned_unpin_$eventId'),
                                icon: Icons.push_pin_outlined,
                                tooltip: l10n.unpinForEveryone,
                                onTap: unpin,
                              ),
                            Builder(
                              builder: (menuAnchor) => _SmallIconButton(
                                key: Key('pinned_menu_$eventId'),
                                icon: Icons.more_horiz,
                                tooltip: l10n.more,
                                onTap: () => openMenu(menuAnchor),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// [before] with [removed] put back where they were, as far as [now] still
/// agrees: what others unpinned since stays unpinned, what they pinned since
/// stays pinned (at the end, the newest place).
List<String> restoredPins({
  required List<String> before,
  required Set<String> removed,
  required List<String> now,
}) => [
  for (final id in before)
    if (removed.contains(id) || now.contains(id)) id,
  for (final id in now)
    if (!before.contains(id)) id,
];

/// The message's text with its line breaks, for a pin that is read in full.
String _fullText(Event event) {
  final snippet = messageSnippet(event);
  // Polls and the like have only a one-line form.
  if (event.messageType != MessageTypes.Text &&
      event.messageType != MessageTypes.Notice &&
      event.messageType != MessageTypes.Emote) {
    return snippet;
  }
  final body = event
      .calcLocalizedBodyFallback(
        const HardlineMatrixLocalizations(),
        hideReply: true,
        hideEdit: true,
        plaintextBody: true,
      )
      .trim();
  return body.isEmpty ? snippet : body;
}

/// A picture as a small preview, anything else as a chip with its name.
class _Attachment extends ConsumerStatefulWidget {
  const _Attachment({
    required this.event,
    required this.source,
    required this.kind,
  });

  final Event event;

  /// See [attachmentSource].
  final Event source;
  final AttachmentKind kind;

  @override
  ConsumerState<_Attachment> createState() => _AttachmentState();
}

class _AttachmentState extends ConsumerState<_Attachment> {
  Future<ImageProvider?>? _image;

  @override
  void initState() {
    super.initState();
    if (widget.kind == AttachmentKind.image ||
        widget.kind == AttachmentKind.video) {
      _image = resolveAttachmentImage(
        widget.source,
        headers: ref.read(mediaRequestHeaders),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final event = widget.event;
    final size = event.infoMap.tryGet<int>('size');
    final chip = Container(
      padding: const EdgeInsets.all(8),
      decoration: ShapeDecoration(
        color: colors.listItemHover,
        shape: shapes.row(),
      ),
      child: Row(
        children: [
          Icon(
            iconForAttachment(widget.kind),
            size: 20,
            color: colors.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EmojiText(
                  event.body,
                  style: context.text.subtitle.copyWith(
                    color: colors.textHeader,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (size != null)
                  Text(formatBytes(size), style: context.text.timestamp),
              ],
            ),
          ),
        ],
      ),
    );
    final image = _image;
    if (image == null) return chip;
    return FutureBuilder<ImageProvider?>(
      future: image,
      builder: (context, snapshot) {
        final provider = snapshot.data;
        if (provider == null) return chip;
        return ClipPath(
          clipper: ShapeBorderClipper(shape: shapes.row()),
          child: SizedBox(
            height: 96,
            width: double.infinity,
            child: Image(image: provider, fit: BoxFit.cover),
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.canEdit});

  final bool canEdit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SingleChildScrollView(
      key: const Key('pinned_empty'),
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.listItemHover,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.push_pin_outlined,
              size: 22,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            l10n.nothingPinnedYet,
            style: context.text.channelNameActive.copyWith(
              color: colors.textHeader,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            canEdit
                ? l10n.nothingPinnedHintCanPin
                : l10n.nothingPinnedHintCannotPin,
            textAlign: TextAlign.center,
            style: context.text.subtitle,
          ),
        ],
      ),
    );
  }
}

/// The strip at the bottom of the list: a question or a note.
class _Footer extends StatelessWidget {
  const _Footer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(6, 0, 6, 6),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: ShapeDecoration(
        color: colors.listItemHover,
        shape: context.shapes.row(),
      ),
      child: child,
    );
  }
}

class _SmallIconButton extends StatelessWidget {
  const _SmallIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Hoverable(
          onTap: onTap,
          focusable: true,
          builder: (context, hovered) => Container(
            width: 26,
            height: 26,
            decoration: ShapeDecoration(
              color: hovered ? colors.listItemHover : null,
              shape: context.shapes.row(),
            ),
            child: Icon(
              icon,
              size: 15,
              color: hovered ? colors.textHeader : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
