// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Client, SyncStatus;
import 'package:mime/mime.dart';

import '../../../core/platform/file_dialog.dart';
import '../../../core/matrix/plain_sends.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../common/mxc_image.dart';
import '../../notifications/push_routes.dart';
import '../../phone/phone_layout.dart';
import '../../settings/widgets/settings_dialog.dart';
import '../../settings/widgets/settings_layout.dart';
import 'pack_store.dart';
import '../../../l10n/l10n.dart';

/// Edits one emoji/sticker pack: add images, rename their shortcodes, say
/// whether each is an emoji, a sticker or both, remove them. For a room's
/// pack also whether it is offered in every room.
///
/// Every change is written at once: the pack lives on the server, where
/// the emoji picker of this and every other client reads it.
Future<void> showPackEditor(
  BuildContext context, {
  required PackRef pack,
  required String title,
}) => showDialog<void>(
  context: context,
  builder: (_) => _PackEditor(pack: pack, title: title),
);

/// Fires whenever a sync is through.
final _syncedProvider = StreamProvider.autoDispose(
  (ref) => ref
      .watch(clientProvider)
      .onSyncStatus
      .stream
      .where((update) => update.status == SyncStatus.finished),
);

class _PackEditor extends ConsumerStatefulWidget {
  const _PackEditor({required this.pack, required this.title});

  final PackRef pack;
  final String title;

  @override
  ConsumerState<_PackEditor> createState() => _PackEditorState();
}

class _PackEditorState extends ConsumerState<_PackEditor> {
  late Map<String, Object?> _pack = readPack(
    ref.read(clientProvider),
    widget.pack,
  );

  /// Whether [_pack] is what the server has. It is saved whole.
  late bool _known = _isRead(ref.read(clientProvider));

  bool _isRead(Client client) =>
      knowsRooms(client) &&
      (widget.pack.isUser ||
          client.getRoomById(widget.pack.roomId!)?.partial == false);

  Future<void> _load(Client client) async {
    try {
      // The SDK leaves packs out until a room is opened.
      if (widget.pack.roomId case final id?) {
        await client.getRoomById(id)?.postLoad();
      }
    } catch (error) {
      debugPrint('Could not load the pack: $error');
      return;
    }
    if (!mounted || _known || !_isRead(client)) return;
    setState(() {
      _known = true;
      _pack = readPack(client, widget.pack);
    });
  }

  bool _busy = false;
  String? _error;

