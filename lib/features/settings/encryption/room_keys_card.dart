// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' show Client;

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../widgets/passphrase_prompt.dart';
import '../widgets/settings_layout.dart';
import '../widgets/text_prompt.dart';
import 'room_key_file.dart';
import 'room_keys.dart';
import '../../../l10n/l10n.dart';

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
          SettingsRow(
            title: l10n.roomKeys,
            subtitle: l10n.saveKeysEncryptedMessages,
            hint: l10n.fileLockedPassphraseChoose,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              OutlinedButton(
                key: const Key('room_keys_export'),
                onPressed: busy == null
                    ? () => exportRoomKeysToFile(
                        context,
                        ref.read(clientProvider),
                        onBusy: _setBusy,
                      )
                    : null,
                child: Text(l10n.exportLabel),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const Key('room_keys_import'),
                onPressed: busy == null ? () => _import(context) : null,
                child: Text(l10n.importLabel),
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

  Future<void> _import(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    // The container, not `ref`: the card can be gone by the
    // time the picker returns, and `ref` throws once it is.
    final providers = ProviderScope.containerOf(context, listen: false);
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(label: l10n.roomKeys, extensions: ['txt']),
        // Element names the file element-keys.txt, but people rename things.
        XTypeGroup(label: l10n.allFiles),
      ],
    );
    if (file == null || !context.mounted) return;

    final passphrase = await promptForText(
      context,
      title: l10n.importRoomKeys,
      description: l10n.enterPassphraseFileExported,
      hint: l10n.passphrase,
      confirmLabel: l10n.importLabel,
      obscure: true,
      trim: false,
    );
    if (passphrase == null || passphrase.isEmpty) return;

    _setBusy(l10n.unlockingFile);
    try {
      final contents = await file.readAsString();
      final client = providers.read(clientProvider);
      final result = await importRoomKeys(
        client,
        contents,
        passphrase,
        onProgress: (done, total) =>
            _setBusy(l10n.importingKeysDoneTotal(done, total)),
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.total == 0
                ? l10n.fileHasNoRoom
                : l10n.importedImportedTotalRoom(result.imported, result.total),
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
}

/// Asks for a passphrase and a place, and writes every room key of [client]
/// there. False when cancelled or failed; a failure is said in a snack bar.
///
/// [onBusy] gets what is running, and null at the end.
Future<bool> exportRoomKeysToFile(
  BuildContext context,
  Client client, {
  required void Function(String? message) onBusy,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final passphrase = await promptForNewPassphrase(
    context,
    title: l10n.exportRoomKeys,
    action: l10n.exportLabel,
    explanation: l10n.fileHoldsKeysEvery,
  );
  if (passphrase == null) return false;

  try {
    final path = await chooseSaveLocation(suggestedName: 'hardline-keys.txt');
    if (path == null) return false;
    onBusy(l10n.encryptingKeys);
    final export = await exportRoomKeys(client, passphrase);
    await writeChosenText(path, export.file);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          export.count == 1
              ? l10n.exportedRoomKey
              : l10n.exportedCountRoomKeys(export.count),
        ),
      ),
    );
    return true;
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(_describe(error))));
    return false;
  } finally {
    onBusy(null);
  }
}

String _describe(Object error) => switch (error) {
  RoomKeyFileException(:final message) => message,
  PathAccessException() => l10n.noPermissionWriteThere,
  FileSystemException() => l10n.couldNotReadWrite,
  _ => error.toString(),
};
