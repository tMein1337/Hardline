// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/avatar_uri_provider.dart';
import '../../../core/util/byte_format.dart';
import '../../../core/util/display_name.dart';
import '../../../core/util/time_format.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../shell/floating/floating_card.dart';
import '../attachments/attachment_download.dart';
import '../attachments/media_prefs.dart';
import '../attachments/attachment_kind.dart';
import '../attachments/file_types.dart';
import '../attachments/image_copy.dart';
import '../attachments/open_policy.dart';
import '../attachments/text_files.dart';
import '../timeline_provider.dart';
import 'open_copies.dart';
import 'viewer_items.dart';
import '../../../l10n/l10n.dart';
import '../../common/bounded_image.dart';
import '../../common/homeserver_image.dart';
import '../../../core/matrix/media_limit.dart';
import '../../common/notice.dart';
import '../../common/emoji_text.dart';

/// One viewer for every kind of attachment, in the floating layouts: the
/// picture, the poster of a video, the text of a text file, or the file's
/// icon — with arrows to the other attachments sent together, and a floating
/// bar of what can be done with the one on show.
class AttachmentViewer extends ConsumerStatefulWidget {
  const AttachmentViewer({super.key, required this.items, required this.start});

  final List<Event> items;
  final int start;

  static Future<void> open(BuildContext context, WidgetRef ref, Event event) {
    final roomId = event.roomId;
    final items = roomId == null
        ? [event]
        : viewerSiblings(
            ref.read(timelineControllerProvider(roomId)).items,
            event,
          );
    final start = items.indexWhere((e) => e.eventId == event.eventId);
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: context.colors.scrim.withValues(alpha: 0.85),
        transitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, _, _) =>
            AttachmentViewer(items: items, start: start < 0 ? 0 : start),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  ConsumerState<AttachmentViewer> createState() => _AttachmentViewerState();
}

class _AttachmentViewerState extends ConsumerState<AttachmentViewer> {
  late int _index = widget.start;
  final _zoom = TransformationController();
  bool _busy = false;

  /// The text of the text file on show, for "Copy all".
  TextFileLines? _text;

  Event get _event => widget.items[_index];

  /// Runs while a click may still be the second half of the double click that
  /// opened the viewer.
  final _opening = Timer(kDoubleClickWindow, () {});

  /// Whether [_opening] still ran when the current click was pressed.
  bool _openingClick = false;

  /// Closes after a click beside what is on show.
  void _closeFromBackground() {
    if (_openingClick || ModalRoute.of(context)?.isCurrent == false) return;
    final overlay = Navigator.of(context).overlay;
    Navigator.of(context).maybePop();
    if (overlay == null) return;
    // A closing route lets clicks through, so a double click would also press
    // what is below it.
    late final OverlayEntry shield;
    shield = OverlayEntry(
      builder: (_) => _ClickShield(
        onDone: () => shield
          ..remove()
          ..dispose(),
      ),
    );
    overlay.insert(shield);
  }

  @override
  void dispose() {
    _opening.cancel();
    _zoom.dispose();
    super.dispose();
  }

