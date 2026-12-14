// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../search/search_indexer.dart';
import '../../search/search_prefs.dart';
import '../widgets/settings_layout.dart';

/// The search index on this computer: the switch, what it holds, and a way to
/// throw it away.
class SearchSettings extends ConsumerWidget {
  const SearchSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final indexer = ref.watch(searchIndexerProvider);
    final enabled = ref.watch(searchIndexEnabledProvider);
    final text = context.text;

    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchTile(
            key: const Key('search_index_switch'),
            value: enabled,
            title: 'Index messages on this computer',
            subtitle:
                '• Needed to search encrypted rooms\n'
                '• Kept in the account database, encrypted with it',
            onChanged: ref.read(searchIndexEnabledProvider.notifier).set,
          ),
          if (indexer.available)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      indexer.messages == 0
                          ? 'The index is empty'
                          : '${indexer.messages} messages in '
                                '${indexer.rooms} '
                                '${indexer.rooms == 1 ? 'room' : 'rooms'}',
                      key: const Key('search_index_stats'),
                      style: text.timestamp,
                    ),
                  ),
                  TextButton(
                    key: const Key('search_index_delete'),
                    onPressed: indexer.messages == 0
                        ? null
                        : () => _confirmDelete(context, ref),
                    child: const Text('Delete index…'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final enabled = ref.read(searchIndexEnabledProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete the search index?'),
        content: Text(
          enabled
              ? '• Encrypted rooms are not searchable for now\n'
                    '• Messages are indexed again while the switch is on'
              : '• Encrypted rooms are no longer searchable',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('search_index_delete_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok ?? false) await ref.read(searchIndexerProvider.notifier).clear();
  }
}
