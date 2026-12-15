// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;

import '../../../core/matrix/transfers.dart';
import '../../../core/util/byte_format.dart';
import '../../../theme/theme_context.dart';
import '../attachments/attachment_download.dart';
import '../attachments/attachment_errors.dart';
import '../attachments/attachment_kind.dart';
import '../attachments/media_prefs.dart';
import '../attachments/open_policy.dart';
import '../attachments/file_types.dart';
import '../attachments/text_files.dart';
import '../viewer/attachment_viewer.dart';
import 'attachment_icons.dart';
import '../../../l10n/l10n.dart';

/// A non-previewable attachment: an icon, the name, the size and a save button.
/// The floating file card grows with the message column up to this width.
const kFileCardMaxWidth = 720.0;
const kFileCardMinWidth = 260.0;

class AttachmentCard extends ConsumerStatefulWidget {
  const AttachmentCard({
    super.key,
    required this.event,
    required this.kind,
    required this.isPending,
  });

  final Event event;
  final AttachmentKind kind;

  /// While true the bytes are still being uploaded, so there is nothing to
  /// download yet.
  final bool isPending;

  @override
  ConsumerState<AttachmentCard> createState() => _AttachmentCardState();
}

class _AttachmentCardState extends ConsumerState<AttachmentCard> {
  bool _saving = false;
  String? _error;

