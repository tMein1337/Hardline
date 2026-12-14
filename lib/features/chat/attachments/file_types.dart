// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../theme/palettes.dart';
import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';

/// A kind of file as the icons tell them apart: one glyph (or a short word)
/// and one colour per type.
@immutable
class FileType {
  const FileType(
    this.label,
    this.extensions,
    this.color, {
    this.icon,
    this.text,
  });

  final String label;
  final List<String> extensions;
  final Color color;
  final IconData? icon;

  /// A short word drawn instead of [icon] ("PDF", "JS", "{}").
  final String? text;
}

List<FileType> get _types => <FileType>[
  FileType(
    l10n.image,
    ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'avif'],
    FileTypeColors.image,
    icon: Icons.image_outlined,
  ),
  FileType(l10n.vector, ['svg'], FileTypeColors.vector, icon: Icons.gesture),
  FileType(
    l10n.video,
    ['mp4', 'mkv', 'webm', 'mov', 'avi', 'm4v'],
    FileTypeColors.video,
    icon: Icons.videocam_outlined,
  ),
  FileType(
    l10n.audio,
    ['mp3', 'flac', 'ogg', 'opus', 'wav', 'm4a'],
    FileTypeColors.audio,
    icon: Icons.music_note_outlined,
  ),
  FileType('PDF', ['pdf'], FileTypeColors.pdf, text: 'PDF'),
  FileType(
    l10n.archive,
    ['zip', '7z', 'rar', 'tar', 'gz', 'xz', 'zst', 'tgz'],
    FileTypeColors.archive,
    icon: Icons.folder_zip_outlined,
  ),
  FileType(l10n.text, ['txt'], FileTypeColors.text, icon: Icons.notes),
  FileType(
    l10n.log2,
    ['log'],
    FileTypeColors.log,
    icon: Icons.receipt_long_outlined,
  ),
  FileType(
    l10n.markdown,
    ['md', 'markdown'],
    FileTypeColors.markdown,
    text: 'M↓',
  ),
  FileType('JSON', ['json', 'jsonc'], FileTypeColors.json, text: '{}'),
  FileType('YAML', ['yml', 'yaml'], FileTypeColors.yaml, text: 'yml'),
  FileType(
    l10n.config,
    ['toml', 'ini', 'conf', 'cfg', 'env'],
    FileTypeColors.config,
    icon: Icons.settings_outlined,
  ),
  FileType('HTML', ['html', 'htm'], FileTypeColors.html, icon: Icons.code),
  FileType('CSS', ['css', 'scss', 'less'], FileTypeColors.css, text: '#'),
  FileType(
    'JavaScript',
    ['js', 'mjs', 'cjs', 'jsx'],
    FileTypeColors.javascript,
    text: 'JS',
  ),
  FileType('TypeScript', ['ts', 'tsx'], FileTypeColors.typescript, text: 'TS'),
  FileType('Dart', ['dart'], FileTypeColors.dart, icon: Icons.flutter_dash),
  FileType('Python', ['py'], FileTypeColors.python, text: 'py'),
  FileType('Rust', ['rs'], FileTypeColors.rust, text: 'RS'),
  FileType('Go', ['go'], FileTypeColors.go, text: 'GO'),
  FileType(
    'C / C++ / C#',
    ['c', 'h', 'cpp', 'hpp', 'cs'],
    FileTypeColors.c,
    text: 'C',
  ),
  FileType(
    'Java / Kotlin',
    ['java', 'kt', 'jar'],
    FileTypeColors.java,
    icon: Icons.coffee_outlined,
  ),
  FileType(
    l10n.shell,
    ['sh', 'bash', 'zsh', 'fish'],
    FileTypeColors.shell,
    icon: Icons.terminal,
  ),
  FileType(
    'PowerShell / Batch',
    ['ps1', 'bat', 'cmd'],
    FileTypeColors.powershell,
    text: '>_',
  ),
  FileType('Nix', ['nix'], FileTypeColors.nix, icon: Icons.ac_unit),
  FileType(
    l10n.lockfile,
    ['lock'],
    FileTypeColors.lockfile,
    icon: Icons.lock_outline,
  ),
  FileType(
    l10n.windowsProgram,
    ['exe', 'com', 'scr'],
    FileTypeColors.windowsProgram,
    icon: Icons.window_outlined,
  ),
  FileType(
    l10n.installer,
    ['msi', 'msix', 'appx', 'pkg', 'mpkg'],
    FileTypeColors.installer,
    icon: Icons.install_desktop_outlined,
  ),
  FileType(l10n.macosApp, ['app'], FileTypeColors.macApp, icon: Icons.apps),
  FileType(
    l10n.executable,
    ['appimage', 'run', 'bin', 'out'],
    FileTypeColors.executable,
    icon: Icons.play_arrow_outlined,
  ),
  FileType(
    l10n.diskImage,
    ['dmg', 'iso', 'img'],
    FileTypeColors.diskImage,
    icon: Icons.album_outlined,
  ),
  FileType(
    l10n.linuxPackage,
    ['deb', 'rpm', 'flatpak', 'snap'],
    FileTypeColors.linuxPackage,
    icon: Icons.inventory_2_outlined,
  ),
  FileType(
    l10n.androidApp,
    ['apk', 'aab'],
    FileTypeColors.android,
    text: 'APK',
  ),
  FileType(
    'Word / Writer',
    ['doc', 'docx', 'odt', 'rtf'],
    FileTypeColors.word,
    text: 'W',
  ),
  FileType(l10n.sheet, ['xls', 'xlsx', 'ods'], FileTypeColors.sheet, text: 'X'),
  FileType(
    l10n.slides,
    ['ppt', 'pptx', 'odp'],
    FileTypeColors.slides,
    text: 'P',
  ),
  FileType(
    l10n.tableData,
    ['csv', 'tsv'],
    FileTypeColors.tableData,
    icon: Icons.table_chart_outlined,
  ),
  FileType(
    l10n.database,
    ['sql', 'sqlite', 'db'],
    FileTypeColors.database,
    icon: Icons.storage_outlined,
  ),
  FileType(
    l10n.font,
    ['ttf', 'otf', 'woff', 'woff2'],
    FileTypeColors.font,
    text: 'Aa',
  ),
  FileType(
    'Git',
    ['gitignore', 'gitattributes', 'patch', 'diff'],
    FileTypeColors.git,
    icon: Icons.merge_type,
  ),
  FileType(
    'Key / certificate',
    ['pem', 'key', 'asc', 'crt', 'pub'],
    FileTypeColors.key,
    icon: Icons.key_outlined,
  ),
  FileType(
    l10n.calendar,
    ['ics'],
    FileTypeColors.calendar,
    icon: Icons.event_outlined,
  ),
];

