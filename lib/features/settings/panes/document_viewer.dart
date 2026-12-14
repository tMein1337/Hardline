// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../theme/theme_context.dart';
import '../../../theme/typography.dart';
import '../../../l10n/l10n.dart';

/// A full-screen reader for a text document bundled with the build.
///
/// The licence and the privacy statement are shipped as assets and shown from
/// here rather than only linked, because a legal notice that needs a working
/// network connection and a browser is not reliably available at the moment
/// someone wants to read it.
///
/// The text is rendered monospaced and verbatim — no Markdown pass. For a
/// licence that is the point: what is on screen has to be the file, not a
/// rendering of it that dropped a line.
class DocumentViewer extends StatelessWidget {
  const DocumentViewer({
    super.key,
    required this.title,
    required this.assetPath,
    this.externalUrl,
    this.stopAfter,
  });

  final String title;

  /// An asset declared in `pubspec.yaml`.
  final String assetPath;

  /// Where the canonical copy lives, offered alongside the bundled one.
  final String? externalUrl;

  /// Stop rendering after the line containing this marker.
  ///
  /// For the AGPL, whose file continues past `END OF TERMS AND CONDITIONS`
  /// into an appendix explaining how to apply the licence to *your own*
  /// program — instructions for a developer starting a project, not terms this
  /// one is offered under, and so noise on a screen someone opened to read the
  /// terms.
  ///
  /// This trims the **view**, never the file: `LICENSE` stays byte-identical
  /// on disk, which is what `LicenseRegistry`, the installer and the licence's
  /// own "changing it is not allowed" all require. See [_trimmed].
  final String? stopAfter;

