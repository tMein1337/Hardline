// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';
import '../../theme/theme_context.dart';
import '../activity/activity_navigation.dart';
import '../common/context_card.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../people/person_actions.dart';
import '../people/person_cards.dart';
import '../shell/floating/floating_card.dart';
import '../shell/floating/user_card.dart' show CardIconButton;
import '../shell/selection_providers.dart';
import 'search_engine.dart';
import 'search_indexer.dart';
import 'search_preview.dart';
import 'search_query.dart';
import 'search_text.dart';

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
  final roomId = hostRef.read(selectedRoomIdProvider);
  final effective = scope == SearchScope.room && roomId == null
      ? SearchScope.everywhere
      : scope;
  return showGeneralDialog<void>(
    context: hostContext,
    barrierDismissible: true,
    barrierLabel: 'Close search',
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
    case JumpAction(:final roomId, :final eventId):
      jumpToMessage(ref, roomId, eventId);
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
      unawaited(messagePerson(context, ref, userId));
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
  final _inputFocus = FocusNode(debugLabel: 'search input');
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
  }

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
        _results = SearchOutcome.empty;
        _searching = false;
      });
      return;
    }
    final client = ref.read(clientProvider);
    final rooms = roomsInScope(client, query, _scope, widget.roomId);
    final senders = sendersOf(client, query);
    final jump = searchJumpTargets(client, query, _scope);

    setState(() => _searching = true);
    var local = <MessageResult>[];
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

  void _open(SearchResult result) {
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
                      onScope: _setScope,
                      onFilter: _addFilter,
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
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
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
                border: InputBorder.none,
                hintText: filters.isEmpty
                    ? 'Search rooms, people and messages'
                    : 'Search',
                hintStyle: context.text.messageBody.copyWith(
                  fontSize: context.text.sized(16),
                  color: colors.textFaint,
                ),
              ),
            ),
          ),
          CardIconButton(
            icon: Icons.close,
            tooltip: 'Close (Esc)',
            size: 26,
            onTap: onClose,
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
        color: colors.listItemSelected,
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
    required this.onScope,
    required this.onFilter,
    required this.onTypeFilter,
  });

  final SearchScope scope;
  final bool hasRoom;
  final ValueChanged<SearchScope> onScope;
  final ValueChanged<QueryFilter> onFilter;
  final ValueChanged<String> onTypeFilter;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
      child: Row(
        children: [
          Text('Where', style: context.text.timestamp),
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
          const Spacer(),
          Builder(
            builder: (context) => _Pill(
              key: const Key('search_add_filter'),
              label: '+ Filter',
              selected: false,
              onTap: () => showContextCard<void>(
                context,
                width: 200,
                builder: (_) => ContextMenuCard(
                  actions: [
                    CardAction(
                      label: 'From…',
                      icon: Icons.person_outline,
                      shortcut: 'from:',
                      onTap: () => onTypeFilter('from:'),
                    ),
                    for (final has in SearchHas.values)
                      CardAction(
                        key: Key('search_filter_has_${has.name}'),
                        label: has.label,
                        icon: switch (has) {
                          SearchHas.image => Icons.image_outlined,
                          SearchHas.video => Icons.movie_outlined,
                          SearchHas.file => Icons.description_outlined,
                          SearchHas.link => Icons.link,
                        },
                        onTap: () => onFilter(HasFilter(has)),
                      ),
                    CardAction(
                      label: 'Before date…',
                      icon: Icons.event_outlined,
                      shortcut: 'before:',
                      onTap: () => onTypeFilter('before:'),
                    ),
                    CardAction(
                      label: 'In room…',
                      icon: Icons.tag,
                      shortcut: 'in:',
                      onTap: () => onTypeFilter('in:'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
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
              ? colors.listItemSelected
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
    if (query.isEmpty) {
      return Center(
        child: Text(
          'Type to search. from: in: has: before: narrow it down.',
          style: context.text.timestamp,
        ),
      );
    }
    final all = results.all;
    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            serverBusy
                ? 'Asking the server…'
                : 'Nothing found for “${query.text}”. Try “Everywhere” or '
                      'remove a filter.',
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

    group('Rooms', results.rooms, count: '${results.rooms.length}');
    group('Calls', results.calls);
    group('People', results.people);
    group(
      'Messages',
      results.messages,
      count: serverBusy
          ? '${results.messages.length} · asking the server…'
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
        MxAvatar(
          name: room.name,
          seed: room.id,
          mxcUri: room.avatarMxc,
          size: 30,
        ),
        room.name,
        room.isEncrypted ? 'Room · encrypted' : 'Room',
        null,
      ),
      CallResult(:final room, :final people) => (
        _CallGlyph(size: 30),
        room.name,
        '${people.length} in call',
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
          call == null ? null : 'In call · ${call.name}',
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
      RoomResult() => 'Open',
      CallResult() => 'Join',
      PersonResult() => 'Message',
      MessageResult() => 'Jump',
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
            color: selected ? colors.listItemSelected : null,
            shape: context.shapes.row(),
          ),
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
                          style: text.messageBody,
                          maxLines: 2,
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
                  child: Text('↵ $action', style: text.timestamp),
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
  const JoinPill({super.key, required this.onTap, this.label = 'Join call'});

  final VoidCallback onTap;
  final String label;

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
          color: colors.voiceConnected.withValues(alpha: hovered ? 0.32 : 0.2),
          shape: context.shapes.row(),
        ),
        child: Text(
          label,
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
        ? 'Unencrypted rooms are searched on the server'
        : indexer.enabled
        ? 'Encrypted rooms searched on this computer · '
              '${indexer.rooms} ${indexer.rooms == 1 ? 'room' : 'rooms'} indexed'
        : 'Search index is off · encrypted rooms only show what is '
              'already indexed';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.colors.cardBorder)),
      ),
      child: Row(
        children: [
          Text(
            '↑↓ choose   ↵ open   Tab scope   from: in: has: filter',
            style: style,
          ),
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
