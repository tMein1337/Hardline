// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../shell/split_view.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../activity/activity_navigation.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../notifications/push_routes.dart';
import '../../shell/floating/floating_card.dart';
import '../../spaces/widgets/join_space_dialog.dart';
import 'room_directory.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// Opens the room directory over whatever is on screen.
Future<void> showExploreRoomsCard(
  BuildContext context, {
  DirectoryKind kind = DirectoryKind.all,
}) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: l10n.closeRoomDirectory,
  barrierColor: context.colors.scrim.withValues(alpha: 0.25),
  transitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (context, _, _) => ExploreRoomsCard(initialKind: kind),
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

/// Where a join from the directory stands.
sealed class _JoinState {
  const _JoinState();
}

class _Joining extends _JoinState {
  const _Joining();
}

class _Knocked extends _JoinState {
  const _Knocked();
}

class _JoinFailed extends _JoinState {
  const _JoinFailed(this.message);
  final String message;
}

/// The public rooms of your homeserver or of another server: search them,
/// and join one.
///
/// The request always goes to your own homeserver. For another server it
/// asks that server on your behalf, which is why some servers refuse: they
/// do not share their directory over federation.
class ExploreRoomsCard extends ConsumerStatefulWidget {
  const ExploreRoomsCard({super.key, this.initialKind = DirectoryKind.all});

  final DirectoryKind initialKind;

  @override
  ConsumerState<ExploreRoomsCard> createState() => _ExploreRoomsCardState();
}