final _byExtension = {
  for (final type in _types)
    for (final extension in type.extensions) extension: type,
};

/// The type of a file from its name, then from the MIME type the sender gave.
/// Null when neither says anything this list knows.
FileType? fileTypeOf(String name, {String? mimeType}) {
  final base = p.basename(name).toLowerCase();
  // ".gitignore" has no extension in the usual sense: the whole name is it.
  final extension = base.startsWith('.') && !base.substring(1).contains('.')
      ? base.substring(1)
      : p.extension(base).replaceFirst('.', '');
  if (_byExtension[extension] case final type?) return type;
  final mime = mimeType?.toLowerCase() ?? '';
  if (mime.startsWith('image/svg')) return _byExtension['svg'];
  if (mime.startsWith('image/')) return _byExtension['png'];
  if (mime.startsWith('video/')) return _byExtension['mp4'];
  if (mime.startsWith('audio/')) return _byExtension['mp3'];
  if (mime == 'application/pdf') return _byExtension['pdf'];
  if (mime == 'application/json') return _byExtension['json'];
  if (mime.startsWith('text/')) return _byExtension['txt'];
  return null;
}

/// All known types, for tests and a future overview.
List<FileType> get allFileTypes => List.unmodifiable(_types);

/// The icon of a file: its type's glyph in its colour on a tile of that colour
/// at 14 %, or the extension on a plain page when the type is unknown.
class FileTypeIcon extends StatelessWidget {
  const FileTypeIcon({
    super.key,
    required this.name,
    this.mimeType,
    this.size = 40,
    this.tile = true,
  });

  final String name;
  final String? mimeType;
  final double size;

  /// The coloured square behind the glyph; off in dense lists.
  final bool tile;

  @override
  Widget build(BuildContext context) {
    final type = fileTypeOf(name, mimeType: mimeType);
    final light = Theme.of(context).brightness == Brightness.light;
    var color = type?.color ?? FileTypeColors.fallback;
    if (light) {
      final hsl = HSLColor.fromColor(color);
      color = hsl.withLightness((hsl.lightness * 0.7).clamp(0, 1)).toColor();
    }
    final glyph = size * (tile ? 0.6 : 1);

    Widget inner;
    if (type == null) {
      final extension = p.extension(name).replaceFirst('.', '').toUpperCase();
      inner = Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.insert_drive_file_outlined, size: glyph, color: color),
          if (extension.isNotEmpty && extension.length <= 4)
            Padding(
              padding: EdgeInsets.only(top: glyph * 0.25),
              child: Text(
                extension,
                style: TextStyle(
                  fontSize: glyph * 0.22,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
        ],
      );
    } else if (type.icon != null) {
      inner = Icon(type.icon, size: glyph, color: color);
    } else {
      final text = type.text!;
      inner = Text(
        text,
        style: TextStyle(
          fontSize:
              glyph *
              (text.length <= 1
                  ? 0.7
                  : text.length == 2
                  ? 0.5
                  : 0.38),
          fontWeight: FontWeight.w800,
          color: color,
          height: 1,
        ),
      );
    }

    return Container(
      key: Key('file_icon_${type?.label ?? 'fallback'}'),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: tile
          ? ShapeDecoration(
              color: color.withValues(alpha: 0.14),
              shape: context.shapes.rounded(size / 4),
            )
          : null,
      child: inner,
    );
  }
}
