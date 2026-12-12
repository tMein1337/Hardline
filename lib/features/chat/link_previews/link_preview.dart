// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import 'link_preview_prefs.dart';
import 'preview_template_prefs.dart';
import 'preview_templates.dart';
import 'site_groups.dart';

/// What a preview card shows.
@immutable
class LinkPreview {
  const LinkPreview({
    required this.url,
    this.siteName,
    this.title,
    this.description,
    this.image,
    this.selfLoaded = false,
    this.card,
    this.template,
  });

  final Uri url;
  final String? siteName;
  final String? title;
  final String? description;

  /// An `mxc://` from the homeserver, or an `https://` loaded by this
  /// computer.
  final Uri? image;

  /// Loaded by this computer rather than the homeserver.
  final bool selfLoaded;

  /// Laid out by a preview template, named by [template].
  final TemplateCard? card;
  final String? template;

  bool get isEmpty =>
      card == null && title == null && description == null && image == null;

  LinkPreview withCard(TemplateCard card, String template) => LinkPreview(
    url: url,
    siteName: siteName,
    title: title,
    description: description,
    image: image,
    selfLoaded: selfLoaded,
    card: card,
    template: template,
  );

  /// From Open Graph properties, as the homeserver returns them or as they
  /// were read from the page.
  static LinkPreview fromOpenGraph(
    Uri url,
    Map<String, Object?> og, {
    bool selfLoaded = false,
  }) {
    String? text(String key) {
      final value = og[key];
      if (value is! String) return null;
      final trimmed = value.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (trimmed.isEmpty) return null;
      return trimmed.length > 300 ? '${trimmed.substring(0, 297)}…' : trimmed;
    }

    final rawImage = text('og:image');
    final image = rawImage == null ? null : url.resolve(rawImage);
    return LinkPreview(
      url: url,
      siteName: text('og:site_name') ?? url.host,
      title: text('og:title'),
      description: text('og:description'),
      image: image != null && {'https', 'mxc'}.contains(image.scheme)
          ? image
          : null,
      selfLoaded: selfLoaded,
    );
  }
}

/// The Open Graph properties of an HTML page, with the page title and
/// description as fallbacks.
Map<String, String> readOpenGraph(String page) {
  final document = html.parse(page);
  final og = <String, String>{};
  for (final meta in document.querySelectorAll('meta')) {
    final key = meta.attributes['property'] ?? meta.attributes['name'];
    final value = meta.attributes['content'];
    if (key == null || value == null) continue;
    final lower = key.toLowerCase();
    if (lower.startsWith('og:')) og.putIfAbsent(lower, () => value);
    if (lower == 'description') og.putIfAbsent('og:description', () => value);
  }
  final title = document.querySelector('title')?.text;
  if (title != null) og.putIfAbsent('og:title', () => title);
  return og;
}

@immutable
class LinkPreviewRequest {
  const LinkPreviewRequest(this.url, {required this.encrypted});

  final Uri url;
  final bool encrypted;

  @override
  bool operator ==(Object other) =>
      other is LinkPreviewRequest &&
      other.url == url &&
      other.encrypted == encrypted;

  @override
  int get hashCode => Object.hash(url, encrypted);
}

/// The HTTP client for pages this computer loads itself.
final linkPreviewHttpProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

const _maxPageBytes = 1024 * 1024;

/// A preview for a link, following the settings: from the homeserver, loaded
/// here (only for allowed sites), or none.
final linkPreviewProvider =
    FutureProvider.family<LinkPreview?, LinkPreviewRequest>((
      ref,
      request,
    ) async {
      final prefs = ref.watch(linkPreviewPrefsProvider);
      final source = prefs.sourceFor(encrypted: request.encrypted);
      if (source == PreviewSource.off) return null;

      final url = request.url;
      final site = decideSite(
        url.host,
        prefs.groups,
        allowUnlisted: prefs.allowUnlisted,
      );

      Future<http.StreamedResponse?> get(Uri target, String accept) async {
        final response = await ref
            .read(linkPreviewHttpProvider)
            .send(
              http.Request('GET', target)
                ..headers['user-agent'] = 'Hardline (link preview)'
                ..headers['accept'] = accept,
            )
            .timeout(const Duration(seconds: 8));
        final type = response.headers['content-type'] ?? '';
        if (response.statusCode != 200 ||
            !type.contains(accept.split('/')[1])) {
          return null;
        }
        return response;
      }

      Future<String?> read(http.StreamedResponse response) async {
        final bytes = <int>[];
        await for (final chunk in response.stream) {
          bytes.addAll(chunk);
          if (bytes.length >= _maxPageBytes) return null;
        }
        return utf8.decode(bytes, allowMalformed: true);
      }

      Future<Map<String, String>?> loadPage() async {
        if (!site.allowed || url.scheme != 'https') return null;
        try {
          final response = await get(url, 'text/html');
          if (response == null) return null;
          final bytes = <int>[];
          await for (final chunk in response.stream) {
            bytes.addAll(chunk);
            // The head is at the top; the rest of a large page can go.
            if (bytes.length >= _maxPageBytes) break;
          }
          return readOpenGraph(utf8.decode(bytes, allowMalformed: true));
        } catch (error) {
          debugPrint('Could not load a preview of ${url.host}: $error');
          return null;
        }
      }

      Map<String, String>? og;
      var selfLoaded = false;
      if (source == PreviewSource.loadMyself) {
        og = await loadPage();
        selfLoaded = true;
      } else {
        try {
          final client = ref.read(clientProvider);
          PreviewForUrl result;
          try {
            result = await client.getUrlPreviewAuthed(url);
          } on MatrixException {
            // Servers before Matrix 1.11 only have the old endpoint.
            result = await client.getUrlPreview(url);
          }
          og = {
            for (final MapEntry(:key, :value)
                in result.additionalProperties.entries)
              if (value is String || value is num) key.toLowerCase(): '$value',
            if (result.ogImage != null) 'og:image': result.ogImage.toString(),
          };
        } catch (error) {
          debugPrint('The homeserver has no preview of ${url.host}: $error');
        }
        if ((og == null || og.isEmpty) && prefs.fallback) {
          og = await loadPage();
          selfLoaded = true;
        }
      }
      if (og == null) return null;
      if (og['og:image'] case final image?) {
        og['og:image'] = url.resolve(image).toString();
      }

      var preview = LinkPreview.fromOpenGraph(url, og, selfLoaded: selfLoaded);
      final picked = pickTemplate(
        url,
        ref.watch(previewTemplatesProvider).enabled,
      );
      if (picked != null) {
        Object? json;
        // Only when this computer loads previews anyway, and only for a
        // site the lists allow.
        final target = selfLoaded ? picked.template.fetchUrl(picked) : null;
        if (target != null &&
            decideSite(
              target.host,
              prefs.groups,
              allowUnlisted: prefs.allowUnlisted,
            ).allowed) {
          try {
            final response = await get(target, 'application/json');
            final text = response == null ? null : await read(response);
            if (text != null) json = jsonDecode(text);
          } catch (error) {
            debugPrint('Could not fetch ${target.host} for a template: $error');
          }
        }
        final card = picked.template.render(
          TemplateInputs(params: picked.params, og: og, json: json),
        );
        if (card != null) {
          preview = preview.withCard(card, picked.template.name);
        }
      }
      return preview.isEmpty ? null : preview;
    });
