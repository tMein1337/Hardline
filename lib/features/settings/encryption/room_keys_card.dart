// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../widgets/passphrase_prompt.dart';
import '../widgets/settings_layout.dart';
import '../widgets/text_prompt.dart';
import 'room_key_file.dart';
import 'room_keys.dart';

/// The two buttons that move room keys through a file: export everything this
/// session holds, import a file from here or from another client.
///
/// Lives on the Sessions page next to the encryption state, because it is the
/// same question — "can I read my encrypted history?" — answered by hand.
class RoomKeysCard extends ConsumerStatefulWidget {
  const RoomKeysCard({super.key});

  @override
  ConsumerState<RoomKeysCard> createState() => _RoomKeysCardState();
}

class _RoomKeysCardState extends ConsumerState<RoomKeysCard> {
  /// What is running, for the line under the buttons. Null when idle.
  String? _busy;

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    return SettingsAsideCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsRow(
            title: 'Room keys',
            subtitle:
                'Save the keys to your encrypted messages in a file, or bring '
                'in a file from Element or another client.',
            hint:
                'The file is locked with a passphrase you choose and works in '
                'any Matrix client. Anyone with the file and the passphrase can '
                'read the messages those keys open.',
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton(
                key: const Key('room_keys_export'),
                onPressed: busy == null ? () => _export(context) : null,
                child: const Text('Export…'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const Key('room_keys_import'),
                onPressed: busy == null ? () => _import(context) : null,
                child: const Text('Import…'),
              ),
            ],
          ),
          if (busy != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(busy, style: context.text.subtitle)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _export(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final passphrase = await promptForNewPassphrase(
      context,
      title: 'Export room keys',
      action: 'Export',
      explanation:
          'The file holds the keys to every encrypted message this session '
          'can read, locked with this passphrase. Element and other Matrix '
          'clients can import it. Keep both somewhere safe: together they '
          'open your encrypted history.',
    );
    if (passphrase == null) return;

    final path = await chooseSaveLocation(suggestedName: 'hardline-keys.txt');
    if (path == null) return;

    _setBusy('Encrypting the keys…');
    try {
      final client = ref.read(clientProvider);
      final export = await exportRoomKeys(client, passphrase);
      await File(path).writeAsString(export.file, flush: true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            export.count == 1
                ? 'Exported 1 room key'
                : 'Exported ${export.count} room keys',
          ),
        ),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(_describe(error))));
    } finally {
      _setBusy(null);
    }
  }

  Future<void> _import(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Room keys', extensions: ['txt']),
        // Element names the file element-keys.txt, but people rename things.
        XTypeGroup(label: 'All files'),
      ],
    );
    if (file == null || !context.mounted) return;

    final passphrase = await promptForText(
      context,
      title: 'Import room keys',
      description:
          'Enter the passphrase this file was exported with. Keys you '
          'already have stay as they are unless the file has a better copy.',
      hint: 'Passphrase',
      confirmLabel: 'Import',
      obscure: true,
      trim: false,
    );
    if (passphrase == null || passphrase.isEmpty) return;

    _setBusy('Unlocking the file…');
    try {
      final contents = await file.readAsString();
      final client = ref.read(clientProvider);
      final result = await importRoomKeys(
        client,
        contents,
        passphrase,
        onProgress: (done, total) =>
            _setBusy('Importing keys: $done of $total'),
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.total == 0
                ? 'The file has no room keys in it'
                : 'Imported ${result.imported} of ${result.total} room keys',
          ),
        ),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(_describe(error))));
    } finally {
      _setBusy(null);
    }
  }

  void _setBusy(String? message) {
    if (mounted) setState(() => _busy = message);
  }

  static String _describe(Object error) => switch (error) {
    RoomKeyFileException(:final message) => message,
    PathAccessException() =>
      'No permission to write there. Pick another folder.',
    FileSystemException() =>
      'Could not read or write that file. It may have been moved or deleted.',
    _ => error.toString(),
  };
}
