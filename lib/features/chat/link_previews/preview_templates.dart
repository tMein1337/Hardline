// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Preview templates: `.hlpreview.json` files that turn a link to one kind of
/// page into a richer card. Only data, never code: a template matches URLs,
/// names where its values come from (Open Graph tags, a JSON document on the
/// same site, the URL itself) and lays them out from fixed blocks. The format
/// is described in docs/preview-templates.md.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'site_groups.dart';

const kPreviewTemplateExtension = '.hlpreview.json';

/// Larger template files are refused.
const kMaxTemplateBytes = 64 * 1024;

class PreviewTemplateException implements Exception {
  const PreviewTemplateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A colour a template may name. Themes decide what each looks like.
enum TemplateColor {
  green,
  red,
  yellow,
  purple,
  blue,
  accent,
  muted,
  link,
  text,
}

/// An icon a `stat` item may name.
const templateIcons = {
  'comment',
  'star',
  'fork',
  'eye',
  'download',
  'heart',
  'clock',
  'user',
  'tag',
  'issue',
  'check',
  'play',
};

/// One URL path, such as `/{owner}/{repo}/pull/{number}` or `/watch?v={id}`.
/// A domain in front (`youtu.be/{id}`) limits it to that domain.
@immutable
class PathPattern {
  const PathPattern._(
    this.source,
    this.domain,
    this._path,
    this._names,
    this._query,
    this.literals,
    this.segments,
  );

  factory PathPattern.parse(String source) {
    String? domain;
    var rest = source;
    if (!source.startsWith('/')) {
      final slash = source.indexOf('/');
      if (slash > 0) {
        domain = source.substring(0, slash).toLowerCase();
        rest = source.substring(slash);
      }
    }
    final at = rest.indexOf('?');
    final path = at < 0 ? rest : rest.substring(0, at);
    final query = at < 0 ? '' : rest.substring(at + 1);
    if (!path.startsWith('/')) {
      throw PreviewTemplateException('A path must start with “/”: $source');
    }
    final names = <String>[];
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    var literals = 0;
    final pattern = StringBuffer('^');
    for (final part in parts) {
      pattern.write('/');
      if (!part.contains('{')) literals++;
      var rest = part;
      while (rest.isNotEmpty) {
        final match = _placeholder.firstMatch(rest);
        if (match == null) {
          pattern.write(RegExp.escape(rest));
          break;
        }
        pattern.write(RegExp.escape(rest.substring(0, match.start)));
        names.add(match[1]!);
        pattern.write('([^/]+?)');
        rest = rest.substring(match.end);
      }
    }
    pattern.write(r'/?$');
    final queryParts = <String, String?>{};
    for (final pair in query.split('&').where((s) => s.isNotEmpty)) {
      final eq = pair.indexOf('=');
      final key = eq < 0 ? pair : pair.substring(0, eq);
      final value = eq < 0 ? '' : pair.substring(eq + 1);
      final name = _placeholder.matchAsPrefix(value);
      queryParts[key] = name != null && name.end == value.length
          ? name[1]
          : null;
      if (name == null) literals++;
    }
    return PathPattern._(
      source,
      domain,
      RegExp(pattern.toString()),
      names,
      queryParts,
      literals,
      parts.length + queryParts.length,
    );
  }

  static final _placeholder = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*)\}');

  final String source;

  /// Only on this domain (and its subdomains), when set.
  final String? domain;
  final RegExp _path;
  final List<String> _names;

  /// Query keys, each with the placeholder its value fills, or null when the
  /// key only has to be there.
  final Map<String, String?> _query;

  final int literals;
  final int segments;

  /// The same pattern with every placeholder blank: two templates whose
  /// patterns have the same shape match the same URLs.
  String get shape => source.replaceAll(_placeholder, '{}');

  Map<String, String>? match(Uri url) {
    if (domain case final only? when !matchesDomain(url.host, only)) {
      return null;
    }
    final found = _path.firstMatch(url.path);
    if (found == null) return null;
    final params = <String, String>{};
    for (final (index, name) in _names.indexed) {
      params[name] = Uri.decodeComponent(found[index + 1]!);
    }
    for (final MapEntry(:key, :value) in _query.entries) {
      final given = url.queryParameters[key];
      if (given == null || given.isEmpty) return null;
      if (value != null) params[value] = given;
    }
    return params;
  }
}

