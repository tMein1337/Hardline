// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Event, EventStatusExtension;

import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../chat/composer_focus.dart';
import '../chat/composer_target.dart';
import '../chat/threads/thread_summary.dart';
import '../chat/widgets/message_composer.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../people/person_actions.dart';
import '../people/person_cards.dart';
import '../shell/chat_windows.dart';
import '../shell/floating/floating_card.dart';
import '../phone/phone_layout.dart';
import '../shell/split_view.dart';
import '../shell/recent_rooms.dart';
import 'search_engine.dart';
import 'search_indexer.dart';
import 'search_preview.dart';
import 'search_query.dart';
import 'search_text.dart';
import '../../l10n/l10n.dart';

/// Opens the search card over the window.
///
/// [hostRef] and [hostContext] belong to whoever opened it and outlive the
/// card: opening a chat or joining a call happens after the card has closed,
/// and some of it asks a question in a dialog of its own.
Future<void> showSearchCard(
  BuildContext hostContext,
  WidgetRef hostRef, {
  SearchScope scope = SearchScope.everywhere,
}) {
  // A jump still under way must not take the focus from this search.
  hostRef.read(composerFocusProvider.notifier).begin();
  final roomId = hostRef.read(activeRoomIdProvider);
  final effective = scope == SearchScope.room && roomId == null
      ? SearchScope.everywhere
      : scope;
  return showGeneralDialog<void>(
    context: hostContext,
    barrierDismissible: true,
    barrierLabel: l10n.closeSearch,
    barrierColor: hostContext.colors.scrim.withValues(alpha: 0.25),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) => SearchCard(
      initialScope: effective,
      roomId: roomId,
      onAction: (action) => _run(hostContext, hostRef, action),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween(begin: 0.96, end: 1.0).animate(curved),
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

/// What picking a result does, run by the host once the card is gone.
sealed class SearchAction {
  const SearchAction();
}

class OpenRoomAction extends SearchAction {
  const OpenRoomAction(this.roomId);
  final String roomId;
}

/// Ctrl+Enter, or Ctrl-click: the room beside the open chat.
class OpenBesideAction extends SearchAction {
  const OpenBesideAction(this.roomId);
  final String roomId;
}

class JumpAction extends SearchAction {
  const JumpAction(this.roomId, this.eventId);
  final String roomId;
  final String eventId;
}

class JoinCallAction extends SearchAction {
  const JoinCallAction(this.call);
  final CallResult call;
}

class JoinPersonCallAction extends SearchAction {
  const JoinPersonCallAction(this.person);
  final PersonResult person;
}

class MessagePersonAction extends SearchAction {
  const MessagePersonAction(this.userId);
  final String userId;
}

class ProfileAction extends SearchAction {
  const ProfileAction(this.person);
  final PersonResult person;
}

void _run(BuildContext context, WidgetRef ref, SearchAction action) {
  if (!context.mounted) return;
  switch (action) {
    case OpenRoomAction(:final roomId):
      openRoom(ref, roomId);
    case OpenBesideAction(:final roomId):
      // A room in a window of its own is read there, as a Ctrl-click in the
      // room list has it: that window comes forward.
      if (ref.read(chatWindowsProvider.notifier).entryFor(roomId) != null) {
        openRoom(ref, roomId);
      } else {
        ref.read(splitViewProvider.notifier).openBeside(roomId);
      }
    case JumpAction(:final roomId, :final eventId):
      jumpToMessage(ref, roomId, eventId);
      // Not on a phone, where the keyboard would cover the message.
      if (!isPhoneLayout(context)) {
        unawaited(_answer(ProviderScope.containerOf(context), roomId, eventId));
      }
    case JoinCallAction(:final call):
      unawaited(
        joinFromActivity(
          context,
          ref,
          call.room.id,
          call.room.voiceJoinability,
        ),
      );
    case JoinPersonCallAction(:final person):
      if (person.call case final call?) {
        unawaited(
          joinFromActivity(context, ref, call.id, call.voiceJoinability),
        );
      }
    case MessagePersonAction(:final userId):
      unawaited(messagePerson(context, userId));
    case ProfileAction(:final person):
      unawaited(
        showProfileCard(
          context,
          PersonRef(
            userId: person.userId,
            displayName: person.displayName,
            avatarMxc: person.avatarMxc,
            directRoomId: person.directRoomId,
          ),
        ),
      );
  }
}

/// Sets the composer up to answer the message just jumped to, with the caret
/// in it. An edit in progress there stays: only the caret moves.
///
/// The server may take a while to hand out an old message. Whoever has gone
/// on to another chat, search or text field by then is left alone.
Future<void> _answer(
  ProviderContainer providers,
  String roomId,
  String eventId,
) async {
  final focus = providers.read(composerFocusProvider.notifier);
  final turn = focus.begin();
  final active = providers.read(activeRoomIdProvider);
  final targets = providers.read(composerTargetsProvider);

  Future<Event?> fetch() async {
    try {
      final room = providers.read(clientProvider).getRoomById(roomId);
      return await room?.getEventById(eventId);
    } catch (error) {
      debugPrint('search: could not fetch $eventId to answer it: $error');
      return null;
    }
  }

  final fetching = fetch();
  // Where the focus is once the closed card has handed it back.
  await WidgetsBinding.instance.endOfFrame;
  final focusBefore = FocusManager.instance.primaryFocus;
  final event = await fetching;

  if (!focus.isLatest(turn)) return;
  if (providers.read(activeRoomIdProvider) != active) return;

  // A message in a thread is shown there, and answered there.
  final threadRootId = event == null ? null : threadRootIdOf(event);
  final scope = composerScopeKey(roomId, threadRootId: threadRootId);
  final typingIn = FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<MessageComposer>();
  final typingHere =
      typingIn != null &&
      typingIn.roomId == roomId &&
      typingIn.threadRootId == threadRootId;
  if (!typingHere && typingSince(focusBefore)) return;

  final target = providers.read(composerTargetsProvider)[scope];
  // Nor over a reply or an edit started in the meantime.
  if (event != null &&
      event.status.isSent &&
      !event.redacted &&
      target is! EditTarget &&
      target == targets[scope]) {
    providers
        .read(composerTargetsProvider.notifier)
        .replyTo(event, scope: scope);
  }
  focus.request(ComposerFocusRequest(scope, focusBefore: focusBefore));
}

/// The search card: one field for rooms, calls, people and messages, a
/// result list, and a preview of the chosen result beside it.
class SearchCard extends ConsumerStatefulWidget {
  const SearchCard({
    super.key,
    required this.initialScope,
    required this.roomId,
    required this.onAction,
  });

  final SearchScope initialScope;

  /// The room that was open, for "This room".
  final String? roomId;
  final ValueChanged<SearchAction> onAction;

  @override
  ConsumerState<SearchCard> createState() => _SearchCardState();
}

class _SearchCardState extends ConsumerState<SearchCard> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode(debugLabel: l10n.searchInput);
  final _list = ScrollController();

  late SearchScope _scope = widget.initialScope;
  List<QueryFilter> _filters = const [];
  SearchOutcome _results = SearchOutcome.empty;
  int _selected = 0;
  bool _searching = false;
  bool _serverBusy = false;
  Timer? _debounce;
  int _generation = 0;

  SearchQuery get _query =>
      SearchQuery(text: _input.text.trim(), filters: _filters);

  @override
  void initState() {
    super.initState();
    _inputFocus.onKeyEvent = _onInputKey;
    _results = SearchOutcome(rooms: _recent());
  }

  /// The rooms opened most recently, shown while nothing is typed.
  List<RoomResult> _recent() => recentRoomResults(
    ref.read(clientProvider),
    ref.read(recentRoomsProvider),
    _scope,
    widget.roomId,
  );

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _inputFocus.dispose();
    _list.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    // A finished `key:value` word becomes a chip.
    final parsed = SearchQuery.parse(text, filters: _filters);
    if (parsed.filters.length != _filters.length ||
        !_sameFilters(parsed.filters, _filters)) {
      _filters = parsed.filters;
      final rest = text.endsWith(' ') && parsed.text.isNotEmpty
          ? '${parsed.text} '
          : parsed.text;
      _input.value = TextEditingValue(
        text: rest,
        selection: TextSelection.collapsed(offset: rest.length),
      );
    }
    _schedule();
  }

  static bool _sameFilters(List<QueryFilter> a, List<QueryFilter> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _schedule() {
    _debounce?.cancel();
    setState(() => _selected = 0);
    _debounce = Timer(const Duration(milliseconds: 140), _search);
  }

  Future<void> _search() async {
    final generation = ++_generation;
    final query = _query;
    if (query.isEmpty) {
      setState(() {
        _results = SearchOutcome(rooms: _recent());
        _searching = false;
      });
      return;
    }
    final client = ref.read(clientProvider);
    final rooms = roomsInScope(client, query, _scope, widget.roomId);
    final senders = sendersOf(client, query);
    final jump = searchJumpTargets(
      client,
      query,
      _scope,
      recent: ref.read(recentRoomsProvider),
    );

    setState(() => _searching = true);
    var local = <MessageResult>[];
    try {
      final index = await ref.read(searchIndexProvider.future);
      if (index != null) {
        local = messageResults(
          client,
          await index.search(
            query,
            roomIds: rooms,
            senderIds: senders,
            limit: kSearchMessageMax,
          ),
        );
      }
    } catch (error) {
      // A store that cannot be read (locked, broken) must not leave the
      // spinner turning; rooms, people and the server can still answer.
      debugPrint('search: index: $error');
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _searching = false;
      _serverBusy = query.words.isNotEmpty;
      _results = SearchOutcome(
        rooms: jump.rooms,
        calls: jump.calls,
        people: jump.people,
        messages: local,
      );
    });
    if (query.words.isEmpty) return;

    List<MessageResult> server = const [];
    try {
      server = await searchServer(client, query, rooms, senderIds: senders);
    } catch (error) {
      // The homeserver may not offer search, or not be reachable; the index
      // still answered.
      debugPrint('search: server: $error');
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _serverBusy = false;
      _results = SearchOutcome(
        rooms: _results.rooms,
        calls: _results.calls,
        people: _results.people,
        messages: mergeMessages(_results.messages, server),
      );
    });
  }

  void _setScope(SearchScope scope) {
    if (scope == SearchScope.room && widget.roomId == null) return;
    setState(() => _scope = scope);
    _schedule();
  }

  void _addFilter(QueryFilter filter) {
    setState(() => _filters = _query.withFilter(filter).filters);
    _inputFocus.requestFocus();
    _schedule();
  }

  void _removeFilter(QueryFilter filter) {
    setState(() => _filters = _query.without(filter).filters);
    _schedule();
  }

  /// Starts a filter that needs a value: the key goes into the field.
  void _typeFilter(String key) {
    final text = _input.text;
    final next = '${text.isEmpty || text.endsWith(' ') ? text : '$text '}$key';
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _inputFocus.requestFocus();
  }

  void _move(int by) {
    final count = _results.all.length;
    if (count == 0) return;
    setState(() => _selected = (_selected + by).clamp(0, count - 1));
  }

  /// Rooms may open beside the chat, except on a phone, which shows one
  /// chat at a time.
  bool get _besideAllowed => !isPhoneLayout(context);

  void _open(SearchResult result) {
    if (opensBeside() && _besideAllowed) {
      if (result case RoomResult(:final room)) {
        _finish(OpenBesideAction(room.id));
        return;
      }
    }
    final action = switch (result) {
      RoomResult(:final room) => OpenRoomAction(room.id),
      CallResult() => JoinCallAction(result),
      PersonResult(:final userId) => MessagePersonAction(userId),
      MessageResult(:final message) => JumpAction(
        message.roomId,
        message.eventId,
      ),
    };
    _finish(action);
  }

  void _finish(SearchAction action) {
    Navigator.of(context).pop();
    widget.onAction(action);
  }

  KeyEventResult _onInputKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _move(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _move(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final text = _input.text;
      // Enter first finishes a filter still being typed.
      final parsed = SearchQuery.parse(text, filters: _filters, complete: true);
      if (parsed.filters.length != _filters.length) {
        setState(() => _filters = parsed.filters);
        _input.text = parsed.text;
        _schedule();
        return KeyEventResult.handled;
      }
      final all = _results.all;
      if (all.isNotEmpty) _open(all[_selected.clamp(0, all.length - 1)]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      final scopes = [
        for (final s in SearchScope.values)
          if (s != SearchScope.room || widget.roomId != null) s,
      ];
      final shift = HardwareKeyboard.instance.isShiftPressed;
      final at = scopes.indexOf(_scope);
      _setScope(scopes[(at + (shift ? -1 : 1)) % scopes.length]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace &&
        _input.selection.baseOffset == 0 &&
        _input.selection.extentOffset == 0 &&
        _filters.isNotEmpty) {
      _removeFilter(_filters.last);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final withPreview = media.width >= 820;
    final width = (withPreview ? 980.0 : 680.0).clamp(
      0.0,
      media.width - 2 * kCardMargin,
    );
    final height = (media.height - 120).clamp(240.0, 620.0);
    final all = _results.all;
    final selected = all.isEmpty
        ? null
        : all[_selected.clamp(0, all.length - 1)];

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!_inputFocus.hasFocus) {
            _inputFocus.requestFocus();
          } else {
            Navigator.of(context).pop();
          }
        },
      },
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 56),
          child: Material(
            type: MaterialType.transparency,
            child: FloatingCard(
              key: const Key('search_card'),
              child: SizedBox(
                width: width,
                height: height,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SearchField(
                      controller: _input,
                      focusNode: _inputFocus,
                      filters: _filters,
                      busy: _searching,
                      onChanged: _onChanged,
                      onRemove: _removeFilter,
                      onClose: () => Navigator.of(context).pop(),
                    ),
                    _ScopeRow(
                      scope: _scope,
                      hasRoom: widget.roomId != null,
                      filters: _filters,
                      onScope: _setScope,
                      onFilter: _addFilter,
                      onRemoveFilter: _removeFilter,
                      onTypeFilter: _typeFilter,
                    ),
                    Divider(height: 1, color: context.colors.cardBorder),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: withPreview ? 520 : width,
                            child: _ResultList(
                              controller: _list,
                              results: _results,
                              selected: _selected,
                              query: _query,
                              serverBusy: _serverBusy,
                              onHover: (i) {
                                if (i != _selected) {
                                  setState(() => _selected = i);
                                }
                              },
                              onOpen: _open,
                              onJoin: (person) =>
                                  _finish(JoinPersonCallAction(person)),
                            ),
                          ),
                          if (withPreview) ...[
                            VerticalDivider(
                              width: 1,
                              color: context.colors.cardBorder,
                            ),
                            Expanded(
                              child: SearchPreview(
                                key: ValueKey(selected?.key),
                                result: selected,
                                words: _query.words,
                                onAction: _finish,
                                onBack: _inputFocus.requestFocus,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const _Footer(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.filters,
    required this.busy,
    required this.onChanged,
    required this.onRemove,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final List<QueryFilter> filters;
  final bool busy;
  final ValueChanged<String> onChanged;
  final ValueChanged<QueryFilter> onRemove;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 16, 12),
      child: Row(
        children: [
          busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.textMuted,
                  ),
                )
              : Icon(Icons.search, size: 20, color: colors.textMuted),
          const SizedBox(width: 10),
          for (final filter in filters) ...[
            _FilterChip(filter: filter, onRemove: () => onRemove(filter)),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: TextField(
              key: const Key('search_input'),
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              onChanged: onChanged,
              style: context.text.messageBody.copyWith(
                fontSize: context.text.sized(16),
              ),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: filters.isEmpty
                    ? l10n.searchRoomsPeopleMessages
                    : l10n.search,
                hintStyle: context.text.messageBody.copyWith(
                  fontSize: context.text.sized(16),
                  color: colors.textFaint,
                ),
              ),
            ),
          ),
          Hoverable(
            key: const Key('search_close'),
            onTap: onClose,
            builder: (context, hovered) => Container(
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: colors.textHeader.withValues(
                  alpha: hovered ? 0.14 : 0.08,
                ),
                shape: context.shapes.rounded(6),
              ),
              child: Text(
                'Esc',
                style: context.text.timestamp.copyWith(
                  fontSize: context.text.sized(11.5),
                  color: hovered ? colors.textHeader : colors.textMuted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.filter, required this.onRemove});

  final QueryFilter filter;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      key: Key('search_filter_${filter.key}'),
      height: 26,
      padding: const EdgeInsets.only(left: 8, right: 2),
      decoration: ShapeDecoration(
        color: colors.cardSelected,
        shape: context.shapes.row(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            filter.key,
            style: context.text.timestamp.copyWith(color: colors.textMuted),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              filter.value,
              style: context.text.timestamp.copyWith(color: colors.textPrimary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          InkResponse(
            onTap: onRemove,
            radius: 12,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 13, color: colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopeRow extends StatelessWidget {
  const _ScopeRow({
    required this.scope,
    required this.hasRoom,
    required this.filters,
    required this.onScope,
    required this.onFilter,
    required this.onRemoveFilter,
    required this.onTypeFilter,
  });

  final SearchScope scope;
  final bool hasRoom;
  final List<QueryFilter> filters;
  final ValueChanged<SearchScope> onScope;
  final ValueChanged<QueryFilter> onFilter;
  final ValueChanged<QueryFilter> onRemoveFilter;
  final ValueChanged<String> onTypeFilter;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = context.text.timestamp.copyWith(
      fontSize: context.text.sized(11),
      fontWeight: FontWeight.w600,
      letterSpacing: 0.6,
      color: colors.textMuted,
    );
    HasFilter? active(SearchHas has) =>
        filters.whereType<HasFilter>().where((f) => f.has == has).firstOrNull;

    Widget has(SearchHas which, String text, IconData icon) {
      final on = active(which);
      return _FilterPill(
        key: Key('search_filter_has_${which.name}'),
        label: text,
        icon: icon,
        selected: on != null,
        onTap: () =>
            on == null ? onFilter(HasFilter(which)) : onRemoveFilter(on),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Text(l10n.where2, style: label),
            const SizedBox(width: 10),
            for (final s in SearchScope.values)
              if (s != SearchScope.room || hasRoom)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: _Pill(
                    key: Key('search_scope_${s.name}'),
                    label: s.label,
                    selected: s == scope,
                    onTap: () => onScope(s),
                  ),
                ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              color: colors.textHeader.withValues(alpha: 0.12),
            ),
            Text(l10n.filter2, style: label),
            const SizedBox(width: 8),
            _FilterPill(
              key: const Key('search_filter_from'),
              label: l10n.from,
              icon: Icons.person_outline,
              selected: false,
              onTap: () => onTypeFilter('from:'),
            ),
            has(SearchHas.image, l10n.images, Icons.image_outlined),
            has(SearchHas.file, l10n.files, Icons.description_outlined),
            has(SearchHas.link, l10n.links, Icons.link),
            _FilterPill(
              key: const Key('search_filter_before'),
              label: l10n.date,
              icon: Icons.event_outlined,
              selected: false,
              onTap: () => onTypeFilter('before:'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A filter as the design board draws it: an outlined chip with an icon.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: ShapeDecoration(
            color: selected
                ? colors.cardSelected
                : colors.textHeader.withValues(alpha: hovered ? 0.1 : 0.05),
            shape: context.shapes.rounded(
              7,
              BorderSide(
                color: selected
                    ? colors.textHeader.withValues(alpha: 0.3)
                    : Colors.transparent,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: colors.textMuted),
              const SizedBox(width: 5),
              Text(
                label,
                style: context.text.timestamp.copyWith(
                  color: selected || hovered
                      ? colors.textHeader
                      : colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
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
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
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

class _ResultList extends StatelessWidget {
  const _ResultList({
    required this.controller,
    required this.results,
    required this.selected,
    required this.query,
    required this.serverBusy,
    required this.onHover,
    required this.onOpen,
    required this.onJoin,
  });

  final ScrollController controller;
  final SearchOutcome results;
  final int selected;
  final SearchQuery query;
  final bool serverBusy;
  final ValueChanged<int> onHover;
  final ValueChanged<SearchResult> onOpen;
  final ValueChanged<PersonResult> onJoin;

  @override
  Widget build(BuildContext context) {
    if (query.isEmpty && results.rooms.isEmpty) {
      return Center(
        child: Text(l10n.typeSearchHasBefore, style: context.text.timestamp),
      );
    }
    final all = results.all;
    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            serverBusy
                ? l10n.askingServer
                : l10n.nothingFoundTextTry(query.text),
            key: const Key('search_empty'),
            style: context.text.timestamp,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final children = <Widget>[];
    var index = 0;
    void group(String title, List<SearchResult> items, {String? count}) {
      if (items.isEmpty) return;
      children.add(_GroupHead(title: title, count: count));
      for (final item in items) {
        final i = index++;
        children.add(
          _ResultRow(
            key: Key('search_result_${item.key}'),
            result: item,
            selected: i == selected,
            onHover: () => onHover(i),
            onOpen: () => onOpen(item),
            onJoin: onJoin,
          ),
        );
      }
    }

    if (query.isEmpty) {
      // Nothing typed yet: the rooms opened most recently, to jump back.
      group(l10n.recent, results.rooms);
    } else {
      group(l10n.rooms, results.rooms, count: '${results.rooms.length}');
    }
    group(l10n.calls, results.calls);
    group(l10n.people, results.people);
    group(
      l10n.messages,
      results.messages,
      count: serverBusy
          ? l10n.messagescountAskingServer(results.messages.length)
          : '${results.messages.length}',
    );

    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      children: children,
    );
  }
}

class _GroupHead extends StatelessWidget {
  const _GroupHead({required this.title, this.count});

  final String title;
  final String? count;

  @override
  Widget build(BuildContext context) {
    final style = context.text.timestamp;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: style.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          if (count case final c?) ...[
            const SizedBox(width: 6),
            Text(c, style: style.copyWith(color: context.colors.textFaint)),
          ],
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    super.key,
    required this.result,
    required this.selected,
    required this.onHover,
    required this.onOpen,
    required this.onJoin,
  });

  final SearchResult result;
  final bool selected;
  final VoidCallback onHover;
  final VoidCallback onOpen;
  final ValueChanged<PersonResult> onJoin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final (
      Widget leading,
      String title,
      String meta,
      String? live,
    ) = switch (result) {
      RoomResult(:final room) => (
        room.avatarMxc == null
            ? Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: colors.textHeader.withValues(alpha: 0.08),
                  shape: context.shapes.rounded(8),
                ),
                child: Text(
                  '#',
                  style: text.buttonLabel.copyWith(color: colors.textMuted),
                ),
              )
            : MxAvatar(
                name: room.name,
                seed: room.id,
                mxcUri: room.avatarMxc,
                size: 30,
              ),
        room.name,
        room.isEncrypted ? l10n.roomEncrypted : l10n.room,
        null,
      ),
      CallResult(:final room, :final people) => (
        _CallGlyph(size: 30),
        room.name,
        l10n.peoplecountCall(people.length),
        people.length > 3
            ? '${people.take(3).join(', ')} +${people.length - 3}'
            : people.join(', '),
      ),
      PersonResult(
        :final userId,
        :final displayName,
        :final avatarMxc,
        :final call,
      ) =>
        (
          MxAvatar(
            name: displayName,
            seed: userId,
            mxcUri: avatarMxc,
            size: 30,
            borderRadius: BorderRadius.circular(15),
          ),
          displayName,
          userId,
          call == null ? null : l10n.callName(call.name),
        ),
      MessageResult(
        :final message,
        :final senderName,
        :final roomName,
        :final isDirect,
      ) =>
        (
          MxAvatar(
            name: senderName,
            seed: message.senderId,
            size: 32,
            borderRadius: BorderRadius.circular(16),
          ),
          senderName,
          '${isDirect ? 'DM with $roomName' : '#$roomName'} · '
              '${searchDate(message.timestamp)}',
          null,
        ),
    };
    final action = switch (result) {
      RoomResult() => l10n.open,
      CallResult() => l10n.join,
      PersonResult() => l10n.message,
      MessageResult() => l10n.jump,
    };

    return MouseRegion(
      onEnter: (_) => onHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: ShapeDecoration(
            color: selected ? colors.cardSelected : null,
            shape: context.shapes.row(),
          ),
          foregroundDecoration: selected
              ? BoxDecoration(
                  border: Border(
                    left: BorderSide(color: colors.accent, width: 2),
                  ),
                )
              : null,
          child: Row(
            crossAxisAlignment: result is MessageResult
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              leading,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: text.username.copyWith(
                              fontSize: text.sized(13.5),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            meta,
                            style: text.timestamp,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    if (live != null)
                      Text(
                        live,
                        style: text.timestamp.copyWith(
                          color: colors.voiceConnected,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (result case MessageResult(:final snippet))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: HitText(
                          snippet,
                          style: text.messageBody.copyWith(
                            fontSize: text.sized(13),
                          ),
                          maxLines: 1,
                        ),
                      ),
                  ],
                ),
              ),
              if (result case PersonResult(call: _?) && final person)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: JoinPill(onTap: () => onJoin(person)),
                ),
              AnimatedOpacity(
                opacity: selected ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    result is RoomResult && !isPhoneLayout(context)
                        ? '↵ $action · ${l10n.besideHint(besideKeyLabel)}'
                        : '↵ $action',
                    style: text.timestamp,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallGlyph extends StatelessWidget {
  const _CallGlyph({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(
        color: colors.voiceConnected.withValues(alpha: 0.18),
        shape: context.shapes.rounded(size * 0.3),
      ),
      child: Icon(
        Icons.graphic_eq,
        size: size * 0.55,
        color: colors.voiceConnected,
      ),
    );
  }
}

/// "Join call", in the call colour.
class JoinPill extends StatelessWidget {
  const JoinPill({
    super.key,
    required this.onTap,
    this.label,
    this.height = 26,
  });

  final VoidCallback onTap;
  final String? label;

  /// Taller on a phone, where it is a finger's target.
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: height,
        padding: EdgeInsets.symmetric(horizontal: height > 26 ? 16 : 10),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: colors.voiceConnected.withValues(alpha: hovered ? 0.32 : 0.2),
          shape: context.shapes.row(),
        ),
        child: Text(
          label ?? l10n.joinCall,
          style: context.text.timestamp.copyWith(
            color: colors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _Footer extends ConsumerWidget {
  const _Footer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final indexer = ref.watch(searchIndexerProvider);
    final style = context.text.timestamp.copyWith(
      color: context.colors.textFaint,
    );
    final note = !indexer.available
        ? l10n.unencryptedRoomsSearchedServer
        : indexer.enabled
        ? l10n.encryptedRoomsSearchedLocally(indexer.rooms)
        : l10n.searchIndexOffEncrypted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.colors.cardBorder)),
      ),
      child: Row(
        children: [
          Text(l10n.chooseOpenTabScope, style: style),
          const Spacer(),
          Flexible(
            child: Text(
              note,
              key: const Key('search_index_note'),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
