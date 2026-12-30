// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../theme/theme_context.dart';
import '../../../theme/typography.dart';
import '../../people/starting_chats.dart';
import 'source_view.dart';
import '../../../l10n/l10n.dart';

/// Developer tools for one room, as Element has them behind `/devtools`:
/// the room's state and account data as raw JSON, sending any event, and
/// the facts about the room that no settings page shows.
///
/// Nothing here is needed to chat. It is for finding out why a room behaves
/// as it does, and for the rare change no settings page offers.
Future<void> showDevtools(BuildContext context, Room room) => showDialog<void>(
  context: context,
  builder: (_) => _DevtoolsDialog(room: room),
);

class _DevtoolsDialog extends StatelessWidget {
  const _DevtoolsDialog({required this.room});

  final Room room;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Dialog(
      backgroundColor: colors.floatingSurface,
      // The lists and their scrollbars run to the edge, past round corners.
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 720,
        height: 600,
        child: DefaultTabController(
          length: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.developerTools,
                        style: context.text.title,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.close,
                      icon: Icon(Icons.close, color: colors.textMuted),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: colors.textHeader,
                unselectedLabelColor: colors.textMuted,
                indicatorColor: colors.accent,
                tabs: [
                  Tab(key: Key('devtools_info'), text: l10n.room),
                  Tab(key: Key('devtools_state'), text: l10n.state),
                  Tab(
                    key: Key('devtools_account_data'),
                    text: l10n.accountData,
                  ),
                  Tab(key: Key('devtools_send'), text: l10n.sendEvent),
                ],
              ),
              Divider(height: 1, color: colors.divider),
              Expanded(
                child: TabBarView(
                  children: [
                    _RoomInfo(room: room),
                    _StateExplorer(room: room),
                    _AccountDataExplorer(room: room),
                    _SendEvent(room: room),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

TextStyle _mono(BuildContext context) => context.text.messageBody.copyWith(
  fontFamily: AppTypography.monoFamily,
  fontFamilyFallback: AppTypography.monoFamilyFallback,
  fontSize: context.text.sized(12.5),
);

class _RoomInfo extends StatelessWidget {
  const _RoomInfo({required this.room});

  final Room room;

  @override
  Widget build(BuildContext context) {
    final create = room.getState(EventTypes.RoomCreate);
    final encryption = room.getState(EventTypes.Encryption);
    final me = room.client.userID;
    final rows = <(String, String)>[
      (l10n.roomID, room.id),
      (l10n.roomVersion, create?.content.tryGet<String>('room_version') ?? '1'),
      (l10n.created, create?.senderId ?? 'unknown'),
      if (room.canonicalAlias.isNotEmpty) (l10n.address, room.canonicalAlias),
      (l10n.joinRule, room.joinRules?.text ?? 'unknown'),
      (l10n.historyVisibility, room.historyVisibility?.text ?? 'unknown'),
      (l10n.guestAccess, room.guestAccess.text),
      (
        l10n.encryption,
        encryption?.content.tryGet<String>('algorithm') ?? l10n.notEncrypted,
      ),
      (l10n.membersJoined, '${room.summary.mJoinedMemberCount ?? 0}'),
      (l10n.membersInvited, '${room.summary.mInvitedMemberCount ?? 0}'),
      if (me != null) (l10n.powerLevel, '${room.getPowerLevelByUserId(me)}'),
      (l10n.fullyReadUp, room.fullyRead.isEmpty ? '—' : room.fullyRead),
      if (room.getState(EventTypes.RoomTombstone) case final tomb?)
        (
          l10n.replaced,
          tomb.content.tryGet<String>('replacement_room') ?? 'unknown',
        ),
    ];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 170,
                  child: Text(label, style: context.text.subtitle),
                ),
                Expanded(child: SelectableText(value, style: _mono(context))),
              ],
            ),
          ),
      ],
    );
  }
}

/// A two-level list (type, then key) that opens one JSON document.
class _Explorer extends StatefulWidget {
  const _Explorer({required this.entries, required this.empty});

  /// type → key → JSON. A type with a single empty key opens directly.
  final Map<String, Map<String, Object?>> entries;
  final String empty;

  @override
  State<_Explorer> createState() => _ExplorerState();
}

class _ExplorerState extends State<_Explorer> {
  String? _type;
  String? _key;
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = _type;
    final key = _key;