/// Where one field comes from: a list of alternatives, the first that gives
/// a value wins.
@immutable
class FieldSource {
  const FieldSource(this.alternatives);

  final List<SourceStep> alternatives;

  /// `$.a.b|before: x|og:title` and lists of such strings.
  static FieldSource parse(Object? json) {
    final texts = switch (json) {
      final String one => [one],
      final List<Object?> many => [
        for (final entry in many)
          if (entry is String) entry,
      ],
      _ => throw const PreviewTemplateException(
        'A field is a source or a list of sources.',
      ),
    };
    final steps = <SourceStep>[];
    for (final text in texts) {
      for (final part in text.split('|')) {
        final colon = part.indexOf(':');
        final word = colon < 0 ? '' : part.substring(0, colon).trim();
        if (const {'before', 'after', 'map'}.contains(word) &&
            steps.isNotEmpty) {
          steps.last.filters.add((word, part.substring(colon + 1)));
        } else if (part.trim().isNotEmpty) {
          final source = part.trim();
          if (!source.startsWith(r'$') &&
              !source.startsWith('og:') &&
              !source.startsWith('url:')) {
            throw PreviewTemplateException(
              'Unknown source “$source”: use \$.path, og:tag or url:name.',
            );
          }
          steps.add(SourceStep(source, []));
        }
      }
    }
    if (steps.isEmpty) {
      throw const PreviewTemplateException('A field has no source.');
    }
    return FieldSource(steps);
  }

  String? resolve(TemplateInputs inputs) {
    for (final step in alternatives) {
      final value = step.resolve(inputs);
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }
}

class SourceStep {
  SourceStep(this.source, this.filters);

  final String source;
  final List<(String, String)> filters;

  String? resolve(TemplateInputs inputs) {
    String? value;
    if (source.startsWith(r'$')) {
      value = _scalar(readJsonPath(inputs.json, source));
    } else if (source.startsWith('og:')) {
      value = inputs.og[source.toLowerCase()];
    } else {
      value = inputs.params[source.substring(4)];
    }
    for (final (kind, argument) in filters) {
      if (value == null) return null;
      value = switch (kind) {
        'before' => _before(value, argument),
        'after' => _after(value, argument),
        _ => _map(value, argument),
      };
    }
    return value?.trim();
  }

  static String? _before(String value, String marker) {
    final at = value.indexOf(marker);
    return at < 0 ? value : value.substring(0, at);
  }

  static String? _after(String value, String marker) {
    final at = value.indexOf(marker);
    return at < 0 ? null : value.substring(at + marker.length);
  }

  /// `map: true=merged, false=` — values not listed give nothing.
  static String? _map(String value, String table) {
    for (final pair in table.split(',')) {
      final eq = pair.indexOf('=');
      if (eq < 0) continue;
      if (pair.substring(0, eq).trim() == value) {
        return pair.substring(eq + 1).trim();
      }
    }
    return null;
  }
}

String? _scalar(Object? value) => switch (value) {
  final String s => s,
  final int n => '$n',
  final double d => d == d.roundToDouble() ? '${d.toInt()}' : '$d',
  final bool b => '$b',
  _ => null,
};

/// `$.a.b[0].c` in [json], or null.
Object? readJsonPath(Object? json, String path) {
  if (json == null || !path.startsWith(r'$')) return null;
  Object? current = json;
  for (final step in RegExp(r'\.([^.\[\]]+)|\[(\d+)\]').allMatches(path)) {
    if (step[1] case final key?) {
      if (current is! Map || !current.containsKey(key)) return null;
      current = current[key];
    } else {
      final index = int.parse(step[2]!);
      if (current is! List || index >= current.length) return null;
      current = current[index];
    }
    if (current == null) return null;
  }
  return current;
}

/// What a template reads from.
@immutable
class TemplateInputs {
  const TemplateInputs({this.params = const {}, this.og = const {}, this.json});

  /// From the URL: its placeholders, plus `host`.
  final Map<String, String> params;

  /// Open Graph tags, keys in lower case.
  final Map<String, String> og;

