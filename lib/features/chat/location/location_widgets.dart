// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../theme/theme_context.dart';
import '../widgets/message_link_opener.dart';
import 'geo.dart';
import '../../../l10n/l10n.dart';
import '../../common/emoji_text.dart';

/// An `m.location` message: where, and ways to look at it.
///
/// No map is drawn. A map means loading tiles from a map server, which
/// would tell that server who is reading about which place; opening the
/// point in a browser is the reader's own choice, and goes through the
/// usual link confirmation.
class LocationCard extends ConsumerWidget {
  const LocationCard({super.key, required this.event});

  final Event event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final location = readLocation(event.content);
    if (location == null) {
      return EmojiText(event.body, style: context.text.messageBody);
    }
    final point = location.point;
    final live =
        event.content['org.matrix.msc3488.asset'] is Map &&
        (event.content['org.matrix.msc3488.asset'] as Map)['type'] == 'm.self';
    return Container(
      key: const Key('location_card'),
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.all(12),
      decoration: ShapeDecoration(
        color: colors.attachmentCard,
        shape: context.shapes.rounded(
          10,
          BorderSide(color: colors.attachmentCardBorder),
        ),
      ),
      child: Row(
        children: [
          Icon(
            live ? Icons.my_location : Icons.place_outlined,
            color: colors.accent,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                EmojiText(
                  location.description ??
                      (live ? l10n.theirLocation : l10n.location),
                  style: context.text.messageBody.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.textHeader,
                  ),
                ),
                SelectableText(
                  point.uncertainty == null
                      ? point.label
                      : '${point.label} · ±${point.uncertainty!.round()} m',
                  style: context.text.timestamp,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.copyCoordinates,
            iconSize: 18,
            icon: Icon(Icons.copy_outlined, color: colors.textMuted),
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: point.label)),
          ),
          TextButton(
            key: const Key('location_open'),
            onPressed: () => openMessageLink(context, ref, point.openStreetMap),
            child: Text(l10n.openMap),
          ),
        ],
      ),
    );
  }
}

/// Asks for a place: coordinates, a `geo:` URI, or a map link, with an
/// optional description. Null when cancelled.
Future<({GeoPoint point, String description})?> askForLocation(
  BuildContext context,
) => showDialog(context: context, builder: (_) => const _LocationDialog());

class _LocationDialog extends StatefulWidget {
  const _LocationDialog();

  @override
  State<_LocationDialog> createState() => _LocationDialogState();
}

class _LocationDialogState extends State<_LocationDialog> {
  final _where = TextEditingController();
  final _description = TextEditingController();
  GeoPoint? _point;

  @override
  void dispose() {
    _where.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final point = _point;
    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.shareLocation, style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.pasteCoordinatesLinkOpenStreetMap,
              style: context.text.subtitle,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('location_where'),
              controller: _where,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.where,
                hintText: '52.5163, 13.3777',
                helperText: point?.label,
                errorText: _where.text.trim().isNotEmpty && point == null
                    ? l10n.notPlaceUnderstands
                    : null,
              ),
              onChanged: (text) =>
                  setState(() => _point = parseLocationInput(text)),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('location_description'),
              controller: _description,
              decoration: InputDecoration(labelText: l10n.descriptionOptional),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('location_send'),
          onPressed: point == null
              ? null
              : () => Navigator.of(
                  context,
                ).pop((point: point, description: _description.text)),
          child: Text(l10n.send),
        ),
      ],
    );
  }
}
