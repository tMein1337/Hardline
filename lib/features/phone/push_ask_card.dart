// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../notifications/web_push.dart';
import '../notifications/widgets/push_switches.dart';
import '../shell/floating/floating_card.dart';
import 'still_backdrop.dart';

/// Offers push notifications above the chats, until answered once.
class PushAskCard extends ConsumerWidget {
  const PushAskCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final push = ref.watch(webPushProvider);
    if (!push.ask || push.status != WebPushStatus.off) {
      return const SizedBox.shrink();
    }
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
      child: FloatingCard(
        key: const Key('push_ask'),
        plainBehind: ref.watch(plainBackdropProvider),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.notifications_none,
                  size: 24,
                  color: colors.textHeader,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.pushAskTitle(push.device.name),
                        style: context.text.messageBody.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.textHeader,
                        ),
                      ),
                      Text(
                        push.failed ? l10n.pushFailed : l10n.pushAlsoWhenClosed,
                        style: context.text.subtitle.copyWith(
                          color: push.failed ? colors.danger : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            PushButtons(
              refuse: l10n.pushNoThanks,
              accept: l10n.pushTurnOn,
              refuseKey: const Key('push_ask_no'),
              acceptKey: const Key('push_ask_yes'),
              onRefuse: push.busy
                  ? null
                  : ref.read(webPushProvider.notifier).dismissAsk,
              onAccept: push.busy ? null : () => turnPushOn(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}