  /// The fetched document, if any.
  final Object? json;
}

@immutable
class PreviewTemplate {
  const PreviewTemplate({
    required this.id,
    required this.name,
    required this.source,
    required this.domains,
    required this.paths,
    required this.fields,
    required this.card,
    this.author,
    this.fetch,
    this.edge,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final String? author;

  /// The file as written, for export.
  final String source;
  final List<String> domains;
  final List<PathPattern> paths;
  final String? fetch;
  final Map<String, FieldSource> fields;
  final List<Map<String, Object?>> card;

  /// The colour of the bar at the card's left edge.
  final TemplateColor? edge;
  final bool builtIn;

  static PreviewTemplate parse(
    String text, {
    required String id,
    bool builtIn = false,
  }) {
    if (utf8.encode(text).length > kMaxTemplateBytes) {
      throw const PreviewTemplateException(
        'That file is larger than 64 KB, too large for a template.',
      );
    }
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const PreviewTemplateException('That file is not valid JSON.');
    }
    if (json is! Map || json['hardline_preview'] != 1) {
      throw const PreviewTemplateException(
        'Not a preview template: “hardline_preview”: 1 is missing.',
      );
    }
    final name = json['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const PreviewTemplateException('A template needs a “name”.');
    }
    final match = json['match'];
    if (match is! Map) {
      throw const PreviewTemplateException('A template needs a “match”.');
    }
    final domains = [
      for (final d in _strings(match['domains']))
        if (d.trim().isNotEmpty) d.trim().toLowerCase(),
    ];
    if (domains.isEmpty) {
      throw const PreviewTemplateException('“match” lists no domains.');
    }
    final rawPaths = _strings(match['path']);
    final paths = [
      for (final p in rawPaths.isEmpty ? ['/'] : rawPaths) PathPattern.parse(p),
    ];
    final fetch = json['fetch'];
    if (fetch != null && (fetch is! String || !fetch.startsWith('https://'))) {
      throw const PreviewTemplateException('“fetch” must be an https:// URL.');
    }
    final rawFields = json['fields'] ?? const {};
    if (rawFields is! Map) {
      throw const PreviewTemplateException('“fields” must be an object.');
    }
    final fields = {
      for (final MapEntry(:key, :value) in rawFields.entries)
        '$key': FieldSource.parse(value),
    };
    final rawCard = json['card'];
    if (rawCard is! List || rawCard.isEmpty) {
      throw const PreviewTemplateException('“card” lists no blocks.');
    }
    final card = <Map<String, Object?>>[];
    for (final block in rawCard) {
      if (block is! Map || _blockKind(block) == null) {
        throw PreviewTemplateException(
          'Unknown card block: ${jsonEncode(block)}',
        );
      }
      card.add(block.cast<String, Object?>());
    }
    return PreviewTemplate(
      id: id,
      name: name.trim(),
      author: json['author'] is String ? json['author'] as String : null,
      source: text,
      domains: domains,
      paths: paths,
      fetch: fetch as String?,
      fields: fields,
      card: card,
      edge: TemplateColor.values.asNameMap()[json['edge']],
      builtIn: builtIn,
    );
  }

  /// How well this template fits [url], or null when it does not.
  TemplateMatch? match(Uri url) {
    final host = url.host.toLowerCase();
    final domain = domains
        .where((d) => matchesDomain(host, d))
        .fold<String?>(
          null,
          (best, d) => best == null || d.length > best.length ? d : best,
        );
    if (domain == null) return null;
    TemplateMatch? best;
    for (final path in paths) {
      final params = path.match(url);
      if (params == null) continue;
      final found = TemplateMatch(
        template: this,
        params: {...params, 'host': host},
        specificity: (domain.length, path.literals, path.segments),
      );
      if (best == null || found.beats(best)) best = found;
    }
    return best;
  }

  /// The URL to fetch for [match], or null when there is none or it would
  /// leave the template's site.
  Uri? fetchUrl(TemplateMatch match) {
    final raw = fetch;
    if (raw == null) return null;
    final filled = raw.replaceAllMapped(
      RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*)\}'),
      (m) => Uri.encodeComponent(match.params[m[1]] ?? ''),
    );
    final url = Uri.tryParse(filled);
    if (url == null || url.scheme != 'https') return null;
    final host = url.host.toLowerCase();
    if (!domains.any((d) => matchesDomain(host, d))) return null;
    return url;
  }

