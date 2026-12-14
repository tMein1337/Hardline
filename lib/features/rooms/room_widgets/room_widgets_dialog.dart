// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../core/util/open_link.dart';
import '../../../theme/theme_context.dart';
import 'room_widgets.dart';

/// The room's widgets: Jitsi conferences, pads and pages that somebody
/// pinned to it, as Element shows them beside the chat.
///
/// Hardline does not embed web pages, so each one opens in the browser,
/// a Jitsi conference straight on its own server. Whoever may change the
/// room's widgets can add a conference or a page, and remove one.
Future<void> showRoomWidgets(BuildContext context, Room room) =>
    showDialog<void>(
      context: context,
      builder: (_) => _RoomWidgetsDialog(room: room),
    );

class _RoomWidgetsDialog extends StatefulWidget {
  const _RoomWidgetsDialog({required this.room});

  final Room room;

  @override
  State<_RoomWidgetsDialog> createState() => _RoomWidgetsDialogState();
}

class _RoomWidgetsDialogState extends State<_RoomWidgetsDialog> {
  late Future<List<RoomWidget>> _widgets = fetchRoomWidgets(widget.room);
  String? _error;

  void _reload() => setState(() => _widgets = fetchRoomWidgets(widget.room));

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
      _reload();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _open(RoomWidget item) async {
    final client = widget.room.client;
    final me = widget.room.unsafeGetUserFromMemoryOrFallback(client.userID!);
    final uri = item.launchUri(
      userId: client.userID!,
      roomId: widget.room.id,
      displayName: me.calcDisplayname(),
      avatarUrl: me.avatarUrl?.toString() ?? '',
    );
    if (uri == null) {
      setState(() => _error = 'This widget has no web address Hardline opens.');
      return;
    }
    await openExternalUrl(context, uri);
  }

  Future<void> _addJitsi() async {
    final domain = await _ask(
      title: 'Add a Jitsi conference',
      label: 'Jitsi server',
      initial: kDefaultJitsiDomain,
      note:
          'Everyone in the room can join it from here or from Element. '
          'The server sees who joins.',
    );
    if (domain == null || domain.isEmpty) return;
    await _run(() => addJitsiWidget(widget.room, domain: domain));
  }

  Future<void> _addPage() async {
    final address = await _ask(
      title: 'Add a website',
      label: 'Address',
      initial: 'https://',
      note: 'Shown to everyone in the room as an app to open.',
    );
    final url = address == null ? null : Uri.tryParse(address);
    if (url == null || !url.isScheme('https') || url.host.isEmpty) {
      if (address != null) {
        setState(() => _error = 'Expected an https:// address.');
      }
      return;
    }
    await _run(() => addWebWidget(widget.room, name: url.host, url: url));
  }

  Future<String?> _ask({
    required String title,
    required String label,
    required String initial,
    required String note,
  }) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('room_widgets_ask'),
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(labelText: label),
                onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
              ),
              const SizedBox(height: 10),
              Text(note, style: context.text.timestamp),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final muted = context.text.timestamp;
    final canEdit = canEditWidgets(widget.room);

    return AlertDialog(
      title: const Text('Widgets'),
      content: SizedBox(
        width: 460,
        child: FutureBuilder<List<RoomWidget>>(
          future: _widgets,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final items = snapshot.data ?? const <RoomWidget>[];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (snapshot.hasError)
                  Text('Could not load: ${snapshot.error}', style: muted)
                else if (items.isEmpty)
                  Text('This room has no widgets.', style: muted)
                else
                  for (final item in items)
                    ListTile(
                      key: Key('room_widget_${item.stateKey}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        item.isJitsi
                            ? Icons.videocam_outlined
                            : Icons.widgets_outlined,
                        color: colors.textMuted,
                      ),
                      title: Text(item.label, style: context.text.messageBody),
                      subtitle: Text(
                        [
                          (item.jitsiConference ?? Uri.tryParse(item.url))
                                  ?.host ??
                              item.url,
                          if (item.sender case final sender?)
                            'added by ${displaySafeName(widget.room.unsafeGetUserFromMemoryOrFallback(sender).calcDisplayname())}',
                        ].join(' · '),
                        style: muted,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => _open(item),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => _open(item),
                            child: Text(item.isJitsi ? 'Join' : 'Open'),
                          ),
                          if (canEdit)
                            IconButton(
                              tooltip: 'Remove from the room',
                              icon: const Icon(Icons.close, size: 18),
                              color: colors.textMuted,
                              onPressed: () =>
                                  _run(() => removeWidget(widget.room, item)),
                            ),
                        ],
                      ),
                    ),
                const SizedBox(height: 8),
                Text(
                  'Opens in your browser. A widget is a web page somebody in '
                  'the room chose, and it can be given your name and user ID '
                  'when you open it.',
                  style: muted,
                ),
                if (_error case final error?) ...[
                  const SizedBox(height: 8),
                  Text(error, style: muted.copyWith(color: colors.danger)),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        if (canEdit) ...[
          TextButton.icon(
            key: const Key('room_widgets_add_jitsi'),
            onPressed: _addJitsi,
            icon: const Icon(Icons.videocam_outlined, size: 18),
            label: const Text('Add Jitsi'),
          ),
          TextButton.icon(
            key: const Key('room_widgets_add_page'),
            onPressed: _addPage,
            icon: const Icon(Icons.add_link, size: 18),
            label: const Text('Add website'),
          ),
        ],
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
