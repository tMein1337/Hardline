// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import '../../../core/matrix/media_limit.dart';

/// Endings that are plain text whatever MIME type the sender's client chose.
const _textExtensions = {
  'txt', 'log', 'md', 'markdown', 'json', 'jsonc', 'yml', 'yaml', 'toml', //
  'ini', 'conf', 'cfg', 'env', 'html', 'htm', 'css', 'scss', 'less', 'js',
  'mjs', 'cjs', 'jsx', 'ts', 'tsx', 'dart', 'py', 'rs', 'go', 'c', 'h', 'cpp',
  'hpp', 'cs', 'java', 'kt', 'sh', 'bash', 'zsh', 'fish', 'ps1', 'bat', 'cmd',
  'nix', 'lock', 'csv', 'tsv', 'sql', 'patch', 'diff', 'ics', 'pem', 'asc',
  'pub', 'xml', 'svg', 'gitignore', 'gitattributes',
};

/// Whether a file of this name and type is shown as text.
bool isTextFile(String name, {String? mimeType}) {
  final base = p.basename(name).toLowerCase();
  final extension = base.startsWith('.') && !base.substring(1).contains('.')
      ? base.substring(1)
      : p.extension(base).replaceFirst('.', '');
  if (_textExtensions.contains(extension)) return true;
  final mime = mimeType?.toLowerCase() ?? '';
  return mime.startsWith('text/') ||
      mime == 'application/json' ||
      mime == 'application/xml' ||
      mime == 'application/x-yaml' ||
      mime == 'application/javascript';
}

/// The most of a text file that is ever read: past this the viewer says it
/// shows the start only.
const kMaxTextBytes = 1024 * 1024;

/// The download limit for a text file shown inline.
const _maxUnknownTextBytes = 8 * kMaxTextBytes;

/// The lines of a text file as far as it was read.
@immutable
class TextFileLines {
  const TextFileLines({required this.lines, required this.cut});

  final List<String> lines;

  /// True when the file is longer than what was read.
  final bool cut;

  static TextFileLines decode(Uint8List bytes, {int? size}) {
    final read = bytes.length > kMaxTextBytes
        ? Uint8List.sublistView(bytes, 0, kMaxTextBytes)
        : bytes;
    final text = utf8.decode(read, allowMalformed: true);
    final lines = const LineSplitter().convert(text);
    return TextFileLines(
      lines: lines,
      cut:
          bytes.length > kMaxTextBytes || (size != null && size > bytes.length),
    );
  }
}

/// Whether [event] is a text attachment small enough to show in the chat.
bool canPreviewText(Event event) {
  final name = event.content.tryGet<String>('filename') ?? event.body;
  final mime = event.infoMap.tryGet<String>('mimetype');
  final size = event.infoMap.tryGet<int>('size');
  return isTextFile(name, mimeType: mime) &&
      (size == null || size <= kMaxTextBytes);
}

/// Downloads (or takes from the cache) and decodes a text attachment.
Future<TextFileLines> loadTextFile(Event event) async {
  // Shown without a click, so it gets a small limit whatever it claims.
  final file = await downloadAttachment(event, atMost: _maxUnknownTextBytes);
  return TextFileLines.decode(
    file.bytes,
    size: event.infoMap.tryGet<int>('size'),
  );
}
