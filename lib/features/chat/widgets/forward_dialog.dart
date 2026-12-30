// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../people/starting_chats.dart';
import '../../rooms/widgets/room_avatar.dart';
import '../../../core/matrix/group_chats.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../core/providers/matrix_tick_provider.dart';
import '../../../core/util/display_name.dart';
import '../../../theme/theme_context.dart';
import '../../activity/widgets/activity_section.dart';
import '../forwarding.dart';
import '../message_content.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// Picks rooms to forward [shown] into, and sends it to each one picked.
///
/// Every row has its own Send button and the dialog stays open after one is
/// pressed, so a message can go to several rooms in one visit — the same
/// shape as the "Follow someone" picker.
class ForwardDialog extends ConsumerStatefulWidget {
  const ForwardDialog({super.key, required this.shown});

  /// The message as it is on screen: the newest edit, if any.
  final Event shown;

  static Future<void> show(BuildContext context, Event shown) => showDialog(
    context: context,
    builder: (context) => ForwardDialog(shown: shown),
  );

  @override
  ConsumerState<ForwardDialog> createState() => _ForwardDialogState();
}

enum _SendState { sending, sent, failed }

class _ForwardDialogState extends ConsumerState<ForwardDialog> {
  final _controller = TextEditingController();
  String _query = '';

  /// Per room id. Kept for the life of the dialog, so a room already sent to
  /// still says so after the search has hidden and shown it again.
  final Map<String, _SendState> _sent = {};

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send(Room room) async {
    if (isHeldBack(context, room.id)) return;
    setState(() => _sent[room.id] = _SendState.sending);
    _SendState result;
    try {
      await forwardMessage(room, widget.shown);
      result = _SendState.sent;
    } catch (error) {
      debugPrint('Could not forward a message to ${room.id}: $error');
      result = _SendState.failed;
    }
    if (mounted) setState(() => _sent[room.id] = result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    ref.watch(matrixTickProvider);
    final client = ref.watch(clientProvider);
    final starting = ref.watch(startingRoomsProvider);
    final query = _query.trim().toLowerCase();

    final rooms = [
      for (final room in forwardTargets(client, widget.shown))
        if (!starting.containsKey(room.id))
          (room: room, name: displaySafeName(room.shownName())),
    ];
    final matches = [
      for (final entry in rooms)
        if (query.isEmpty || entry.name.toLowerCase().contains(query)) entry,
    ];

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.forwardMessage, style: context.text.title),
      content: SizedBox(
        width: 420,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Preview(shown: widget.shown),
            const SizedBox(height: 12),
            TextField(
              key: const Key('forward_search'),
              controller: _controller,
              autofocus: true,
              style: context.text.inputText,
              decoration: InputDecoration(
                hintText: l10n.searchRoomsPeople,
                prefixIcon: Icon(Icons.search, size: 18),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        rooms.isEmpty ? l10n.thereNoRoomCan : l10n.noMatch,
                        textAlign: TextAlign.center,
                        style: context.text.subtitle,
                      ),
                    )
                  : ListView(
                      children: [
                        for (final entry in matches)
                          _TargetRow(
                            key: ValueKey(entry.room.id),
                            room: entry.room,
                            name: entry.name,
                            state: _sent[entry.room.id],
                            onSend: () => _send(entry.room),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('forward_done'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.done, style: TextStyle(color: colors.accent)),
        ),
      ],
    );
  }
}

/// One line of what is being forwarded, so the dialog says what it is about.
class _Preview extends StatelessWidget {
  const _Preview({required this.shown});

  final Event shown;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = copyableText(shown) ?? shown.body;
    final isText = editableMessageTypes.contains(shown.messageType);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(context.shapes.rowRadius),
        border: Border(left: BorderSide(color: colors.accent, width: 3)),
        color: colors.divider.withValues(alpha: 0.25),
      ),
      child: Row(
        children: [
          if (!isText) ...[
            Icon(
              shown.type == EventTypes.Sticker
                  ? Icons.emoji_emotions_outlined
                  : Icons.attach_file,
              size: 16,
              color: colors.textMuted,
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: EmojiText(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.subtitle,
            ),
          ),
        ],
      ),
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({
    super.key,
    required this.room,
    required this.name,
    required this.state,
    required this.onSend,
  });

  final Room room;
  final String name;
  final _SendState? state;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final direct = room.directChatMatrixID;
    return ActivityRow(
      avatar: RoomAvatar(
        name: name,
        seed: room.id,
        mxcUri: room.avatar?.toString(),
        faces: isGroupChat(room) ? groupFaces(room) : const [],
        size: 28,
      ),
      title: EmojiText(name),
      subtitle: Text(
        direct ??
            (isGroupChat(room)
                ? l10n.groupChat
                : room.encrypted
                ? l10n.encryptedRoom
                : l10n.room),
      ),
      trailing: switch (state) {
        _SendState.sending => const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        _SendState.sent => Row(
          key: Key('forward_sent_${room.id}'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check, size: 16, color: colors.accent),
            const SizedBox(width: 4),
            Text(l10n.sent, style: TextStyle(color: colors.accent)),
          ],
        ),
        _SendState.failed => TextButton(
          key: Key('forward_retry_${room.id}'),
          onPressed: onSend,
          child: Text(l10n.failedRetry, style: TextStyle(color: colors.danger)),
        ),
        null => TextButton(
          key: Key('forward_send_${room.id}'),
          onPressed: onSend,
          child: Text(l10n.send, style: TextStyle(color: colors.accent)),
        ),
      },
    );
  }
}