class _ExploreRoomsCardState extends ConsumerState<ExploreRoomsCard> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();

  late DirectoryKind _kind = widget.initialKind;

  /// The other server being browsed, or null for your own.
  String? _server;

  final List<PublishedRoomsChunk> _rooms = [];
  String? _next;
  int? _estimate;
  bool _loading = false;
  String? _error;

  /// Bumped on every new query, so an answer to an old one is dropped.
  int _generation = 0;
  Timer? _debounce;

  final Map<String, _JoinState> _joins = {};

  bool _addingServer = false;
  final _serverInput = TextEditingController();
  String? _serverError;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    _serverInput.dispose();
    super.dispose();
  }

  String? get _ownServer => serverOf(ref.read(clientProvider).userID);

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
    setState(() {});
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 400) _loadMore();
  }

  void _reload() {
    _debounce?.cancel();
    _generation++;
    setState(() {
      _rooms.clear();
      _next = null;
      _estimate = null;
      _error = null;
      _loading = false;
    });
    _fetch(since: null);
  }

  void _loadMore() {
    if (_loading || _next == null || _error != null) return;
    _fetch(since: _next);
  }

  Future<void> _fetch({required String? since}) async {
    final generation = _generation;
    final server = _server;
    setState(() => _loading = true);
    try {
      final response = await ref
          .read(clientProvider)
          .queryPublicRooms(
            server: server,
            limit: kDirectoryPageSize,
            since: since,
            filter: directoryFilter(_input.text, _kind),
          );
      if (!mounted || generation != _generation) return;
      final known = {for (final room in _rooms) room.roomId};
      setState(() {
        _rooms.addAll(
          response.chunk.where(
            (room) => _kind.accepts(room) && known.add(room.roomId),
          ),
        );
        // A server that hands back the token it was given would page forever.
        _next = response.nextBatch == since ? null : response.nextBatch;
        _estimate = response.totalRoomCountEstimate ?? _estimate;
        _loading = false;
      });
      // A short page after filtering may not fill the card, and then there
      // is nothing to scroll that would ask for more.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _onScroll();
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = describeDirectoryError(error, ownServer: server == null);
      });
    }
  }

  void _pickServer(String? server) {
    if (server == _server) return;
    _server = server;
    _reload();
  }

  void _pickKind(DirectoryKind kind) {
    if (kind == _kind) return;
    _kind = kind;
    _reload();
  }

  void _submitServer() {
    final server = normalizeServerName(_serverInput.text);
    if (server == null) {
      setState(() => _serverError = l10n.notServerNameLike);
      return;
    }
    setState(() {
      _addingServer = false;
      _serverError = null;
      _serverInput.clear();
    });
    if (server != _ownServer) {
      ref.read(directoryServersProvider.notifier).add(server);
    }
    _pickServer(server == _ownServer ? null : server);
    _inputFocus.requestFocus();
  }

  void _removeServer(String server) {
    ref.read(directoryServersProvider.notifier).remove(server);
    if (_server == server) _pickServer(null);
  }

  /// Servers that may know where [room] is, best first.
  List<String> _viaFor(PublishedRoomsChunk room) => {
    ?_server,
    ?serverOf(room.canonicalAlias),
    ?serverOf(room.roomId),
  }.toList();

  bool _isJoined(String roomId) =>
      ref.read(clientProvider).getRoomById(roomId)?.membership ==
      Membership.join;

  Future<void> _join(PublishedRoomsChunk room) async {
    if (_joins[room.roomId] is _Joining) return;
    setState(() => _joins[room.roomId] = const _Joining());
    final client = ref.read(clientProvider);
    try {
      if (room.joinRule == 'knock') {
        await client.knockRoom(room.roomId, via: _viaFor(room));
        if (mounted) setState(() => _joins[room.roomId] = const _Knocked());
        return;
      }
      await client.joinRoom(room.roomId, via: _viaFor(room));
      await _waitUntilJoined(client, room.roomId);
      if (!mounted) return;
      _open(room.roomId, space: room.roomType == 'm.space');
    } catch (error) {
      if (mounted) {
        setState(
          () => _joins[room.roomId] = _JoinFailed(describeJoinError(error)),
        );
      }
    }
  }

  Future<void> _joinAddress(String address) async {
    if (_joins[address] is _Joining) return;
    setState(() => _joins[address] = const _Joining());
    final spaces = _kind == DirectoryKind.spaces;
    final client = ref.read(clientProvider);
    try {
      final roomId = await client.joinRoom(
        address,
        via: JoinSpaceDialog.viaFor(address),
      );
      await _waitUntilJoined(client, roomId);
      if (!mounted) return;
      final space =
          client.getRoomById(roomId)?.isSpace ??
          await _isSpaceOnServer(client, roomId) ??
          spaces;
      if (!mounted) return;
      _open(roomId, space: space);
    } catch (error) {
      if (mounted) {
        setState(() => _joins[address] = _JoinFailed(describeJoinError(error)));
      }
    }
  }

  /// Gives sync a moment to bring the room in, so it opens with its name and
  /// in the right place rather than as a bare id.
  Future<void> _waitUntilJoined(Client client, String roomId) async {
    bool inside() => client.getRoomById(roomId)?.membership == Membership.join;
    if (inside()) return;
    try {
      await client.onSync.stream
          .firstWhere((_) => inside())
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // Open it anyway; the list catches up when sync does.
    }
  }

  /// What the server says a joined room is that sync has not brought yet. Null
  /// when it does not say.
  Future<bool?> _isSpaceOnServer(Client client, String roomId) async {
    try {
      final create = await client
          .getRoomStateWithKey(roomId, EventTypes.RoomCreate, '')
          .timeout(const Duration(seconds: 5));
      return create['type'] == 'm.space';
    } catch (_) {
      return null;
    }
  }

  void _open(String roomId, {required bool space}) {
    if (space) {
      ref.read(splitViewProvider.notifier).showPlace(roomId);
    } else {
      openRoom(ref, roomId);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final width = 700.0.clamp(0.0, media.width - 2 * kCardMargin);
    final height = (media.height - 120).clamp(240.0, 640.0);
    final servers = ref.watch(directoryServersProvider);
    final own = _ownServer;
    final term = _input.text.trim();
    final address = JoinSpaceDialog.validateAddress(term) == null ? term : null;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_addingServer) {
            setState(() {
              _addingServer = false;
              _serverError = null;
            });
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
              key: const Key('explore_card'),
              child: SizedBox(
                width: width,
                height: height,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SearchField(
                      controller: _input,
                      focusNode: _inputFocus,
                      busy: _loading && _rooms.isEmpty,
                      server: _server ?? own ?? l10n.homeserver2,
                      onChanged: _onChanged,
                      onSubmitted: (_) => _reload(),
                      onClose: () => Navigator.of(context).pop(),
                    ),
                    _ServerRow(
                      own: own,
                      others: servers,
                      selected: _server,
                      kind: _kind,
                      adding: _addingServer,
                      serverInput: _serverInput,
                      serverError: _serverError,
                      onPick: _pickServer,
                      onRemove: _removeServer,
                      onKind: _pickKind,
                      onStartAdding: () => setState(() {
                        _addingServer = true;
                        _serverError = null;
                      }),
                      onSubmitServer: _submitServer,
                    ),
                    Divider(height: 1, color: context.colors.cardBorder),
                    Expanded(child: _results(context, address)),
                    _Footer(
                      text: _footerText(own),
                      loading: _loading && _rooms.isNotEmpty,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _footerText(String? own) {
    final where = _server ?? own ?? l10n.homeserver2;
    final estimate = _estimate;
    if (estimate != null && _input.text.trim().isEmpty) {
      return l10n.aboutPublicRooms(estimate, groupDigits(estimate), where);
    }
    return l10n.publicRoomsWhere(where);
  }

  Widget _results(BuildContext context, String? address) {
    final colors = context.colors;
    final children = <Widget>[
      if (address != null)
        _AddressRow(
          address: address,
          state: _joins[address],
          joined: _isJoined(address),
          onJoin: () => _joinAddress(address),
        ),
      for (final room in _rooms)
        _DirectoryRow(
          key: ValueKey(room.roomId),
          room: room,
          joined: _isJoined(room.roomId),
          state: _joins[room.roomId],
          onJoin: () => _join(room),
          onOpen: () => _open(room.roomId, space: room.roomType == 'm.space'),
        ),
    ];

    Widget note(String text, {Color? color}) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 12),
      child: EmojiText(
        text,
        textAlign: TextAlign.center,
        style: context.text.subtitle.copyWith(color: color),
      ),
    );

    if (_error case final message?) {
      children.add(
        Column(
          children: [
            note(message, color: colors.danger),
            _Pill(
              key: const Key('explore_retry'),
              label: l10n.tryAgain,
              onTap: _reload,
            ),
          ],
        ),
      );
    } else if (_rooms.isEmpty && !_loading) {
      children.add(
        note(
          _input.text.trim().isEmpty
              ? l10n.serverListsNoPublic(
                  _kind == DirectoryKind.spaces ? 'space' : 'room',
                )
              : l10n.nothingMatchesTextTry(_input.text.trim()),
        ),
      );
    }

    return ListView(
      key: const Key('explore_results'),
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: children,
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.busy,
    required this.server,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool busy;
  final String server;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = context.text.sized(16);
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
              : Icon(Icons.travel_explore, size: 20, color: colors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: UnsavedInput(
              unsaved: () => false,
              child: TextField(
                key: const Key('explore_input'),
                controller: controller,
                focusNode: focusNode,
                autofocus: true,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                style: context.text.messageBody.copyWith(fontSize: size),
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: l10n.searchPublicRoomsServer(server),
                  hintStyle: context.text.messageBody.copyWith(
                    fontSize: size,
                    color: colors.textFaint,
                  ),
                ),
              ),
            ),
          ),
          Hoverable(
            key: const Key('explore_close'),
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

/// Which server, and which kind of entry.
class _ServerRow extends StatelessWidget {
  const _ServerRow({
    required this.own,
    required this.others,
    required this.selected,
    required this.kind,
    required this.adding,
    required this.serverInput,
    required this.serverError,
    required this.onPick,
    required this.onRemove,
    required this.onKind,
    required this.onStartAdding,
    required this.onSubmitServer,
  });

  final String? own;
  final List<String> others;
  final String? selected;
  final DirectoryKind kind;
  final bool adding;
  final TextEditingController serverInput;
  final String? serverError;
  final ValueChanged<String?> onPick;
  final ValueChanged<String> onRemove;
  final ValueChanged<DirectoryKind> onKind;
  final VoidCallback onStartAdding;
  final VoidCallback onSubmitServer;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _Pill(
                      key: const Key('explore_server_own'),
                      label: own ?? l10n.myServer,
                      icon: Icons.home_outlined,
                      selected: selected == null,
                      onTap: () => onPick(null),
                    ),
                    for (final server in others)
                      _Pill(
                        key: Key('explore_server_$server'),
                        label: server,
                        selected: selected == server,
                        onTap: () => onPick(server),
                        onRemove: () => onRemove(server),
                      ),
                    if (adding)
                      _ServerInput(
                        controller: serverInput,
                        onSubmit: onSubmitServer,
                      )
                    else
                      AppTooltip(
                        message: l10n.browsePublicRoomsAnother,
                        child: _Pill(
                          key: const Key('explore_add_server'),
                          label: l10n.server,
                          icon: Icons.add,
                          onTap: onStartAdding,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              for (final option in DirectoryKind.values) ...[
                const SizedBox(width: 2),
                _Pill(
                  key: Key('explore_kind_${option.name}'),
                  label: option.label,
                  selected: kind == option,
                  onTap: () => onKind(option),
                ),
              ],
            ],
          ),
          if (serverError case final message?)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(
                message,
                style: context.text.timestamp.copyWith(color: colors.danger),
              ),
            ),
        ],
      ),
    );
  }
}