    Widget back(VoidCallback onTap, String label) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: onTap,
        icon: const Icon(Icons.arrow_back, size: 16),
        label: Text(label, overflow: TextOverflow.ellipsis),
      ),
    );

    if (type != null && key != null) {
      final keys = widget.entries[type]!;
      return ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        children: [
          back(
            () => setState(() {
              _key = null;
              if (keys.length == 1) _type = null;
            }),
            keys.length == 1 ? l10n.allTypes : type,
          ),
          JsonBlock(
            label: key.isEmpty ? type : '$type · $key',
            json: prettyJson(keys[key]),
          ),
        ],
      );
    }

    final List<String> names;
    if (type == null) {
      names = widget.entries.keys.toList()..sort();
    } else {
      names = widget.entries[type]!.keys.toList()..sort();
    }
    final shown = [
      for (final name in names)
        if (name.toLowerCase().contains(_filter.toLowerCase())) name,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 18),
              hintText: type == null ? l10n.filterTypes : l10n.filterKeys,
            ),
            onChanged: (value) => setState(() => _filter = value),
          ),
        ),
        if (type != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: back(
              () => setState(() {
                _type = null;
                _filter = '';
              }),
              l10n.allTypes,
            ),
          ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(
                    widget.empty,
                    style: context.text.subtitle.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final name = shown[index];
                    final count = type == null
                        ? widget.entries[name]!.length
                        : null;
                    return ListTile(
                      dense: true,
                      title: Text(
                        type != null && name.isEmpty ? l10n.emptyKey : name,
                        style: _mono(context),
                      ),
                      trailing: count != null && count > 1
                          ? Text('$count', style: context.text.timestamp)
                          : null,
                      onTap: () => setState(() {
                        _filter = '';
                        if (type != null) {
                          _key = name;
                          return;
                        }
                        _type = name;
                        final keys = widget.entries[name]!;
                        if (keys.length == 1) _key = keys.keys.single;
                      }),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _StateExplorer extends StatelessWidget {
  const _StateExplorer({required this.room});

  final Room room;

  @override
  Widget build(BuildContext context) => _Explorer(
    empty: l10n.nothingFound,
    entries: {
      for (final MapEntry(key: type, value: byKey) in room.states.entries)
        type: {
          for (final MapEntry(:key, :value) in byKey.entries)
            key: value is Event ? value.toJson() : value.toJson(),
        },
    },
  );
}

class _AccountDataExplorer extends StatelessWidget {
  const _AccountDataExplorer({required this.room});

  final Room room;

  @override
  Widget build(BuildContext context) => _Explorer(
    empty: l10n.nothingFound,
    entries: {
      l10n.room2: {
        for (final MapEntry(:key, :value) in room.roomAccountData.entries)
          key: value.toJson(),
      },
      l10n.account: {
        for (final MapEntry(:key, :value) in room.client.accountData.entries)
          key: value.toJson(),
      },
    },
  );
}

class _SendEvent extends StatefulWidget {
  const _SendEvent({required this.room});

  final Room room;

  @override
  State<_SendEvent> createState() => _SendEventState();
}

class _SendEventState extends State<_SendEvent> {
  final _type = TextEditingController();
  final _stateKey = TextEditingController();
  final _content = TextEditingController(text: '{\n  \n}');
  bool _isState = false;
  bool _sending = false;
  String? _error;
  String? _sent;

  @override
  void dispose() {
    _type.dispose();
    _stateKey.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final type = _type.text.trim();
    Map<String, Object?> content;
    try {
      final decoded = jsonDecode(_content.text);
      if (decoded is! Map<String, Object?>) {
        throw FormatException(l10n.contentMustJSONObject);
      }
      content = decoded;
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    if (type.isEmpty) {
      setState(() => _error = l10n.eventNeedsType);
      return;
    }
    if (!_isState && isHeldBack(context, widget.room.id)) return;
    setState(() {
      _sending = true;
      _error = null;
      _sent = null;
    });
    try {
      final room = widget.room;
      final id = _isState
          ? await room.client.setRoomStateWithKey(
              room.id,
              type,
              _stateKey.text,
              content,
            )
          : await room.sendEvent(content, type: type);
      if (mounted) setState(() => _sent = id);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          l10n.sendsExactlyWhatWritten,
          style: context.text.subtitle.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('devtools_send_type'),
                controller: _type,
                style: _mono(context),
                decoration: InputDecoration(
                  labelText: l10n.eventType,
                  hintText: 'm.room.message',
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilterChip(
              key: const Key('devtools_send_is_state'),
              label: Text(l10n.stateEvent),
              selected: _isState,
              onSelected: (value) => setState(() => _isState = value),
            ),
          ],
        ),
        if (_isState) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _stateKey,
            style: _mono(context),
            decoration: InputDecoration(
              labelText: l10n.stateKey,
              hintText: l10n.emptyMostRoomSettings,
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const Key('devtools_send_content'),
          controller: _content,
          style: _mono(context),
          minLines: 8,
          maxLines: 16,
          decoration: InputDecoration(labelText: l10n.contentJSON),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton(
              key: const Key('devtools_send_button'),
              onPressed: _sending ? null : _send,
              child: Text(_sending ? l10n.sending : l10n.send),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _error != null
                  ? Text(_error!, style: TextStyle(color: colors.danger))
                  : _sent != null
                  ? SelectableText(
                      l10n.sentSent(_sent!),
                      style: TextStyle(color: colors.success),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ],
    );
  }
}
