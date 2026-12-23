// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/active_client.dart';
import '../../accounts/browser_session.dart';
import '../../phone/phone_layout.dart';
import '../../phone/phone_sheet.dart';
import '../../settings/widgets/settings_layout.dart';
import '../web_push.dart';

/// Turns push on from a tap: straight away, or, for an account that is
/// signed out as Hardline closes, after asking whether it should stay.
void turnPushOn(BuildContext context, WidgetRef ref) {
  final storageKey = ref.read(activeClientProvider).storageKey;
  final push = ref.read(webPushProvider.notifier);
  if (ref.read(staysLoggedInProvider)(storageKey)) {
    push.turnOn();
    return;
  }
  final device = ref.read(webPushProvider).device.name;
  Widget sheet(BuildContext context) => _StaySheet(
    device: device,
    onStay: () {
      Navigator.of(context).pop();
      final before = storedStayChoice(storageKey);
      if (setStaysLoggedIn(storageKey, true)) {
        // Still inside the tap, which iOS wants for its question. Without
        // push there is no reason to stay.
        push.turnOn(onFailed: () => restoreStayChoice(storageKey, before));
      } else {
        push.couldNotStay();
      }
    },
  );
  if (isPhoneLayout(context)) {
    showPhoneSheet<void>(context, builder: sheet);
  } else {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: sheet(context),
          ),
        ),
      ),
    );
  }
}

class _StaySheet extends StatelessWidget {
  const _StaySheet({required this.device, required this.onStay});

  final String device;

  final VoidCallback onStay;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.pushStayTitle(device), style: context.text.title),
        const SizedBox(height: 8),
        Text(l10n.pushStayBody, style: context.text.messageBody),
        const SizedBox(height: 16),
        PushButtons(
          refuse: l10n.cancel,
          accept: l10n.stayLoggedIn,
          acceptKey: const Key('push_stay'),
          onRefuse: () => Navigator.of(context).pop(),
          onAccept: onStay,
        ),
      ],
    ),
  );
}

/// Two buttons side by side, tall enough for a finger; the second is the
/// one to press.
class PushButtons extends StatelessWidget {
  const PushButtons({
    super.key,
    required this.refuse,
    required this.accept,
    required this.onRefuse,
    required this.onAccept,
    this.refuseKey,
    this.acceptKey,
  });

  final String refuse;
  final String accept;
  final VoidCallback? onRefuse;
  final VoidCallback? onAccept;
  final Key? refuseKey;
  final Key? acceptKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const size = Size.fromHeight(kPhoneTouchTarget);
    final shape = context.shapes.rounded(12);
    return Row(
      children: [
        Expanded(
          child: TextButton(
            key: refuseKey,
            style: TextButton.styleFrom(
              minimumSize: size,
              shape: shape,
              backgroundColor: colors.textPrimary.withValues(alpha: 0.08),
              foregroundColor: colors.textPrimary,
            ),
            onPressed: onRefuse,
            child: Text(refuse, textAlign: TextAlign.center),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            key: acceptKey,
            style: FilledButton.styleFrom(minimumSize: size, shape: shape),
            onPressed: onAccept,
            child: Text(accept, textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }
}

/// Settings › Notifications in a browser: push on this device, and how much
/// a notification says.
class PushSwitches extends ConsumerWidget {
  const PushSwitches({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final push = ref.watch(webPushProvider);
    final controller = ref.read(webPushProvider.notifier);
    final colors = context.colors;
    final on = push.status == WebPushStatus.on;
    final blocked = push.status == WebPushStatus.blocked;
    final device = push.device.name;

    return SettingsCard(
      key: const Key('settings_push'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchTile(
            key: const Key('settings_push_on'),
            value: on,
            title: l10n.pushTitle,
            subtitle: blocked
                ? l10n.pushBlocked(device)
                : l10n.pushAlsoWhenClosed,
            onChanged: push.busy || blocked
                ? null
                : (value) =>
                      value ? turnPushOn(context, ref) : controller.turnOff(),
          ),
          if (push.failed)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                on ? l10n.pushNotSaved : l10n.pushFailed,
                key: const Key('settings_push_failed'),
                style: context.text.timestamp.copyWith(color: colors.danger),
              ),
            ),
          if (blocked)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
              child: Text(
                l10n.pushUnblock(device),
                key: const Key('settings_push_unblock'),
                style: context.text.messageBody,
              ),
            ),
          if (on && push.hasGateway) ...[
            SettingsSwitchTile(
              key: const Key('settings_push_sender'),
              value: push.showSender,
              title: l10n.pushShowSender,
              subtitle: l10n.pushShowSenderOff,
              onChanged: push.busy ? null : controller.setShowSender,
            ),
            SettingsSwitchTile(
              key: const Key('settings_push_text'),
              value: push.showSender && push.showText,
              title: l10n.pushShowText,
              subtitle: l10n.pushShowTextWhere,
              onChanged: push.busy || !push.showSender
                  ? null
                  : controller.setShowText,
            ),
          ],
        ],
      ),
    );
  }
}