  /// The card for [inputs]; null when no block has anything to show.
  TemplateCard? render(TemplateInputs inputs) {
    final values = <String, String>{...inputs.params};
    for (final MapEntry(:key, :value) in fields.entries) {
      if (value.resolve(inputs) case final v?) values[key] = v;
    }
    final blocks = [for (final block in card) ?_renderBlock(block, values)];
    if (blocks.isEmpty) return null;
    return TemplateCard(blocks: blocks, edge: edge);
  }
}

List<String> _strings(Object? json) => switch (json) {
  final String one => [one],
  final List<Object?> many => [
    for (final entry in many)
      if (entry is String) entry,
  ],
  _ => const [],
};

String? _blockKind(Map<Object?, Object?> block) {
  for (final kind in const [
    'header',
    'title',
    'text',
    'row',
    'badge',
    'diff',
    'stat',
    'thumbnail',
  ]) {
    if (block.containsKey(kind)) return kind;
  }
  return null;
}

@immutable
class TemplateMatch {
  const TemplateMatch({
    required this.template,
    required this.params,
    required this.specificity,
  });

  final PreviewTemplate template;
  final Map<String, String> params;

  /// Longer domain, then more fixed path parts, then more parts.
  final (int, int, int) specificity;

  int compareSpecificity(TemplateMatch other) {
    final (a1, a2, a3) = specificity;
    final (b1, b2, b3) = other.specificity;
    if (a1 != b1) return a1 - b1;
    if (a2 != b2) return a2 - b2;
    return a3 - b3;
  }

  bool beats(TemplateMatch other) => compareSpecificity(other) > 0;
}

/// The template for [url]: the most specific match; on a tie an imported
/// template before a built-in, then the one higher in [templates].
TemplateMatch? pickTemplate(Uri url, List<PreviewTemplate> templates) {
  TemplateMatch? best;
  for (final template in templates) {
    final found = template.match(url);
    if (found == null) continue;
    if (best == null) {
      best = found;
      continue;
    }
    final order = found.compareSpecificity(best);
    if (order > 0 ||
        (order == 0 && best.template.builtIn && !template.builtIn)) {
      best = found;
    }
  }
  return best;
}

/// Imported templates that collide with another enabled imported one: same
/// site and a path of the same shape, so only the higher one is used.
Set<String> templateConflicts(List<PreviewTemplate> enabled) {
  final conflicts = <String>{};
  final imported = enabled.where((t) => !t.builtIn).toList();
  for (var i = 0; i < imported.length; i++) {
    for (var j = i + 1; j < imported.length; j++) {
      final a = imported[i];
      final b = imported[j];
      final sameSite = a.domains.any(b.domains.contains);
      final sameShape = a.paths.any(
        (p) => b.paths.any((q) => q.shape == p.shape),
      );
      if (sameSite && sameShape) conflicts.addAll([a.id, b.id]);
    }
  }
  return conflicts;
}

// The rendered card ---------------------------------------------------------

sealed class TemplateBlock {
  const TemplateBlock();
}

class HeaderBlock extends TemplateBlock {
  const HeaderBlock(this.text);
  final String text;
}

class TitleBlock extends TemplateBlock {
  const TitleBlock(this.text);
  final String text;
}

class TextBlock extends TemplateBlock {
  const TextBlock(this.text, {this.lines = 3, this.color});
  final String text;
  final int lines;
  final TemplateColor? color;
}

class RowBlock extends TemplateBlock {
  const RowBlock(this.items);
  final List<TemplateBlock> items;
}

class BadgeBlock extends TemplateBlock {
  const BadgeBlock(this.text, {this.color});
  final String text;
  final TemplateColor? color;
}

class DiffBlock extends TemplateBlock {
  const DiffBlock(this.added, this.removed);
  final String? added;
  final String? removed;
}

class StatBlock extends TemplateBlock {
  const StatBlock(this.text, {this.icon});
  final String text;
  final String? icon;
}

class ThumbnailBlock extends TemplateBlock {
  const ThumbnailBlock(
    this.image, {
    this.wide = false,
    this.play = false,
    this.corner,
  });
  final Uri image;
  final bool wide;
  final bool play;
  final String? corner;
}

@immutable
class TemplateCard {
  const TemplateCard({required this.blocks, this.edge});

  final List<TemplateBlock> blocks;
  final TemplateColor? edge;
}

final _token = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*)(?:\|([a-z]+))?\}');

