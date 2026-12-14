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
      const SnackBar(
        content: Text(
          'Inviting by email needs an identity server. Choose one in '
          'Settings › Account › More.',
        ),
      ),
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
      SnackBar(content: Text('Identity server ${server.host}: $error')),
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
      title: Text('Terms of $host', style: context.text.title),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The identity server asks you to accept these before it looks '
              'up or invites email addresses for you.',
              style: context.text.messageBody,
            ),
            const SizedBox(height: 8),
            for (final policy in terms)
              TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(policy.url)),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(policy.name),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: const Key('identity_terms_accept'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Accept'),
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
      title: 'Identity server',
      description:
          'It looks up which Matrix account an email address belongs to, '
          'and sends email invitations. It learns the addresses you look up.',
      hint: 'https://vector.im',
      initial: current?.toString() ?? '',
    );
    if (typed == null || typed.isEmpty || !context.mounted) return;
    final url = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
    final messenger = ScaffoldMessenger.maybeOf(context);
    final client = ref.read(clientProvider);
    if (url == null || url.host.isEmpty) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('That is not an address.')),
      );
      return;
    }
    try {
      final probe = await client.httpClient.get(
        url.replace(path: '/_matrix/identity/v2'),
      );
      if (probe.statusCode != 200) {
        throw Exception('no identity server there (${probe.statusCode})');
      }
      await setIdentityServer(client, url);
      ref.invalidate(identityServerProvider);
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not use ${url.host}: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(identityServerProvider).value;
    return SettingsRow(
      key: const Key('identity_server_row'),
      title: 'Identity server',
      subtitle: server == null
          ? 'None. Needed only to invite people by email.'
          : '${server.host}. Used to invite people by email.',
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
              child: const Text('Disconnect'),
            ),
          OutlinedButton(
            key: const Key('identity_server_change'),
            onPressed: () => _change(context, ref),
            child: Text(server == null ? 'Choose…' : 'Change…'),
          ),
        ],
      ),
    );
  }
}
