// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../settings/security_prefs.dart';

/// Asks before a link leaves the app, and reports whether to go ahead.
///
/// Returns true without showing anything when the user has turned the step off.
/// Callers therefore do not branch on the preference themselves — there is one
/// place that decides, so a second entry point cannot quietly skip it.
///
/// The notifier is read *before* the dialog, not after. The row this was called
/// from can be scrolled out of the tree, or the whole room switched away, while
/// the dialog is open; touching `ref` on a widget that is gone by then throws.
Future<bool> confirmOpenLink(
  BuildContext context,
  WidgetRef ref,
  Uri url,
) async {
  final prefs = ref.read(securityPrefsProvider);
  if (!prefs.confirmLinks || prefs.trusts(url.host)) return true;
  final security = ref.read(securityPrefsProvider.notifier);

  final answer = await showDialog<_LinkAnswer>(
    context: context,
    builder: (_) => _LinkConfirmation(url: url),
  );

  if (answer == null || !answer.open) return false;
  if (answer.always) await security.trustSite(url.host);
  if (answer.stopAsking) await security.setConfirmLinks(false);
  return true;
}

/// What the dialog was closed with.
///
/// "Stop asking" only counts alongside an actual Open. Ticking the box and then
/// cancelling reads as second thoughts about the link, not as a decision to
/// switch a safeguard off for good.
@immutable
class _LinkAnswer {
  const _LinkAnswer({
    required this.open,
    required this.stopAsking,
    this.always = false,
  });

  final bool open;
  final bool stopAsking;

  /// Open links to this site without asking from now on.
  final bool always;
}

class _LinkConfirmation extends StatefulWidget {
  const _LinkConfirmation({required this.url});

  final Uri url;

  @override
  State<_LinkConfirmation> createState() => _LinkConfirmationState();
}

class _LinkConfirmationState extends State<_LinkConfirmation> {
  bool _stopAsking = false;

  void _close({required bool open, bool always = false}) => Navigator.of(
    context,
  ).pop(_LinkAnswer(open: open, stopAsking: _stopAsking, always: always));

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final host = widget.url.host;

    if (context.shapes.floating) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: LinkPromptCard(
            url: widget.url,
            onCopy: () =>
                Clipboard.setData(ClipboardData(text: widget.url.toString())),
            onAlways: host.isEmpty
                ? null
                : () => _close(open: true, always: true),
            onCancel: () => _close(open: false),
            onOpen: () => _close(open: true),
            footer: InkWell(
              key: const Key('link_stop_asking'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _stopAsking = !_stopAsking),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      _stopAsking
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 16,
                      color: _stopAsking ? colors.accent : colors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        "Don't ask again",
                        style: context.text.timestamp.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text('Open this link?', style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'This leaves Hardline and opens your browser. The site will see '
              'that you followed the link.',
              style: context.text.subtitle,
            ),
            const SizedBox(height: 16),

            // The host on its own line, because it is the part worth reading:
            // it is what decides who is on the other end, and it is the part a
            // long address hides in the middle of itself.
            if (host.isNotEmpty) Text(host, style: context.text.username),

            const SizedBox(height: 6),

            // Selectable so a link that looks wrong can be copied out and
            // examined rather than having to be trusted or abandoned.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: colors.inputBackground,
                borderRadius: BorderRadius.circular(context.metrics.rowRadius),
                border: Border.all(color: colors.inputBorder),
              ),
              child: SelectableText(
                widget.url.toString(),
                style: context.text.timestamp.copyWith(
                  color: colors.textPrimary,
                ),
                maxLines: 4,
              ),
            ),
            const SizedBox(height: 8),

            CheckboxListTile(
              value: _stopAsking,
              onChanged: (value) =>
                  setState(() => _stopAsking = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: Text("Don't ask again", style: context.text.messageBody),
              subtitle: Text(
                'Links will open straight away. Settings → Security turns this '
                'back on.',
                style: context.text.timestamp,
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (host.isNotEmpty)
          TextButton(
            key: const Key('link_always_open'),
            onPressed: () => _close(open: true, always: true),
            child: Tooltip(
              message:
                  'Links to ${siteOf(host)} and its subdomains open '
                  'without asking. Settings › Security lists them.',
              child: const Text('Always open'),
            ),
          ),
        TextButton(
          onPressed: () => _close(open: false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: () => _close(open: true),
          child: const Text('Open link'),
        ),
      ],
    );
  }
}

/// The floating layouts' link prompt, as a card: the address with its site
/// in bold, then Copy link, Always open, Cancel and Open.
///
/// With no callbacks it is a picture of itself, for the preview in
/// Settings › Security.
class LinkPromptCard extends StatelessWidget {
  const LinkPromptCard({
    super.key,
    required this.url,
    this.onCopy,
    this.onAlways,
    this.onCancel,
    this.onOpen,
    this.footer,
  });

  final Uri url;
  final VoidCallback? onCopy;
  final VoidCallback? onAlways;
  final VoidCallback? onCancel;
  final VoidCallback? onOpen;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final address = url.toString();
    final host = url.host;
    final at = host.isEmpty ? -1 : address.indexOf(host);
    final muted = text.timestamp.copyWith(color: colors.textMuted);
    final pill = TextButton.styleFrom(
      backgroundColor: colors.textHeader.withValues(alpha: 0.08),
      foregroundColor: colors.textHeader,
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      textStyle: text.buttonLabel.copyWith(fontSize: text.sized(12.5)),
    );

    final card = Container(
      key: const Key('link_prompt'),
      padding: const EdgeInsets.all(16),
      decoration: ShapeDecoration(
        color: colors.menuSurface,
        shape: context.shapes.rounded(16, BorderSide(color: colors.cardBorder)),
        shadows: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Open this link?',
            style: text.messageBody.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textHeader,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'It opens in your browser. Opening it tells that site you were '
            'here.',
            style: text.timestamp.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: colors.inputBackgroundAlt,
              borderRadius: BorderRadius.circular(9),
            ),
            child: SelectableText.rich(
              TextSpan(
                style: muted,
                children: at < 0
                    ? [TextSpan(text: address)]
                    : [
                        TextSpan(text: address.substring(0, at)),
                        TextSpan(
                          text: host,
                          style: TextStyle(
                            color: colors.textHeader,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(text: address.substring(at + host.length)),
                      ],
              ),
              minLines: 1,
              maxLines: 4,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: footer ?? const SizedBox.shrink()),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    style: pill,
                    onPressed: onCopy ?? () {},
                    child: const Text('Copy link'),
                  ),
                  if (host.isNotEmpty)
                    Tooltip(
                      message:
                          'Links to ${siteOf(host)} and its subdomains open '
                          'without asking. Settings › Security lists them.',
                      child: TextButton(
                        key: const Key('link_always_open'),
                        style: pill,
                        onPressed: onAlways ?? () {},
                        child: const Text('Always open'),
                      ),
                    ),
                  TextButton(
                    style: pill,
                    onPressed: onCancel ?? () {},
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.accent,
                      foregroundColor: colors.textOnAccent,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    onPressed: onOpen ?? () {},
                    child: const Text('Open'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    final inert = onOpen == null;
    return inert ? IgnorePointer(child: card) : card;
  }
}
