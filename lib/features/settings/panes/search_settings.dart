// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../search/search_indexer.dart';
import '../../search/search_prefs.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

/// The search index on this computer: the switch, what it holds, and a way to
/// throw it away.
class SearchSettings extends ConsumerWidget {
  const SearchSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final indexer = ref.watch(searchIndexerProvider);
    final enabled = ref.watch(searchIndexEnabledProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: SettingsSwitchTile(
            key: const Key('search_index_switch'),
            value: enabled,
            title: l10n.indexMessagesComputer,
            subtitle: l10n.neededSearchEncryptedRooms,
            onChanged: ref.read(searchIndexEnabledProvider.notifier).set,
          ),
        ),
        // What the index holds is the "more" row's label; behind it, the
        // way to throw it away.
        if (indexer.available)
          SettingsMore(
            key: const Key('search_index_more'),
            label: indexer.messages == 0
                ? l10n.indexEmpty
                : l10n.indexStats(indexer.messages, indexer.rooms),
            children: [
              SettingsCard(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: SettingsRow(
                  title: l10n.searchIndexTitle,
                  subtitle: l10n.searchIndexKept,
                  trailing: TextButton(
                    key: const Key('search_index_delete'),
                    onPressed: indexer.messages == 0
                        ? null
                        : () => _confirmDelete(context, ref),
                    child: Text(
                      l10n.deleteIndex,
                      style: TextStyle(
                        color: indexer.messages == 0
                            ? null
                            : context.colors.danger,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final enabled = ref.read(searchIndexEnabledProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteSearchIndex),
        content: Text(
          enabled
              ? l10n.encryptedRoomsNotSearchable
              : l10n.encryptedRoomsNoLonger,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            key: const Key('search_index_delete_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok ?? false) await ref.read(searchIndexerProvider.notifier).clear();
  }
}