  Future<void> _save(Map<String, Object?> next) async {
    final before = _pack;
    setState(() {
      _pack = next;
      _busy = true;
      _error = null;
    });
    try {
      await writePack(ref.read(clientProvider), widget.pack, next);
    } catch (error) {
      if (mounted) {
        setState(() {
          _pack = before;
          _error = l10n.couldNotSaveError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final files = await fileDialog(
      () => openFiles(
        acceptedTypeGroups: [
          XTypeGroup(
            label: l10n.images,
            extensions: ['png', 'gif', 'webp', 'jpg', 'jpeg'],
          ),
        ],
      ),
    );
    if (files.isEmpty || !mounted) return;
    final client = ref.read(clientProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    var next = _pack;
    try {
      for (final file in files) {
        // The XFile itself, not dart:io: in a browser it has a `blob:`
        // address and no path, and its name only on the XFile.
        final bytes = await file.readAsBytes();
        final name = file.name;
        final mime = lookupMimeType(name, headerBytes: bytes) ?? 'image/png';
        final uri = await client.uploadContent(
          bytes,
          filename: name,
          contentType: mime,
        );
        int? width;
        int? height;
        try {
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          width = frame.image.width;
          height = frame.image.height;
          frame.image.dispose();
          codec.dispose();
        } catch (_) {
          // Sizes are a hint for layout; an image without them still works.
        }
        next = withImage(next, shortcodeFor(name, packImages(next).keys), {
          'url': uri.toString(),
          'info': {
            'mimetype': mime,
            'size': bytes.length,
            'w': ?width,
            'h': ?height,
          },
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = l10n.couldNotUploadError(error));
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!identical(next, _pack)) await _save(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final client = ref.watch(clientProvider);
    if (!_known) {
      ref.watch(_syncedProvider);
      if (knowsRooms(client)) unawaited(_load(client));
    }
    final editable = _known && canEditPack(client, widget.pack);
    final images = packImages(_pack);
    final packInfo = _pack['pack'];
    final name = packInfo is Map ? packInfo['display_name'] as String? : null;

    final isSpace =
        !widget.pack.isUser &&
        (client.getRoomById(widget.pack.roomId!)?.isSpace ?? false);

    return SettingsDialog(
      width: 560,
      scrolls: false,
      title: name ?? widget.title,
      trailing: editable
          // The images being uploaded go into the pack at the end.
          ? UnsavedInput(
              unsaved: () => _busy,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  if (_busy)
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  TextButton(
                    key: const Key('pack_add'),
                    onPressed: _busy ? null : _add,
                    child: Text(l10n.addImages),
                  ),
                ],
              ),
            )
          : null,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.done),
        ),
      ],
      children: [
        if (!widget.pack.isUser)
          SettingsToggleRow(
            key: const Key('pack_everywhere'),
            value: isPackEverywhere(client, widget.pack),
            title: l10n.useTheseEveryRoom,
            subtitle: l10n.otherwiseTheyOfferedOnly(isSpace ? 'space' : 'chat'),
            onChanged: (on) async {
              await setPackEverywhere(client, widget.pack, on);
              if (mounted) setState(() {});
            },
          ),
        if (!editable) SettingsDialogText(l10n.cannotChangeRoomS, small: true),
        if (_error case final message?)
          Text(
            message,
            style: settingsNoteStyle(context).copyWith(color: colors.danger),
          ),
        if (images.isEmpty)
          SettingsDialogText(l10n.noImagesYet)
        else
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final MapEntry(key: code, value: image)
                      in images.entries)
                    _ImageRow(
                      key: ValueKey(code),
                      shortcode: code,
                      url: image['url'] as String? ?? '',
                      usage: usageOf(image, _pack),
                      enabled: editable && !_busy,
                      onRename: (to) =>
                          _save(withRenamedImage(_pack, code, to)),
                      onUsage: (usage) => _save(withUsage(_pack, code, usage)),
                      onRemove: () => _save(withoutImage(_pack, code)),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ImageRow extends StatefulWidget {
  const _ImageRow({
    super.key,
    required this.shortcode,
    required this.url,
    required this.usage,
    required this.enabled,
    required this.onRename,
    required this.onUsage,
    required this.onRemove,
  });

  final String shortcode;
  final String url;
  final Set<PackUsage> usage;
  final bool enabled;
  final ValueChanged<String> onRename;
  final ValueChanged<Set<PackUsage>> onUsage;
  final VoidCallback onRemove;

  @override
  State<_ImageRow> createState() => _ImageRowState();
}

class _ImageRowState extends State<_ImageRow> {
  late final _name = TextEditingController(text: widget.shortcode);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _commit() {
    final to = _name.text.trim().replaceAll(RegExp(r'[\s:]+'), '_');
    if (to.isEmpty || to == widget.shortcode) {
      _name.text = widget.shortcode;
      return;
    }
    widget.onRename(to);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget chip(PackUsage usage, String label) {
      final on = widget.usage.contains(usage);
      return Semantics(
        toggled: on,
        child: Hoverable(
          focusable: true,
          onTap: !widget.enabled
              ? null
              : () {
                  final next = {...widget.usage};
                  on ? next.remove(usage) : next.add(usage);
                  // Neither would mean "both" on the wire; keep at least one.
                  if (next.isNotEmpty) widget.onUsage(next);
                },
          builder: (context, hovered) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 28,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: ShapeDecoration(
              color: on
                  ? colors.switchOn
                  : Color.alphaBlend(
                      colors.textHeader.withValues(alpha: hovered ? 0.1 : 0),
                      colors.inputBackgroundAlt,
                    ),
              shape: context.shapes.row(),
            ),
            child: Text(
              label,
              style: context.text.buttonLabel.copyWith(
                fontSize: context.text.sized(12.5),
                fontWeight: FontWeight.w600,
                color: on
                    ? onSwitchColor(context)
                    : hovered
                    ? colors.textHeader
                    : colors.textMuted,
              ),
            ),
          ),
        ),
      );
    }

    final picture = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: colors.textHeader.withValues(alpha: 0.06),
        shape: context.shapes.rounded(11),
      ),
      child: MxcThumbnail(mxc: widget.url, size: 30),
    );
    final name = UnsavedInput(
      unsaved: () => _name.text != widget.shortcode,
      child: TextField(
        controller: _name,
        enabled: widget.enabled,
        style: context.text.timestamp.copyWith(
          fontSize: context.text.sized(13),
          color: colors.textHeader,
        ),
        decoration: settingsFieldDecoration(context),
        onSubmitted: (_) => _commit(),
        onTapOutside: (_) => _commit(),
      ),
    );
    final uses = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        chip(PackUsage.emoticon, l10n.emoji),
        chip(PackUsage.sticker, l10n.sticker),
        IconButton(
          tooltip: l10n.remove,
          iconSize: 18,
          icon: Icon(Icons.delete_outline, color: colors.textMuted),
          onPressed: widget.enabled ? widget.onRemove : null,
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      // A phone has no room for the name beside everything else.
      child: isPhoneLayout(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    picture,
                    Expanded(child: name),
                  ],
                ),
                uses,
              ],
            )
          : Row(
              spacing: 12,
              children: [
                picture,
                Expanded(child: name),
                uses,
              ],
            ),
    );
  }
}