class _ServerInput extends StatelessWidget {
  const _ServerInput({required this.controller, required this.onSubmit});

  final TextEditingController controller;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: 180,
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.centerLeft,
      decoration: ShapeDecoration(
        color: colors.listItemHover,
        shape: context.shapes.row(),
      ),
      child: TextField(
        key: const Key('explore_server_input'),
        controller: controller,
        autofocus: true,
        onSubmitted: (_) => onSubmit(),
        style: context.text.timestamp.copyWith(color: colors.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          filled: false,
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          hintText: l10n.matrixOrgThenEnter,
          hintStyle: context.text.timestamp.copyWith(color: colors.textFaint),
        ),
      ),
    );
  }
}

/// A pill: a server, a kind, or an action.
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.icon,
    this.onRemove,
  });

  final String label;
  final VoidCallback onTap;
  final bool selected;
  final IconData? icon;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) {
        final color = selected || hovered
            ? colors.textPrimary
            : colors.textMuted;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 26,
          padding: EdgeInsets.only(left: 10, right: onRemove != null ? 4 : 10),
          decoration: ShapeDecoration(
            color: selected
                ? colors.cardSelected
                : hovered
                ? colors.listItemHover
                : null,
            shape: context.shapes.row(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon case final glyph?) ...[
                Icon(glyph, size: 14, color: color),
                const SizedBox(width: 4),
              ],
              Text(label, style: context.text.timestamp.copyWith(color: color)),
              if (onRemove case final remove?)
                AnimatedOpacity(
                  opacity: hovered ? 1 : 0,
                  duration: const Duration(milliseconds: 120),
                  child: AppTooltip(
                    message: l10n.takeOffList,
                    child: Hoverable(
                      key: Key('explore_remove_$label'),
                      onTap: remove,
                      builder: (context, over) => Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          Icons.close,
                          size: 13,
                          color: over ? colors.textPrimary : colors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The button at the end of a row.
class _ActionPill extends StatelessWidget {
  const _ActionPill({super.key, required this.label, required this.onTap});

  final String label;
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
          color: colors.textLink.withValues(alpha: hovered ? 0.3 : 0.18),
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

Widget _trailing(
  BuildContext context, {
  required Key key,
  required _JoinState? state,
  required bool joined,
  required bool knock,
  required bool space,
  required VoidCallback onJoin,
  VoidCallback? onOpen,
}) {
  if (state is _Joining) {
    return const Padding(
      padding: EdgeInsets.all(4),
      child: SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
  if (state is _Knocked) {
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Text(l10n.askedJoin, style: context.text.timestamp),
    );
  }
  if (joined) {
    return _ActionPill(key: key, label: l10n.open, onTap: onOpen ?? onJoin);
  }
  return _ActionPill(
    key: key,
    label: knock
        ? l10n.askJoin
        : space
        ? l10n.joinSpace
        : l10n.join,
    onTap: onJoin,
  );
}

class _DirectoryRow extends StatelessWidget {
  const _DirectoryRow({
    super.key,
    required this.room,
    required this.joined,
    required this.state,
    required this.onJoin,
    required this.onOpen,
  });

  final PublishedRoomsChunk room;
  final bool joined;
  final _JoinState? state;
  final VoidCallback onJoin;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final name = directoryName(room);
    final space = room.roomType == 'm.space';
    final alias = room.canonicalAlias;
    final details = [
      if (space) l10n.space,
      memberLabel(room.numJoinedMembers),
      if (room.topic case final topic? when topic.trim().isNotEmpty)
        topic.trim().replaceAll(RegExp(r'\s+'), ' '),
    ].join(' · ');

    return Hoverable(
      key: Key('explore_room_${room.roomId}'),
      cursor: joined ? SystemMouseCursors.click : MouseCursor.defer,
      onTap: joined ? onOpen : null,
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: ShapeDecoration(
          color: hovered ? colors.listItemHover : null,
          shape: context.shapes.row(),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MxAvatar(
              name: name,
              seed: room.roomId,
              mxcUri: room.avatarUrl?.toString(),
              size: 36,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EmojiText(
                    name,
                    style: context.text.username.copyWith(
                      fontSize: context.text.sized(13.5),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (alias != null && alias != name)
                    Text(
                      alias,
                      style: context.text.timestamp.copyWith(
                        color: colors.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  EmojiText(
                    details,
                    style: context.text.timestamp,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (state case _JoinFailed(:final message))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        message,
                        style: context.text.timestamp.copyWith(
                          color: colors.danger,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _trailing(
              context,
              key: Key('explore_join_${room.roomId}'),
              state: state,
              joined: joined,
              knock: room.joinRule == 'knock',
              space: space,
              onJoin: onJoin,
              onOpen: onOpen,
            ),
          ],
        ),
      ),
    );
  }
}

/// "Join #address" when what was typed is an address rather than words.
class _AddressRow extends StatelessWidget {
  const _AddressRow({
    required this.address,
    required this.state,
    required this.joined,
    required this.onJoin,
  });

  final String address;
  final _JoinState? state;
  final bool joined;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: colors.listItemHover,
                shape: context.shapes.avatar(36),
              ),
              child: Icon(Icons.tag, size: 18, color: colors.textMuted),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    address,
                    style: context.text.username.copyWith(
                      fontSize: context.text.sized(13.5),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    l10n.joinAddressListedNot,
                    style: context.text.timestamp,
                  ),
                  if (state case _JoinFailed(:final message))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        message,
                        style: context.text.timestamp.copyWith(
                          color: colors.danger,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _trailing(
              context,
              key: const Key('explore_join_address'),
              state: state,
              joined: joined,
              knock: false,
              space: false,
              onJoin: onJoin,
            ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.text, required this.loading});

  final String text;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.cardBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: EmojiText(
              text,
              key: const Key('explore_footer'),
              style: context.text.timestamp,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (loading)
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: colors.textMuted,
              ),
            ),
        ],
      ),
    );
  }
}
