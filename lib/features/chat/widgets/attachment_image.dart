// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/avatar_uri_provider.dart';
import '../../../theme/theme_context.dart';
import '../../../theme/color_slots.dart';
import '../attachments/attachment_kind.dart';
import 'attachment_icons.dart';
import 'image_viewer.dart';
import '../viewer/attachment_viewer.dart';
import '../../common/bounded_image.dart';
import '../../../core/matrix/media_limit.dart';

/// The inline preview ceiling. Past this an image is scaled down rather than
/// allowed to push the rest of the timeline off screen.
const _maxWidth = 400.0;
const _maxHeight = 350.0;

/// Fallback box when the event carries no dimensions — 16:9 at the max width.
const _fallbackWidth = _maxWidth;
const _fallbackHeight = 225.0;

/// Above this an encrypted image with no thumbnail is not worth pulling in full
/// just for a preview. Matches the SDK file cache ceiling in
/// `matrix_bootstrap.dart`.
const _maxInlineDecryptBytes = 10 * 1024 * 1024;

/// An inline image or video preview in the timeline.
///
/// The box is sized from `info.w`/`info.h` *before* the bytes are resolved, so
/// the row never jumps when the image lands. Our own sends carry those
/// dimensions too, because `PendingAttachment.toMatrixFile` runs
/// `MatrixImageFile.create` before handing the file to the SDK.
class AttachmentImage extends ConsumerStatefulWidget {
  const AttachmentImage({
    super.key,
    required this.event,
    required this.kind,
    required this.isPending,
  });

  final Event event;
  final AttachmentKind kind;
  final bool isPending;