/// [text] with its `{placeholders}` filled; null when one has no value, so
/// nothing is shown half-filled.
String? fillTemplate(String text, Map<String, String> values) {
  var missing = false;
  final filled = text.replaceAllMapped(_token, (m) {
    final value = values[m[1]];
    if (value == null || value.isEmpty) {
      missing = true;
      return '';
    }
    return switch (m[2]) {
      'duration' => formatDuration(value) ?? value,
      'number' => formatCount(value),
      _ => value,
    };
  });
  if (missing) return null;
  final trimmed = filled.replaceAll(RegExp(r'\s+'), ' ').trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Seconds (`727`) or ISO 8601 (`PT12M7S`) as `12:07`.
String? formatDuration(String value) {
  int? seconds = int.tryParse(value);
  if (seconds == null) {
    final iso = RegExp(
      r'^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$',
    ).firstMatch(value);
    if (iso == null) return null;
    int part(int i) => int.tryParse(iso[i] ?? '') ?? 0;
    seconds = part(1) * 86400 + part(2) * 3600 + part(3) * 60 + part(4);
  }
  final h = seconds ~/ 3600;
  final m = seconds % 3600 ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// `12345` as `12.3k`.
String formatCount(String value) {
  final n = num.tryParse(value);
  if (n == null) return value;
  String short(num v, String unit) {
    final text = v >= 100 ? v.round().toString() : v.toStringAsFixed(1);
    return '${text.replaceAll(RegExp(r'\.0$'), '')}$unit';
  }

  if (n.abs() >= 1e6) return short(n / 1e6, 'M');
  if (n.abs() >= 1e3) return short(n / 1e3, 'k');
  return _scalar(n) ?? value;
}

TemplateColor? _color(Object? json, String? value) {
  final colors = TemplateColor.values.asNameMap();
  if (json is String) return colors[json];
  if (json is Map && value != null) return colors[json[value]];
  return null;
}

TemplateBlock? _renderBlock(Map<String, Object?> block, Map<String, String> v) {
  String? text(Object? raw) => raw is String ? fillTemplate(raw, v) : null;
  switch (_blockKind(block)) {
    case 'header':
      return text(block['header']).let(HeaderBlock.new);
    case 'title':
      return text(block['title']).let(TitleBlock.new);
    case 'text':
      final lines = block['lines'];
      return text(block['text']).let(
        (t) => TextBlock(
          t,
          lines: lines is int ? lines.clamp(1, 8) : 3,
          color: _color(block['color'], null),
        ),
      );
    case 'badge':
      return text(
        block['badge'],
      ).let((t) => BadgeBlock(t, color: _color(block['color'], t)));
    case 'diff':
      final parts = block['diff'];
      if (parts is! List || parts.length != 2) return null;
      final added = text(parts[0]);
      final removed = text(parts[1]);
      if (added == null && removed == null) return null;
      return DiffBlock(added, removed);
    case 'stat':
      final icon = block['icon'];
      return text(block['stat']).let(
        (t) => StatBlock(
          t,
          icon: icon is String && templateIcons.contains(icon) ? icon : null,
        ),
      );
    case 'thumbnail':
      final image = Uri.tryParse(text(block['thumbnail']) ?? '');
      if (image == null || !{'https', 'mxc'}.contains(image.scheme)) {
        return null;
      }
      return ThumbnailBlock(
        image,
        wide: block['size'] == 'wide',
        play: block['play'] == true,
        corner: text(block['corner']),
      );
    case 'row':
      final items = block['row'];
      if (items is! List) return null;
      final rendered = [
        for (final item in items)
          if (item is Map) ?_renderRowItem(item.cast<String, Object?>(), v),
      ];
      return rendered.isEmpty ? null : RowBlock(rendered);
  }
  return null;
}

TemplateBlock? _renderRowItem(
  Map<String, Object?> item,
  Map<String, String> v,
) {
  if (!item.containsKey('text')) return _renderBlock(item, v);
  final raw = item['text'];
  final text = raw is String ? fillTemplate(raw, v) : null;
  if (text == null) return null;
  return TextBlock(text, lines: 1, color: _color(item['color'], null));
}

extension<T extends Object> on T? {
  R? let<R>(R Function(T) f) {
    final self = this;
    return self == null ? null : f(self);
  }
}