  void _go(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.items.length) return;
    setState(() {
      _index = next;
      _text = null;
      _zoom.value = Matrix4.identity();
    });
  }

  void _scale(double factor) {
    final current = _zoom.value.getMaxScaleOnAxis();
    final target = (current * factor).clamp(1.0, 8.0);
    _zoom.value = Matrix4.identity()..scaleByDouble(target, target, 1, 1);
    setState(() {});
  }

  Future<void> _run(Future<void> Function() action, String failure) async {
    if (_busy) return;
    setState(() => _busy = true);
    final notices = Notices.maybeOf(context);
    try {
      await action();
    } catch (error) {
      notices?.failed('$failure: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Puts the picture on show on the clipboard and says so.
  Future<void> _copyImage(Event event) => _run(() async {
    await copyImageToClipboard(event);
    if (!mounted) return;
    Notices.maybeOf(context)?.done(l10n.imageCopied);
  }, l10n.couldNotCopyImage);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final event = _event;
    final kind = attachmentKindOf(event);
    final name = attachmentFileName(attachmentName(event));
    final isText = kind == AttachmentKind.file && canPreviewText(event);
    final isImage = kind == AttachmentKind.image;
    final count = widget.items.length;
    final sender = displaySafeName(
      event.senderFromMemoryOrFallback.calcDisplayname(),
    );
    final where = count == 1
        ? l10n.onlyFileHere
        : l10n.indexnumberCountSender(_index + 1, count, sender);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
        if (isImage) ...{
          const SingleActivator(LogicalKeyboardKey.keyC, control: true): () =>
              unawaited(_copyImage(event)),
          const SingleActivator(LogicalKeyboardKey.keyC, meta: true): () =>
              unawaited(_copyImage(event)),
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: const Key('attachment_viewer'),
          backgroundColor: Colors.transparent,
          body: Listener(
            onPointerDown: (_) => _openingClick = _opening.isActive,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _closeFromBackground,
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(72, 72, 72, 96),
                    child: KeyedSubtree(
                      key: ValueKey(event.eventId),
                      child: switch (kind) {
                        AttachmentKind.image => _ImagePane(
                          event: event,
                          zoom: _zoom,
                          onClickBeside: _closeFromBackground,
                        ),
                        _ when isText => _TextPane(
                          event: event,
                          onLoaded: (lines) => _text = lines,
                        ),
                        _ => _FilePane(event: event, kind: kind),
                      },
                    ),
                  ),
                ),
                // Who sent it and which one this is.
                Positioned(
                  top: 16,
                  left: 16,
                  right: 16,
                  child: Row(
                    children: [
                      MxAvatar(
                        name: sender,
                        seed: event.senderId,
                        mxcUri: event.senderFromMemoryOrFallback.avatarUrl
                            ?.toString(),
                        size: 28,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            EmojiText(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.title.copyWith(
                                color: colors.textHeader,
                              ),
                            ),
                            Text(
                              [
                                ?_dimensions(event),
                                ?_size(event),
                                formatMessageTimestamp(event.originServerTs),
                                if (count > 1) where,
                              ].join(' · '),
                              key: const Key('viewer_meta'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.timestamp.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_index > 0)
                  Positioned(
                    left: 16,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _RoundButton(
                        key: const Key('viewer_previous'),
                        icon: Icons.chevron_left,
                        tooltip: l10n.previous,
                        onTap: () => _go(-1),
                      ),
                    ),
                  ),
                if (_index < count - 1)
                  Positioned(
                    right: 16,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _RoundButton(
                        key: const Key('viewer_next'),
                        icon: Icons.chevron_right,
                        tooltip: l10n.next,
                        onTap: () => _go(1),
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 20,
                  child: Center(
                    child: FloatingCard(
                      key: const Key('viewer_bar'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isImage) ...[
                            _BarButton(
                              icon: Icons.remove,
                              tooltip: l10n.zoomOut,
                              onTap: () => _scale(1 / 1.25),
                            ),
                            SizedBox(
                              width: 48,
                              child: Text(
                                '${(_zoom.value.getMaxScaleOnAxis() * 100).round()}%',
                                textAlign: TextAlign.center,
                                style: context.text.timestamp,
                              ),
                            ),
                            _BarButton(
                              icon: Icons.add,
                              tooltip: l10n.zoom,
                              onTap: () => _scale(1.25),
                            ),
                            const _BarDivider(),
                          ],
                          if (isText)
                            _BarButton(
                              key: const Key('viewer_copy'),
                              icon: Icons.copy_all_outlined,
                              tooltip: l10n.copyAll,
                              onTap: () {
                                final text = _text;
                                if (text == null) return;
                                unawaited(
                                  Clipboard.setData(
                                    ClipboardData(text: text.lines.join('\n')),
                                  ),
                                );
                              },
                            ),
                          if (isImage)
                            _BarButton(
                              key: const Key('viewer_copy_image'),
                              icon: Icons.copy_outlined,
                              tooltip: l10n.copyImage,
                              onTap: () => unawaited(_copyImage(event)),
                            ),
                          _BarButton(
                            key: const Key('viewer_download'),
                            icon: Icons.download_outlined,
                            tooltip: l10n.download,
                            onTap: () => unawaited(
                              _run(
                                () => saveAttachment(event),
                                l10n.couldNotSave,
                              ),
                            ),
                          ),
                          if (canOpenExternally(event))
                            _BarButton(
                              key: const Key('viewer_open'),
                              icon: Icons.open_in_new,
                              tooltip: l10n.openDefaultApp,
                              onTap: () => unawaited(
                                _run(
                                  () => openExternally(
                                    event,
                                    keepIn: ref
                                        .read(mediaPrefsProvider)
                                        .keepOpenedIn,
                                    copies: ref.read(openCopiesProvider),
                                  ),
                                  l10n.couldNotOpen,
                                ),
                              ),
                            ),
                          const _BarDivider(),
                          _BarButton(
                            key: const Key('viewer_close'),
                            icon: Icons.close,
                            tooltip: l10n.closeEsc,
                            onTap: () => Navigator.of(context).maybePop(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "2560 × 1440", when the event says.
String? _dimensions(Event event) {
  final info = event.content.tryGetMap<String, Object?>('info');
  final w = info?['w'];
  final h = info?['h'];
  return (w is int && h is int) ? '$w × $h' : null;
}

String? _size(Event event) {
  final size = event.content.tryGetMap<String, Object?>('info')?['size'];
  return size is int ? formatBytes(size) : null;
}

/// Takes every click for the length of a double click, then calls [onDone].
class _ClickShield extends StatefulWidget {
  const _ClickShield({required this.onDone});

  final VoidCallback onDone;

  @override
  State<_ClickShield> createState() => _ClickShieldState();
}

class _ClickShieldState extends State<_ClickShield> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(kDoubleClickWindow, widget.onDone);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const AbsorbPointer(child: SizedBox.expand());
}

class _ImagePane extends ConsumerStatefulWidget {
  const _ImagePane({
    required this.event,
    required this.zoom,
    required this.onClickBeside,
  });

  final Event event;
  final TransformationController zoom;

  /// A click inside the zoom area that missed the picture.
  final VoidCallback onClickBeside;

  @override
  ConsumerState<_ImagePane> createState() => _ImagePaneState();
}

class _ImagePaneState extends ConsumerState<_ImagePane> {
  static const _maxDecryptBytes = 60 * 1024 * 1024;

  late final Future<ImageProvider?> _image = _resolve();

  /// The pointers that are down in the zoom area.
  final _pointers = <int>{};

  /// The last pointer that went down on the picture.
  int? _onPicture;

  /// The press that closes the viewer if it stays a click.
  PointerDownEvent? _beside;

  void _pointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    final click =
        _pointers.length == 1 &&
        event.pointer != _onPicture &&
        event.buttons == kPrimaryButton;
    _beside = click ? event : null;
  }

  /// A press that moved too far is a drag, also when it comes back.
  void _pointerMove(PointerMoveEvent event) {
    final down = _beside;
    if (down == null || down.pointer != event.pointer) return;
    // Zoomed in, the picture follows a mouse after the smaller distance.
    final zoomed = widget.zoom.value.getMaxScaleOnAxis() > 1;
    final slop = zoomed && event.kind == PointerDeviceKind.mouse
        ? kPrecisePointerPanSlop
        : kTouchSlop;
    if ((event.position - down.position).distance > slop) _beside = null;
  }

  void _pointerUp(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    final click = _beside?.pointer == event.pointer;
    _beside = null;
    // A key may have closed the viewer or changed the picture meanwhile.
    if (click && mounted) widget.onClickBeside();
  }

  Future<ImageProvider?> _resolve() async {
    final event = widget.event;
    try {
      final uri = await event.getAttachmentUri(getThumbnail: false);
      if (uri != null) {
        if (!mounted) return null;
        return homeserverImage(
          uri,
          headers: ref.read(mediaRequestHeaders),
          client: event.room.client.httpClient,
        );
      }
      final size = event.infoMap.tryGet<int>('size');
      if (size != null && size > _maxDecryptBytes) return null;
      final file = await downloadAttachment(event, atMost: _maxDecryptBytes);
      return BoundedImage(MemoryImage(file.bytes));
    } catch (error) {
      debugPrint('Could not load ${event.eventId} full size: $error');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ImageProvider?>(
      future: _image,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final image = snapshot.data;
        if (image == null) {
          return Center(
            child: Text(
              l10n.couldNotLoadPicture,
              style: context.text.messageBody,
              textAlign: TextAlign.center,
            ),
          );
        }
        // The zoom area is larger than the picture and swallows clicks beside
        // it. A listener rather than a tap: the zoom area takes a mouse that
        // moves by more than two pixels for a drag. Until the picture has
        // loaded, all of it is background, as around the spinner.
        return Listener(
          onPointerDown: _pointerDown,
          onPointerMove: _pointerMove,
          onPointerUp: _pointerUp,
          onPointerCancel: (event) => _pointers.remove(event.pointer),
          child: InteractiveViewer(
            transformationController: widget.zoom,
            maxScale: 8,
            child: Center(
              child: Listener(
                // Called before the outer one.
                onPointerDown: (event) => _onPicture = event.pointer,
                child: Image(
                  key: const Key('viewer_image'),
                  image: image,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A text file: line numbers, find (Ctrl+F) and line wrapping.
class _TextPane extends StatefulWidget {
  const _TextPane({required this.event, required this.onLoaded});

  final Event event;
  final ValueChanged<TextFileLines> onLoaded;

  @override
  State<_TextPane> createState() => _TextPaneState();
}

class _TextPaneState extends State<_TextPane> {
  late final Future<TextFileLines> _lines = loadTextFile(widget.event).then((
    lines,
  ) {
    widget.onLoaded(lines);
    return lines;
  });
  final _find = TextEditingController();
  final _findFocus = FocusNode();
  bool _finding = false;
  bool _wrap = false;

  @override
  void dispose() {
    _find.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  void _openFind() {
    setState(() => _finding = true);
    _findFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mono = context.text.messageBody.copyWith(
      fontFamily: 'Cascadia Mono',
      fontFamilyFallback: const ['Consolas', 'Menlo', 'monospace'],
      fontSize: context.text.sized(12.5),
      height: 1.5,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _openFind,
      },
      child: FloatingCard(
        child: FutureBuilder<TextFileLines>(
          future: _lines,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Text(
                  l10n.couldNotReadFile2,
                  style: context.text.messageBody,
                ),
              );
            }
            final file = snapshot.data;
            if (file == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final query = _find.text.toLowerCase();
            final hits = query.isEmpty
                ? 0
                : file.lines
                      .where((line) => line.toLowerCase().contains(query))
                      .length;
            final digits = '${file.lines.length}'.length;

            final body = ListView.builder(
              key: const Key('viewer_text'),
              padding: const EdgeInsets.symmetric(vertical: 10),
              itemCount: file.lines.length + (file.cut ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == file.lines.length) {
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      l10n.fileGoesOnlyFirst(formatBytes(kMaxTextBytes)),
                      style: context.text.timestamp,
                    ),
                  );
                }
                final line = file.lines[index];
                final hit =
                    query.isNotEmpty && line.toLowerCase().contains(query);
                return Container(
                  color: hit ? colors.accent.withValues(alpha: 0.18) : null,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: digits * 9.0 + 8,
                        child: Text(
                          '${index + 1}',
                          textAlign: TextAlign.right,
                          style: mono.copyWith(color: colors.textFaint),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          line,
                          style: mono,
                          softWrap: _wrap,
                          overflow: _wrap
                              ? TextOverflow.visible
                              : TextOverflow.clip,
                        ),
                      ),
                    ],
                  ),
                );
              },
            );

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
                  child: Row(
                    children: [
                      Text(
                        l10n.linescountLines(file.lines.length),
                        style: context.text.timestamp,
                      ),
                      const Spacer(),
                      if (_finding) ...[
                        SizedBox(
                          width: 200,
                          child: TextField(
                            key: const Key('viewer_find'),
                            controller: _find,
                            focusNode: _findFocus,
                            onChanged: (_) => setState(() {}),
                            style: context.text.inputText,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: l10n.findFile,
                              prefixIcon: const Icon(Icons.search, size: 16),
                              suffixText: query.isEmpty ? null : '$hits',
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ] else
                        _BarButton(
                          icon: Icons.search,
                          tooltip: l10n.findFileCtrlF,
                          onTap: _openFind,
                        ),
                      _BarButton(
                        key: const Key('viewer_wrap'),
                        icon: Icons.wrap_text,
                        tooltip: _wrap ? l10n.doNotWrapLines : l10n.wrapLines,
                        selected: _wrap,
                        onTap: () => setState(() => _wrap = !_wrap),
                      ),
                    ],
                  ),
                ),
                Expanded(child: SelectionArea(child: body)),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A file with nothing to show inline: its icon, name and size. A video
/// shows its poster here; it plays in the default app.
class _FilePane extends StatelessWidget {
  const _FilePane({required this.event, required this.kind});

  final Event event;
  final AttachmentKind? kind;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final name = attachmentFileName(attachmentName(event));
    final size = event.infoMap.tryGet<int>('size');
    final mime = event.infoMap.tryGet<String>('mimetype');
    final type = fileTypeOf(name, mimeType: mime);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          FileTypeIcon(name: name, mimeType: mime, size: 96),
          EmojiText(name, style: context.text.title),
          Text(
            [
              type?.label ?? l10n.file,
              if (size != null) formatBytes(size),
            ].join(' · '),
            style: context.text.timestamp.copyWith(color: colors.textMuted),
          ),
          if (kind == AttachmentKind.video)
            Text(
              l10n.videosPlayDefaultApp,
              style: context.text.timestamp.copyWith(color: colors.textMuted),
            ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: hovered
                ? colors.cardSurface
                : colors.cardSurface.withValues(alpha: 0.6),
            border: Border.all(color: colors.cardBorder),
          ),
          child: Icon(icon, color: colors.textHeader),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 36,
          height: 36,
          decoration: ShapeDecoration(
            color: selected
                ? colors.cardSelected
                : hovered
                ? colors.listItemHover
                : null,
            shape: context.shapes.rounded(10),
          ),
          child: Icon(
            icon,
            size: 18,
            color: hovered || selected ? colors.textHeader : colors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _BarDivider extends StatelessWidget {
  const _BarDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 20,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: context.colors.divider,
  );
}