  /// The download behind the save, for its ring in the floating layouts.
  Transfer? _transfer;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await saveAttachment(
        widget.event,
        onStarted: (transfer) {
          if (mounted) setState(() => _transfer = transfer);
        },
      );
    } catch (error) {
      debugPrint('Could not save ${widget.event.eventId}: $error');
      if (mounted) setState(() => _error = describeAttachmentError(error));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _transfer = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (context.shapes.floating) {
      return LayoutBuilder(
        builder: (context, constraints) =>
            _floating(context, constraints.maxWidth),
      );
    }
    final colors = context.colors;
    final event = widget.event;
    final name = attachmentFileName(
      event.content.tryGet<String>('filename') ?? event.body,
    );
    final size = event.infoMap.tryGet<int>('size');
    final error = _error;

    return Container(
      constraints: const BoxConstraints(maxWidth: 400),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.attachmentCard,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.attachmentCardBorder),
      ),
      child: Row(
        children: [
          Icon(
            iconForAttachment(widget.kind),
            size: 32,
            color: colors.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  style: context.text.messageBody.copyWith(
                    color: colors.textLink,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  error ?? (size == null ? '' : formatBytes(size)),
                  style: context.text.timestamp.copyWith(
                    color: error == null ? colors.textMuted : colors.danger,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (!widget.isPending)
            IconButton(
              onPressed: _saving ? null : _save,
              iconSize: 20,
              color: error == null ? colors.textMuted : colors.danger,
              tooltip: error ?? l10n.save,
              icon: _saving
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: ListenableBuilder(
                        listenable: Transfers.instance,
                        builder: (context, _) => CircularProgressIndicator(
                          // Only the floating layouts count the bytes.
                          value: context.shapes.floating
                              ? _transfer?.fraction
                              : null,
                          strokeWidth: 2,
                          color: context.shapes.floating
                              ? colors.accent
                              : colors.textMuted,
                        ),
                      ),
                    )
                  : Icon(
                      error == null
                          ? Icons.download_outlined
                          : Icons.error_outline,
                    ),
            ),
        ],
      ),
    );
  }

  /// As wide as the message column allows, up to [kFileCardMaxWidth]: a
  /// long file name or line should not be cut off while there is room.
  double _floatingWidth(double available) {
    if (!available.isFinite) return kFileCardMaxWidth;
    return available.clamp(kFileCardMinWidth, kFileCardMaxWidth);
  }

  /// The card in the floating layouts: the file's own icon, name and size,
  /// and for a text file its first lines. Clicking it opens the viewer.
  Widget _floating(BuildContext context, double available) {
    final colors = context.colors;
    final shapes = context.shapes;
    final event = widget.event;
    final name = attachmentFileName(
      event.content.tryGet<String>('filename') ?? event.body,
    );
    final mime = event.infoMap.tryGet<String>('mimetype');
    final size = event.infoMap.tryGet<int>('size');
    final type = fileTypeOf(name, mimeType: mime);
    final error = _error;
    final text =
        !widget.isPending &&
        canPreviewText(event) &&
        ref.watch(mediaPrefsProvider).loadsOnItsOwn(event);
    final shape = shapes.rounded(
      shapes.rowRadius + 4,
      BorderSide(color: colors.attachmentCardBorder),
    );

    final header = Row(
      children: [
        FileTypeIcon(name: name, mimeType: mime, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                style: context.text.messageBody.copyWith(
                  color: colors.textHeader,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                error ??
                    [
                      if (size != null) formatBytes(size),
                      type?.label ??
                          p.extension(name).replaceFirst('.', '').toUpperCase(),
                    ].where((part) => part.isNotEmpty).join(' · '),
                style: context.text.timestamp.copyWith(
                  color: error == null ? colors.textMuted : colors.danger,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (!widget.isPending)
          IconButton(
            key: Key('attachment_save_${event.eventId}'),
            onPressed: _saving ? null : _save,
            iconSize: 20,
            color: error == null ? colors.textMuted : colors.danger,
            tooltip: error ?? l10n.download,
            icon: _saving
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: ListenableBuilder(
                      listenable: Transfers.instance,
                      builder: (context, _) => CircularProgressIndicator(
                        value: _transfer?.fraction,
                        strokeWidth: 2.2,
                        color: colors.accent,
                        backgroundColor: colors.divider,
                      ),
                    ),
                  )
                : Icon(
                    error == null
                        ? Icons.download_outlined
                        : Icons.error_outline,
                  ),
          ),
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: Key('attachment_card_${event.eventId}'),
        customBorder: shape,
        onTap: widget.isPending
            ? null
            : () => unawaited(AttachmentViewer.open(context, ref, event)),
        child: Ink(
          width: _floatingWidth(available),
          padding: const EdgeInsets.all(10),
          decoration: ShapeDecoration(
            color: colors.attachmentCard,
            shape: shape,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              header,
              if (text) ...[
                const SizedBox(height: 8),
                TextFilePeek(event: event),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The first lines of a text file inside its card: six lines high, scrolling
/// through the first 200.
class TextFilePeek extends StatefulWidget {
  const TextFilePeek({super.key, required this.event});

  final Event event;

  static const visibleLines = 6;
  static const maxLines = 200;

  @override
  State<TextFilePeek> createState() => _TextFilePeekState();
}

class _TextFilePeekState extends State<TextFilePeek> {
  late final Future<TextFileLines> _lines = loadTextFile(widget.event);
  final _sideways = ScrollController();

  @override
  void dispose() {
    _sideways.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mono = context.text.timestamp.copyWith(
      fontFamily: 'Cascadia Mono',
      fontFamilyFallback: const ['Consolas', 'Menlo', 'monospace'],
      color: colors.textPrimary,
      height: 1.45,
    );
    final lineHeight = (mono.fontSize ?? 12) * 1.45;
    return ClipPath(
      clipper: ShapeBorderClipper(shape: context.shapes.rounded(8)),
      child: Container(
        key: Key('text_peek_${widget.event.eventId}'),
        height: lineHeight * TextFilePeek.visibleLines + 12,
        color: colors.inputBackground,
        child: FutureBuilder<TextFileLines>(
          future: _lines,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(child: Text(l10n.couldNotReadFile2, style: mono));
            }
            final file = snapshot.data;
            if (file == null) {
              return const Center(
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            }
            final lines = file.lines.take(TextFilePeek.maxLines).toList();
            final digits = '${lines.length}'.length;
            final gutter = digits * 8.0 + 4;
            // Long lines scroll sideways instead of fading out: the text is
            // laid out at the width of its longest line.
            final longest = lines.fold(0, (most, l) => max(most, l.length));
            final measure = TextPainter(
              text: TextSpan(text: '0' * 10, style: mono),
              textDirection: TextDirection.ltr,
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();
            final textWidth = measure.width / 10 * longest + 4;
            measure.dispose();
            return LayoutBuilder(
              builder: (context, constraints) {
                final width = max(
                  constraints.maxWidth,
                  8 + gutter + 10 + textWidth + 8,
                );
                return Scrollbar(
                  controller: _sideways,
                  child: SingleChildScrollView(
                    key: Key('text_peek_sideways_${widget.event.eventId}'),
                    controller: _sideways,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: width,
                      height: constraints.maxHeight,
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: lines.length,
                        itemExtent: lineHeight,
                        itemBuilder: (context, index) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: gutter,
                                child: Text(
                                  '${index + 1}',
                                  textAlign: TextAlign.right,
                                  style: mono.copyWith(color: colors.textFaint),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  lines[index],
                                  style: mono,
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
