// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Encrypted rooms while the encryption library is not loaded: nothing is sent
/// there but a message that was confirmed, see `core/matrix/plain_sends.dart`.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap/vodozemac_bootstrap.dart';
import '../../core/matrix/hardline_client.dart';
import '../../core/providers/injected_providers.dart';
import '../../core/providers/matrix_tick_provider.dart';
import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../accounts/active_client.dart';
import '../common/emoji_text.dart';
import '../common/notice.dart';
import '../phone/phone_layout.dart';
import '../shell/floating/floating_card.dart';

/// Whether a room is encrypted and this app cannot encrypt.
final encryptionDownProvider = Provider.family<bool, String>((ref, roomId) {
  ref.watch(matrixTickProvider);
  final client = ref.watch(clientProvider);
  return !client.encryptionEnabled &&
      (client.getRoomById(roomId)?.encrypted ?? false);
});

/// Whether nothing is to be sent in [roomId] because it could not be
/// encrypted. Says so as well.
bool isEncryptionDown(
  BuildContext context,
  String roomId, {
  bool calling = false,
}) {
  final providers = ProviderScope.containerOf(context, listen: false);
  // Not [encryptionDownProvider], which can be a moment behind.
  final client = providers.read(clientProvider);
  if (client.encryptionEnabled ||
      !(client.getRoomById(roomId)?.encrypted ?? false)) {
    return false;
  }
  Notices.maybeOf(context)?.failed(
    calling ? l10n.encryptionDownNoCall : l10n.encryptionDownNothingSent,
  );
  return true;
}

/// What went wrong with "Try again".
enum RetryFailure {
  library,

  /// Loaded, but the homeserver could not be asked for what it takes.
  server,
}

/// "Try again": loads the library once more, and starts the encryption of the
/// open account.
class EncryptionRetry extends Notifier<({bool busy, RetryFailure? failure})> {
  @override
  ({bool busy, RetryFailure? failure}) build() => (busy: false, failure: null);

  Future<void> run() async {
    if (state.busy) return;
    state = (busy: true, failure: state.failure);
    RetryFailure? failure = RetryFailure.library;
    try {
      if (await retryEncryption()) {
        final client = ref.read(clientProvider);
        failure = client is HardlineClient && await client.startEncryption()
            ? null
            : RetryFailure.server;
      }
    } catch (error) {
      debugPrint('Could not load the encryption again: $error');
    }
    state = (busy: false, failure: failure);
    if (failure == null) {
      ref.read(encryptionLoadedLaterProvider.notifier).set();
      ref.read(matrixTickProvider.notifier).bump();
    }
  }
}

final encryptionRetryProvider =
    NotifierProvider<EncryptionRetry, ({bool busy, RetryFailure? failure})>(
      EncryptionRetry.new,
    );

/// What "Send anyway" on the card does. Null while the composer below it has
/// nothing that may be sent like that.
typedef SendAnyway = ValueNotifier<VoidCallback?>;

/// Hands the [SendAnyway] of a card to the composer below it.
class SendAnywayScope extends InheritedWidget {
  const SendAnywayScope({super.key, required this.send, required super.child});

  final SendAnyway send;

  static SendAnyway? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SendAnywayScope>()?.send;

  @override
  bool updateShouldNotify(SendAnywayScope old) => false;
}

/// The card above the composer of a room where [encryptionDownProvider] is.
class EncryptionDownCard extends ConsumerWidget {
  const EncryptionDownCard({super.key, required this.send});

  final SendAnyway send;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final phone = isPhoneLayout(context);
    final retry = ref.watch(encryptionRetryProvider);
    final touch = phone ? const Size.square(kPhoneTouchTarget) : null;
    final again = TextButton(
      key: const Key('encryption_down_retry'),
      style: TextButton.styleFrom(
        foregroundColor: colors.timelineBackground,
        backgroundColor: colors.textHeader,
        disabledForegroundColor: colors.textMuted,
        disabledBackgroundColor: colors.textHeader.withValues(alpha: 0.1),
        minimumSize: touch,
      ),
      onPressed: retry.busy
          ? null
          : ref.read(encryptionRetryProvider.notifier).run,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (retry.busy)
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          Text(l10n.tryAgain),
        ],
      ),
    );
    return ValueListenableBuilder(
      valueListenable: send,
      builder: (context, sendAnyway, _) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: FloatingCard(
          key: const Key('encryption_down_card'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            // Part of the text field, which would lose the focus otherwise.
            child: TextFieldTapRegion(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.no_encryption_outlined,
                        size: 20,
                        color: colors.warning,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.encryptionDown,
                                style: context.text.username,
                              ),
                              Text(
                                retry.failure != null && !retry.busy
                                    ? (kIsWeb ||
                                              retry.failure ==
                                                  RetryFailure.server
                                          ? l10n.encryptionDownConnection
                                          : l10n.encryptionDownReinstall)
                                    : sendAnyway != null
                                    ? l10n.encryptionDownConfirm
                                    : l10n.encryptionDownTextStays,
                                style: context.text.subtitle,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (sendAnyway == null) ...[
                        const SizedBox(width: 8),
                        again,
                      ],
                    ],
                  ),
                  if (sendAnyway != null)
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          key: const Key('encryption_down_send'),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.textHeader,
                            backgroundColor: colors.textHeader.withValues(
                              alpha: 0.1,
                            ),
                            minimumSize: touch,
                          ),
                          onPressed: sendAnyway,
                          child: Text(l10n.encryptionDownSendAnyway),
                        ),
                        again,
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks whether [text] may go out in the clear. For this one message only.
Future<bool> confirmSendInTheClear(BuildContext context, String text) async {
  final colors = context.colors;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('send_in_the_clear'),
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.encryptionDownTitle, style: context.text.title),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Text(l10n.encryptionDownWhoReads, style: context.text.messageBody),
            Flexible(
              child: Container(
                constraints: const BoxConstraints(maxHeight: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colors.textHeader.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(context.shapes.rowRadius),
                ),
                child: SingleChildScrollView(
                  child: EmojiText(text, style: context.text.messageBody),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('send_in_the_clear_yes'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            l10n.encryptionDownSendThis,
            style: TextStyle(color: colors.textHeader),
          ),
        ),
        FilledButton(
          key: const Key('send_in_the_clear_no'),
          // Enter, pressed to send, must not be the answer.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
      ],
    ),
  );
  return sure ?? false;
}
