// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../identity_server.dart';
import 'settings_layout.dart';
import 'text_prompt.dart';
import '../../../l10n/l10n.dart';
import '../../../core/util/web_address.dart';

/// Opens a session with the account's identity server, asking for its terms
/// to be accepted first when it has any. Null when there is no identity
/// server, the terms were declined, or it could not be reached; the reason
/// is said in a snack bar.
Future<IdentityServerSession?> openIdentitySession(
  BuildContext context,
  WidgetRef ref,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final client = ref.read(clientProvider);
  final server = await ref.read(identityServerProvider.future);
  if (server == null) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.invitingEmailNeedsIdentity)),
    );
    return null;
  }
  try {
    final session = await IdentityServerSession.open(client, server);
    final terms = await session.pendingTerms();
    if (terms.isNotEmpty) {
      if (!context.mounted) return null;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => _TermsDialog(host: server.host, terms: terms),
      );
      if (accepted != true) return null;
      await session.acceptTerms(terms);
    }
    return session;
  } catch (error) {
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.identityServerHostError(server.host, error))),
    );
    return null;
  }
}

class _TermsDialog extends StatelessWidget {
  const _TermsDialog({required this.host, required this.terms});

  final String host;
  final List<IdentityPolicy> terms;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.termsHost(host), style: context.text.title),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.identityServerAsksAccept,
              style: context.text.messageBody,
            ),
            const SizedBox(height: 8),
            for (final policy in terms)
              if (Uri.tryParse(policy.url) case final url?
                  when isWebAddress(url))
                TextButton.icon(
                  onPressed: () => launchUrl(url),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(policy.name),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('identity_terms_accept'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.accept),
        ),
      ],
    );
  }
}

/// Settings › Account › More: which identity server the account uses.
class IdentityServerRow extends ConsumerWidget {
  const IdentityServerRow({super.key});

  Future<void> _change(BuildContext context, WidgetRef ref) async {
    final current = ref.read(identityServerProvider).value;
    final typed = await promptForText(
      context,
      title: l10n.identityServer,
      description: l10n.looksUpWhichMatrix,
      hint: 'https://vector.im',
      initial: current?.toString() ?? '',
    );
    if (typed == null || typed.isEmpty || !context.mounted) return;
    final url = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = ref.read(clientProvider);
    if (url == null || url.host.isEmpty) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.notAddress)));
      return;
    }
    try {
      final probe = await client.httpClient.get(
        url.replace(path: '/_matrix/identity/v2'),
      );
      if (probe.statusCode != 200) {
        throw Exception(l10n.noIdentityServerThere(probe.statusCode));
      }
      await setIdentityServer(client, url);
      ref.invalidate(identityServerProvider);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.couldNotUseHost(url.host, error))),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(identityServerProvider).value;
    return SettingsRow(
      key: const Key('identity_server_row'),
      title: l10n.identityServer,
      subtitle: server == null
          ? l10n.noneNeededOnlyInvite
          : l10n.hostUsedInvitePeople(server.host),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (server != null)
            TextButton(
              key: const Key('identity_server_disconnect'),
              onPressed: () async {
                await setIdentityServer(ref.read(clientProvider), null);
                ref.invalidate(identityServerProvider);
              },
              child: Text(l10n.disconnect),
            ),
          OutlinedButton(
            key: const Key('identity_server_change'),
            onPressed: () => _change(context, ref),
            child: Text(server == null ? l10n.choose : l10n.change),
          ),
        ],
      ),
    );
  }
}
