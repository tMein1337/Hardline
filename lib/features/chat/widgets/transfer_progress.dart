// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:matrix/matrix.dart';

import '../../../core/matrix/transfers.dart';
import '../../../core/util/byte_format.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import 'attachment_card.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// The running upload of a pending message, found by room, name and size.
Transfer? uploadOf(Event event) {
  final roomId = event.roomId;
  final size = event.infoMap.tryGet<int>('size');
  final name = event.content.tryGet<String>('filename') ?? event.body;
  if (roomId == null || size == null) return null;
  return Transfers.instance.uploadFor(roomId: roomId, name: name, size: size);
}

String _stage(Event event) => switch (event.fileSendingStatus) {
  FileSendingStatus.generatingThumbnail => l10n.preparing,
  FileSendingStatus.encrypting => l10n.encrypting,
  FileSendingStatus.uploading => l10n.uploading,
  null => l10n.sending,
};

Future<void> _cancel(Event event, Transfer? transfer) async {
  if (transfer != null) Transfers.instance.cancel(transfer);
  try {
    await event.cancelSend();
  } catch (error) {
    debugPrint('Could not cancel ${event.eventId}: $error');
  }
}

/// A ring over a picture or video being uploaded, with the way to stop it.
class UploadRing extends StatelessWidget {
  const UploadRing({super.key, required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListenableBuilder(
      listenable: Transfers.instance,
      builder: (context, _) {
        final transfer = uploadOf(event);
        final fraction = transfer?.fraction;
        return AppTooltip(
          message: fraction == null
              ? l10n.eventClickCancel(_stage(event))
              : l10n.uploadingFractionClickCancel((fraction * 100).round()),
          child: Hoverable(
            key: Key('upload_ring_${event.eventId}'),
            onTap: () => unawaited(_cancel(event, transfer)),
            builder: (context, hovered) => Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.cardSurface.withValues(alpha: 0.85),
              ),
              padding: const EdgeInsets.all(6),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: fraction,
                    strokeWidth: 3,
                    color: colors.accent,
                    backgroundColor: colors.divider,
                  ),
                  Icon(
                    Icons.close,
                    size: hovered ? 18 : 14,
                    color: colors.textHeader,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The progress of a file being uploaded, under its card.
class UploadBar extends StatelessWidget {
  const UploadBar({super.key, required this.event});

  final Event event;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListenableBuilder(
      listenable: Transfers.instance,
      builder: (context, _) {
        final transfer = uploadOf(event);
        final fraction = transfer?.fraction;
        final label = transfer == null || fraction == null
            ? _stage(event)
            : l10n.uploadingDoneTotal(
                formatBytes(transfer.done),
                formatBytes(transfer.total),
              );
        return LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            // As wide as the file card above it.
            width: constraints.maxWidth.isFinite
                ? constraints.maxWidth.clamp(
                    kFileCardMinWidth,
                    kFileCardMaxWidth,
                  )
                : kFileCardMaxWidth,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: fraction,
                            minHeight: 3,
                            backgroundColor: colors.attachmentPlaceholder,
                            color: colors.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: Key('upload_cancel_${event.eventId}'),
                    tooltip: l10n.cancelUpload,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    color: colors.textMuted,
                    onPressed: () => unawaited(_cancel(event, transfer)),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A ring in the chat header while anything is moving, opening the
/// Transfers card. Hidden when the list is empty.
class TransfersButton extends StatelessWidget {
  const TransfersButton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListenableBuilder(
      listenable: Transfers.instance,
      builder: (context, _) {
        final all = Transfers.instance.all;
        if (all.isEmpty) return const SizedBox.shrink();
        final running = all.where((t) => t.running).toList();
        final total = running.fold<int>(0, (sum, t) => sum + t.total);
        final done = running.fold<int>(0, (sum, t) => sum + t.done);
        final fraction = running.isEmpty
            ? 1.0
            : total > 0
            ? done / total
            : null;
        return AppTooltip(
          message: running.isEmpty
              ? l10n.transfers
              : l10n.transfersRunning(running.length),
          child: Hoverable(
            key: const Key('transfers_button'),
            onTap: () => showContextCard<void>(
              context,
              width: 320,
              builder: (_) => const TransfersCard(),
            ),
            builder: (context, hovered) => Container(
              width: 34,
              height: 34,
              decoration: ShapeDecoration(
                color: hovered ? colors.listItemHover : null,
                shape: context.shapes.rounded(10),
              ),
              padding: const EdgeInsets.all(9),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: fraction,
                    strokeWidth: 2.5,
                    color: running.isEmpty ? colors.success : colors.accent,
                    backgroundColor: colors.divider,
                  ),
                  Icon(
                    running.isEmpty ? Icons.check : Icons.swap_vert,
                    size: 10,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Every upload and download of this session, newest first.
class TransfersCard extends StatelessWidget {
  const TransfersCard({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ContextCardSurface(
      padding: const EdgeInsets.all(10),
      child: ListenableBuilder(
        listenable: Transfers.instance,
        builder: (context, _) {
          final all = Transfers.instance.all;
          return Column(
            key: const Key('transfers_card'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.transfers,
                      style: context.text.messageBody.copyWith(
                        color: colors.textHeader,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (all.any((t) => !t.running))
                    TextButton(
                      key: const Key('transfers_clear'),
                      onPressed: Transfers.instance.clearFinished,
                      child: Text(l10n.clearFinished),
                    ),
                ],
              ),
              if (all.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    l10n.nothingBeingSentSaved,
                    style: context.text.timestamp.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (final t in all) _TransferRow(t)],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TransferRow extends StatelessWidget {
  const _TransferRow(this.transfer);

  final Transfer transfer;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final t = transfer;
    final verb = t.kind == TransferKind.upload ? l10n.upload : l10n.download;
    final status = switch (t.state) {
      TransferState.running when t.paused =>
        t.total > 0
            ? l10n.doneTotalPaused(formatBytes(t.done), formatBytes(t.total))
            : l10n.paused,
      TransferState.running =>
        t.total > 0
            ? l10n.doneTotal(formatBytes(t.done), formatBytes(t.total))
            : '$verb running',
      TransferState.done =>
        t.kind == TransferKind.upload ? l10n.sent : l10n.saved2,
      TransferState.failed => '$verb failed',
      TransferState.cancelled => l10n.cancelled,
    };
    final statusColor = switch (t.state) {
      TransferState.failed => colors.danger,
      _ => colors.textMuted,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            t.kind == TransferKind.upload
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded,
            size: 16,
            color: colors.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EmojiText(
                  t.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.messageBody,
                ),
                if (t.running) ...[
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: t.fraction,
                      minHeight: 3,
                      backgroundColor: colors.attachmentPlaceholder,
                      // Grey while paused, as the board draws it.
                      color: t.paused ? colors.textMuted : colors.accent,
                    ),
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  status,
                  style: context.text.timestamp.copyWith(color: statusColor),
                ),
              ],
            ),
          ),
          if (t.running && t.pausable)
            IconButton(
              key: Key('transfer_pause_${t.id}'),
              tooltip: t.paused ? l10n.resume : l10n.pause,
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              color: colors.textMuted,
              onPressed: () => t.paused
                  ? Transfers.instance.resume(t)
                  : Transfers.instance.pause(t),
              icon: Icon(
                t.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              ),
            ),
          if (t.running && t.onCancel != null)
            IconButton(
              tooltip: l10n.cancel,
              iconSize: 14,
              visualDensity: VisualDensity.compact,
              color: colors.textMuted,
              onPressed: () => Transfers.instance.cancel(t),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }
}
