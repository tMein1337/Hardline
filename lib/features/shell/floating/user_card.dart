// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/own_profile_provider.dart';
import '../../../theme/theme_context.dart';
import '../../accounts/account_entry.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../settings/settings_screen.dart';
import '../../voice/widgets/speaking_ring.dart';

/// The signed-in account: avatar, name, and the way into settings.
///
/// Inside the room card in Simple, a card of its own in Information-rich;
/// [framed] says which, so the row can drop its own tinted background when
/// the card around it already is one.
class UserCard extends ConsumerWidget {
  const UserCard({super.key, this.framed = false});

  final bool framed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shapes = context.shapes;
    final userId = ref.watch(ownUserIdProvider);
    final profile = ref.watch(ownProfileProvider).value;
    final displayName = profile?.displayName ?? localpartOf(userId);

    return Container(
      key: const Key('user_card'),
      margin: framed ? EdgeInsets.zero : const EdgeInsets.all(8),
      padding: const EdgeInsets.all(8),
      decoration: framed
          ? null
          : ShapeDecoration(color: colors.listItemHover, shape: shapes.row()),
      child: Row(
        children: [
          // Rings while your microphone picks you up, as in the legacy
          // footer: this card is on screen for as long as the app is.
          SpeakingRing(
            userId: userId,
            size: 32,
            child: MxAvatar(
              name: displayName,
              seed: userId,
              mxcUri: profile?.avatarUrl?.toString(),
              size: 32,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: context.text.username.copyWith(
                    fontSize: context.text.sized(13),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  userId,
                  style: context.text.timestamp,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          CardIconButton(
            key: const Key('user_card_settings'),
            icon: Icons.settings_outlined,
            tooltip: 'Settings',
            onTap: () => SettingsScreen.open(context),
          ),
        ],
      ),
    );
  }
}

/// A small square icon button inside a card, with a soft hover.
class CardIconButton extends StatelessWidget {
  const CardIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.size = 30,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return AppTooltip(
      message: tooltip,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => AnimatedScale(
          scale: hovered ? 1.06 : 1,
          duration: const Duration(milliseconds: 160),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: size,
            height: size,
            decoration: ShapeDecoration(
              color: active || hovered ? colors.listItemHover : null,
              shape: shapes.rounded((size * 0.3).roundToDouble()),
            ),
            child: Icon(
              icon,
              size: size * 0.6,
              color: active || hovered ? colors.textHeader : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