  static Future<void> open(
    BuildContext context, {
    required String title,
    required String assetPath,
    String? externalUrl,
    String? stopAfter,
  }) {
    if (context.shapes.floating) {
      return showDialog<void>(
        context: context,
        builder: (_) => _FloatingDocument(
          title: title,
          assetPath: assetPath,
          externalUrl: externalUrl,
          stopAfter: stopAfter,
        ),
      );
    }
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DocumentViewer(
          title: title,
          assetPath: assetPath,
          externalUrl: externalUrl,
          stopAfter: stopAfter,
        ),
      ),
    );
  }

  /// [text] up to and including the line holding [stopAfter].
  ///
  /// Returns the whole document when the marker is not there. A legal notice
  /// silently rendering as far as a marker that has moved would be worse than
  /// showing the extra paragraphs, and the same reasoning as the asset-missing
  /// message below: fail visible, never short.
  static String trimmed(String text, String? stopAfter) {
    if (stopAfter == null) return text;
    final at = text.indexOf(stopAfter);
    if (at < 0) return text;
    final lineEnd = text.indexOf(RegExp(r'\r?\n'), at);
    return lineEnd < 0 ? text : text.substring(0, lineEnd);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.timelineBackground,
      appBar: AppBar(
        backgroundColor: colors.roomSidebar,
        foregroundColor: colors.textHeader,
        elevation: 0,
        title: Text(title, style: context.text.title),
        actions: [
          if (externalUrl case final url?)
            IconButton(
              tooltip: l10n.openCanonicalCopyBrowser,
              icon: const Icon(Icons.open_in_new, size: 18),
              onPressed: () async {
                final messenger = ScaffoldMessenger.maybeOf(context);
                var launched = false;
                try {
                  launched = await launchUrl(
                    Uri.parse(url),
                    mode: LaunchMode.externalApplication,
                  );
                } catch (_) {
                  launched = false;
                }
                if (launched) return;
                await Clipboard.setData(ClipboardData(text: url));
                messenger?.showSnackBar(
                  SnackBar(content: Text(l10n.copiedUrl(url))),
                );
              },
            ),
        ],
      ),
      body: FutureBuilder<String>(
        future: DefaultAssetBundle.of(context).loadString(assetPath),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            // Should be unreachable — the asset is compiled in — but a legal
            // notice failing open with a blank screen would be the worst
            // possible way to find that out.
            return _Message(
              text: l10n.couldNotReadAssetPath(assetPath, externalUrl ?? ''),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          return Scrollbar(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 60),
              child: SelectableText(
                trimmed(snapshot.data!, stopAfter),
                style: context.text.timestamp.copyWith(
                  fontSize: context.text.sized(12),
                  height: 1.5,
                  color: colors.textPrimary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: SelectableText(text, style: context.text.subtitle),
    ),
  );
}

/// The floating layouts' reader: a large card over the settings, with line
/// numbers and a find field, after the design board.
///
/// Still verbatim: every line of the file, `#`s included. Heading lines are
/// only drawn bold.
class _FloatingDocument extends StatefulWidget {
  const _FloatingDocument({
    required this.title,
    required this.assetPath,
    this.externalUrl,
    this.stopAfter,
  });

  final String title;
  final String assetPath;
  final String? externalUrl;
  final String? stopAfter;

  @override
  State<_FloatingDocument> createState() => _FloatingDocumentState();
}

class _FloatingDocumentState extends State<_FloatingDocument> {
  late final Future<String> _text = DefaultAssetBundle.of(
    context,
  ).loadString(widget.assetPath);
  String _query = '';

  Future<void> _openExternal(String url) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var launched = false;
    try {
      launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      launched = false;
    }
    if (launched) return;
    await Clipboard.setData(ClipboardData(text: url));
    messenger?.showSnackBar(SnackBar(content: Text(l10n.copiedUrl(url))));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final mono = text.timestamp.copyWith(
      fontFamily: AppTypography.monoFamily,
      fontFamilyFallback: AppTypography.monoFamilyFallback,
      fontSize: text.sized(12.5),
      height: 1.65,
    );

    return Dialog(
      key: const Key('document_viewer'),
      backgroundColor: colors.menuSurface,
      insetPadding: const EdgeInsets.all(36),
      shape: context.shapes.rounded(
        20,
        BorderSide(color: colors.textHeader.withValues(alpha: 0.1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<String>(
        future: _text,
        builder: (context, snapshot) {
          final lines = snapshot.hasData
              ? DocumentViewer.trimmed(
                  snapshot.data!,
                  widget.stopAfter,
                ).split(RegExp(r'\r?\n'))
              : const <String>[];
          final q = _query.trim().toLowerCase();
          final hits = q.isEmpty
              ? 0
              : lines.where((l) => l.toLowerCase().contains(q)).length;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: colors.textHeader.withValues(alpha: 0.07),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.messageBody.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colors.textHeader,
                            ),
                          ),
                          Text(
                            l10n.assetpathLinesCountLinesBundled(
                              widget.assetPath,
                              lines.length,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: mono.copyWith(
                              fontSize: text.sized(12),
                              height: 1.3,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 220,
                      child: TextField(
                        key: const Key('document_find'),
                        onChanged: (value) => setState(() => _query = value),
                        style: text.messageBody.copyWith(
                          fontSize: text.sized(13),
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l10n.findText,
                          prefixIcon: Icon(
                            Icons.search,
                            size: 16,
                            color: colors.textMuted,
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 30,
                          ),
                          suffixText: q.isEmpty ? null : '$hits found',
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: snapshot.hasData
                          ? () => Clipboard.setData(
                              ClipboardData(text: lines.join('\n')),
                            )
                          : null,
                      child: Text(l10n.copyAll),
                    ),
                    if (widget.externalUrl case final url?) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => _openExternal(url),
                        child: Text(
                          url.contains('github.com')
                              ? l10n.openGitHub
                              : l10n.openBrowser,
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    IconButton(
                      key: const Key('document_close'),
                      tooltip: l10n.close,
                      iconSize: 14,
                      style: IconButton.styleFrom(
                        backgroundColor: colors.textHeader.withValues(
                          alpha: 0.08,
                        ),
                      ),
                      icon: Icon(Icons.close, color: colors.textHeader),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: snapshot.hasError
                    ? _Message(
                        text: l10n.couldNotReadAssetPath(
                          widget.assetPath,
                          widget.externalUrl ?? '',
                        ),
                      )
                    : !snapshot.hasData
                    ? const Center(child: CircularProgressIndicator())
                    : SelectionArea(
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(0, 14, 0, 24),
                          itemCount: lines.length,
                          itemBuilder: (context, i) {
                            final line = lines[i];
                            final hit =
                                q.isNotEmpty && line.toLowerCase().contains(q);
                            final heading = line.trimLeft().startsWith('#');
                            return Container(
                              color: hit
                                  ? colors.warning.withValues(alpha: 0.16)
                                  : null,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 34,
                                    child: SelectionContainer.disabled(
                                      child: Text(
                                        '${i + 1}',
                                        textAlign: TextAlign.right,
                                        style: mono.copyWith(
                                          color: colors.textFaint,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Text(
                                      line,
                                      style: mono.copyWith(
                                        color: heading
                                            ? colors.textHeader
                                            : colors.textPrimary,
                                        fontWeight: heading
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
