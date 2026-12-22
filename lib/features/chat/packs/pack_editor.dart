// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/mxc_image.dart';
import '../../notifications/push_routes.dart';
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
    final files = await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: l10n.images,
          extensions: ['png', 'gif', 'webp', 'jpg', 'jpeg'],
        ),
      ],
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
    final editable = canEditPack(client, widget.pack);
    final images = packImages(_pack);
    final packInfo = _pack['pack'];
    final name = packInfo is Map ? packInfo['display_name'] as String? : null;

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(name ?? widget.title, style: context.text.title),
      content: SizedBox(
        width: 520,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The images being uploaded go into the pack at the end.
            UnsavedInput(unsaved: () => _busy, child: const SizedBox.shrink()),
            if (!widget.pack.isUser)
              SwitchListTile(
                key: const Key('pack_everywhere'),
                contentPadding: EdgeInsets.zero,
                value: isPackEverywhere(client, widget.pack),
                title: Text(l10n.useTheseEveryRoom),
                subtitle: Text(l10n.otherwiseTheyOfferedOnly),
                onChanged: (on) async {
                  await setPackEverywhere(client, widget.pack, on);
                  if (mounted) setState(() {});
                },
              ),
            if (editable)
              Row(
                children: [
                  FilledButton.icon(
                    key: const Key('pack_add'),
                    onPressed: _busy ? null : _add,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(l10n.addImages),
                  ),
                  const SizedBox(width: 12),
                  if (_busy)
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              )
            else
              Text(l10n.cannotChangeRoomS, style: context.text.subtitle),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: colors.danger)),
            ],
            const SizedBox(height: 8),
            Expanded(
              child: images.isEmpty
                  ? Center(
                      child: Text(
                        l10n.noImagesYet,
                        style: context.text.subtitle,
                      ),
                    )
                  : ListView(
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
                            onUsage: (usage) =>
                                _save(withUsage(_pack, code, usage)),
                            onRemove: () => _save(withoutImage(_pack, code)),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.done),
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
    Widget chip(PackUsage usage, String label) => FilterChip(
      label: Text(label),
      visualDensity: VisualDensity.compact,
      selected: widget.usage.contains(usage),
      onSelected: !widget.enabled
          ? null
          : (on) {
              final next = {...widget.usage};
              on ? next.add(usage) : next.remove(usage);
              // Neither would mean "both" on the wire; keep at least one.
              if (next.isNotEmpty) widget.onUsage(next);
            },
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          MxcThumbnail(mxc: widget.url, size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: UnsavedInput(
              unsaved: () => _name.text != widget.shortcode,
              child: TextField(
                controller: _name,
                enabled: widget.enabled,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixText: ':',
                  suffixText: ':',
                ),
                onSubmitted: (_) => _commit(),
                onTapOutside: (_) => _commit(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          chip(PackUsage.emoticon, l10n.emoji),
          const SizedBox(width: 4),
          chip(PackUsage.sticker, l10n.sticker),
          IconButton(
            tooltip: l10n.remove,
            icon: Icon(Icons.delete_outline, color: colors.textMuted),
            onPressed: widget.enabled ? widget.onRemove : null,
          ),
        ],
      ),
    );
  }
}
