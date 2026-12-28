// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../core/util/display_name.dart';
import '../../../core/util/open_link.dart';
import '../../../theme/theme_context.dart';
import 'room_widgets.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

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
      setState(() => _error = l10n.widgetHasNoWeb);
      return;
    }
    // Whoever may change the room's widgets chose this address. Ask before
    // it goes to the browser, and say what it is told about you.
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.openWidgetHost(uri.host)),
        content: Text(
          item.jitsiConference != null
              ? l10n.widgetGetsYourName
              : item.sharesIdentity
              ? l10n.widgetGetsYourIdentity
              : l10n.widgetOpensInBrowser,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('room_widget_open_confirm'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(l10n.open),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await openExternalUrl(context, uri);
  }

  Future<void> _addJitsi() async {
    final domain = await _ask(
      title: l10n.addJitsiConference,
      label: l10n.jitsiServer,
      initial: kDefaultJitsiDomain,
      note: l10n.everyoneRoomCanJoin,
    );
    if (domain == null || domain.isEmpty) return;
    await _run(() => addJitsiWidget(widget.room, domain: domain));
  }

  Future<void> _addPage() async {
    final address = await _ask(
      title: l10n.addWebsite,
      label: l10n.address,
      initial: 'https://',
      note: l10n.shownEveryoneRoomApp,
    );
    final url = address == null ? null : Uri.tryParse(address);
    if (url == null || !url.isScheme('https') || url.host.isEmpty) {
      if (address != null) {
        setState(() => _error = l10n.expectedHttpsAddress);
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
        title: EmojiText(title),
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
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text(l10n.add),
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
      title: Text(l10n.widgets2),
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
                  Text(l10n.couldNotLoadError(snapshot.error!), style: muted)
                else if (items.isEmpty)
                  Text(l10n.roomHasNoWidgets, style: muted)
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
                      title: EmojiText(
                        item.label,
                        style: context.text.messageBody,
                      ),
                      subtitle: Text(
                        [
                          (item.jitsiConference ?? Uri.tryParse(item.url))
                                  ?.host ??
                              item.url,
                          if (item.sender case final sender?)
                            l10n.addedSender(
                              displaySafeName(
                                widget.room
                                    .unsafeGetUserFromMemoryOrFallback(sender)
                                    .calcDisplayname(),
                              ),
                            ),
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
                            child: Text(item.isJitsi ? l10n.join : l10n.open),
                          ),
                          if (canEdit)
                            IconButton(
                              tooltip: l10n.removeRoom,
                              icon: const Icon(Icons.close, size: 18),
                              color: colors.textMuted,
                              onPressed: () =>
                                  _run(() => removeWidget(widget.room, item)),
                            ),
                        ],
                      ),
                    ),
                const SizedBox(height: 8),
                Text(l10n.opensBrowserWidgetWeb, style: muted),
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
            label: Text(l10n.addJitsi),
          ),
          TextButton.icon(
            key: const Key('room_widgets_add_page'),
            onPressed: _addPage,
            icon: const Icon(Icons.add_link, size: 18),
            label: Text(l10n.addWebsite2),
          ),
        ],
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}