  @override
  ConsumerState<AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends ConsumerState<AttachmentImage> {
  /// Resolved once per tile rather than through a provider family.
  ///
  /// `message_item.dart` is explicit that timeline events are SDK-mutated and
  /// deliberately kept out of provider state; keying a family on one would
  /// contradict that directly. `MessageList` already keys tiles by event id, so
  /// this State survives rebuilds and the SDK's own file cache absorbs repeats
  /// across scrolls.
  Future<ImageProvider?>? _image;

  @override
  void initState() {
    super.initState();
    _image = _resolve();
  }

  @override
  void didUpdateWidget(AttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A pending upload has no bytes on the server yet. When it lands, the event
    // gains a url and this has to be resolved again.
    if (oldWidget.isPending && !widget.isPending) {
      setState(() => _image = _resolve());
    }
  }

  Future<ImageProvider?> _resolve() => resolveAttachmentImage(
    widget.event,
    headers: ref.read(mediaRequestHeaders),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final floating = context.shapes.floating;
    final size = _boxFor(widget.event, max: floating ? _floatingMax : null);

    // Not clickable while it is still uploading: there is nothing on the
    // server to fetch at full size yet, and the viewer would open onto its own
    // error message. The floating layouts' viewer takes videos too.
    final openable =
        !widget.isPending &&
        widget.event.hasAttachment &&
        (widget.kind == AttachmentKind.image || floating);

    return GestureDetector(
      onTap: openable
          ? () => unawaited(
              floating
                  ? AttachmentViewer.open(context, ref, widget.event)
                  : ImageViewer.open(context, widget.event),
            )
          : null,
      child: MouseRegion(
        cursor: openable ? SystemMouseCursors.click : MouseCursor.defer,
        child: _body(context, colors, size),
      ),
    );
  }

  Widget _body(BuildContext context, AppPalette colors, Size size) {
    final length =
        widget.kind == AttachmentKind.video && context.shapes.floating
        ? _durationOf(widget.event)
        : null;
    return ClipPath(
      clipper: ShapeBorderClipper(
        shape: context.shapes.floating
            ? context.shapes.rounded(context.shapes.rowRadius + 4)
            : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: colors.attachmentPlaceholder),
            FutureBuilder<ImageProvider?>(
              future: _image,
              builder: (context, snapshot) {
                final image = snapshot.data;
                if (image == null) {
                  return Icon(
                    iconForAttachment(widget.kind),
                    color: colors.textMuted,
                    size: 32,
                  );
                }
                return Image(
                  image: image,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Icon(
                    iconForAttachment(widget.kind),
                    color: colors.textMuted,
                    size: 32,
                  ),
                );
              },
            ),
            // No inline playback in this version: that would mean a video
            // player dependency. The glyph marks it as a video and the card's
            // save button is how you get at it.
            if (widget.kind == AttachmentKind.video)
              Center(
                child: Icon(
                  Icons.play_circle_outline,
                  size: 48,
                  color: colors.textOnAccent,
                ),
              ),
            if (length != null)
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: ShapeDecoration(
                    color: colors.cardSurface.withValues(alpha: 0.85),
                    shape: context.shapes.rounded(6),
                  ),
                  child: Text(
                    length,
                    style: context.text.timestamp.copyWith(
                      color: colors.textHeader,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The floating layouts keep every thumbnail within 360 px either way, in
/// its own proportions.
const _floatingMax = 360.0;

/// Reserves the final box from the event's own dimensions.
Size _boxFor(Event event, {double? max}) {
  final info = event.infoMap;
  final width = info.tryGet<int>('w');
  final height = info.tryGet<int>('h');

  if (width == null || height == null || width <= 0 || height <= 0) {
    return max == null
        ? const Size(_fallbackWidth, _fallbackHeight)
        : Size(max, max * 9 / 16);
  }

  if (max != null) {
    final scale = math.min(1.0, math.min(max / width, max / height));
    return Size(width * scale, height * scale);
  }
  final scaled = math.min(width.toDouble(), _maxWidth);
  final ratio = height / width;
  return Size(scaled, math.min(scaled * ratio, _maxHeight));
}

/// "1:23" from a video's `info.duration`, in milliseconds.
String? _durationOf(Event event) {
  final ms = event.infoMap.tryGet<int>('duration');
  if (ms == null || ms <= 0) return null;
  final total = (ms / 1000).round();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = (total % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$seconds'
      : '$minutes:$seconds';
}

/// The picture for an image or video event, as small as the server offers.
///
/// Unencrypted media is fetched by URL; encrypted media is downloaded,
/// decrypted and cached by the SDK, and only when there is a thumbnail or the
/// file is small enough to decrypt in memory.
Future<ImageProvider?> resolveAttachmentImage(
  Event event, {
  required Map<String, String> headers,
}) async {
  if (!event.hasAttachment) return null;

  try {
    final uri = await event.getAttachmentUri(getThumbnail: true);

    // Unencrypted: an authenticated URL, the same shape mx_avatar.dart uses.
    if (uri != null) {
      return BoundedImage(NetworkImage(uri.toString(), headers: headers));
    }

    // Encrypted: getAttachmentUri returns null because the bytes on the
    // server are ciphertext and Image.network cannot do anything with them.
    // The SDK downloads, decrypts and caches instead.
    if (!_canDecryptInline(event)) return null;

    final file = await downloadAttachment(
      event,
      // Passing true without a thumbnail present throws rather than falling
      // back, so the presence check has to happen here.
      getThumbnail: event.hasThumbnail,
      // Loaded without a click: no more than a full picture shown inline may
      // have, whatever the event claims.
      atMost: _maxInlineDecryptBytes,
    );
    return BoundedImage(MemoryImage(file.bytes));
  } catch (error) {
    debugPrint('Could not load the attachment ${event.eventId}: $error');
    return null;
  }
}

bool _canDecryptInline(Event event) {
  if (event.hasThumbnail) return true;
  // The size is the sender's claim. Without one there is no telling how much
  // a download would pull into memory, so the full file waits for a click.
  final size = event.infoMap.tryGet<int>('size');
  return size != null && size <= _maxInlineDecryptBytes;
}
