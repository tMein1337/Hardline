// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/context_card.dart';
import '../link_previews/link_preview_prefs.dart';
import '../link_previews/site_groups.dart';
import 'message_link_opener.dart';

/// The right-click card on a link in a message: open, copy, and whether
/// this computer may load previews of its site.
Future<void> showLinkMenu(
  BuildContext context,
  WidgetRef ref,
  Uri target,
  Offset at,
) {
  final host = target.host.toLowerCase();
  final web =
      (target.scheme == 'http' || target.scheme == 'https') && host.isNotEmpty;
  final site = host.startsWith('www.') ? host.substring(4) : host;
  final prefs = ref.read(linkPreviewPrefsProvider);
  final verdict = web
      ? decideSite(host, prefs.groups, allowUnlisted: prefs.allowUnlisted)
      : null;

  return showContextCard<void>(
    context,
    at: at,
    width: 280,
    builder: (menu) {
      void run(VoidCallback action) {
        Navigator.of(menu).pop();
        action();
      }

      return ContextMenuCard(
        actions: [
          CardAction(
            key: const Key('link_menu_open'),
            label: 'Open link',
            icon: Icons.open_in_new,
            onTap: () => run(() => openMessageLink(context, ref, target)),
          ),
          CardAction(
            key: const Key('link_menu_copy'),
            label: 'Copy link',
            icon: Icons.link,
            onTap: () => run(
              () => Clipboard.setData(ClipboardData(text: target.toString())),
            ),
          ),
          if (verdict != null) ...[
            kContextDivider,
            if (!verdict.allowed)
              CardAction(
                key: const Key('link_menu_allow_site'),
                label: 'Load previews from $site',
                icon: Icons.check_circle_outline,
                onTap: () => run(
                  () => ref
                      .read(linkPreviewPrefsProvider.notifier)
                      .addSite(site, allow: true),
                ),
              )
            else
              CardAction(
                key: const Key('link_menu_block_site'),
                label: 'Never load previews from $site',
                icon: Icons.block,
                danger: true,
                onTap: () => run(
                  () => ref
                      .read(linkPreviewPrefsProvider.notifier)
                      .addSite(site, allow: false),
                ),
              ),
          ],
        ],
      );
    },
  );
}
