// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import '../../l10n/l10n.dart';

/// What the formatting bar can do to the composer's text.
///
/// The composer stays Markdown: each button writes the Markdown for what it
/// names around the selection, as GitHub's and Discord's bars do. What is
/// sent is then exactly what the text says, and editing a message brings the
/// same text back.
enum ComposerFormat {
  bold('**', shortcut: 'Ctrl+B'),
  italic('_', shortcut: 'Ctrl+I'),
  strike('~~'),
  code('`'),
  spoiler('||'),
  maths(r'$$'),
  link(''),
  codeBlock('```'),
  quote('> '),
  bullets('- '),
  numbers('1. ');

  const ComposerFormat(this.marker, {this.shortcut});

  String get label => switch (this) {
    ComposerFormat.bold => l10n.bold,
    ComposerFormat.italic => l10n.italic,
    ComposerFormat.strike => l10n.strikethrough,
    ComposerFormat.code => l10n.inlineCode,
    ComposerFormat.spoiler => l10n.spoiler,
    ComposerFormat.maths => l10n.mathsLatex,
    ComposerFormat.link => l10n.link,
    ComposerFormat.codeBlock => l10n.codeBlock,
    ComposerFormat.quote => l10n.quote,
    ComposerFormat.bullets => l10n.bulletedList,
    ComposerFormat.numbers => l10n.numberedList,
  };

  final String marker;
  final String? shortcut;

  bool get isLinePrefix => this == quote || this == bullets || this == numbers;
}

/// [value] with [format] applied to its selection, or taken off again when
/// the selection already has it.
TextEditingValue applyComposerFormat(
  TextEditingValue value,
  ComposerFormat format,
) {
  final text = value.text;
  final selection = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final start = selection.start;
  final end = selection.end;
  final selected = text.substring(start, end);

  switch (format) {
    case ComposerFormat.link:
      // `[label](url)`, with the url selected so it can be typed over. A
      // selection that is itself an address becomes the url instead.
      final isUrl = RegExp(r'^https?://\S+$').hasMatch(selected);
      final label = isUrl ? '' : (selected.isEmpty ? 'text' : selected);
      final url = isUrl ? selected : 'https://';
      final inserted = '[$label]($url)';
      final out = text.replaceRange(start, end, inserted);
      final caret = isUrl
          ? TextSelection.collapsed(offset: start + 1)
          : TextSelection(
              baseOffset: start + label.length + 3,
              extentOffset: start + label.length + 3 + url.length,
            );
      return TextEditingValue(text: out, selection: caret);

    case ComposerFormat.codeBlock:
      final before = start > 0 && text[start - 1] != '\n' ? '\n' : '';
      final after = end < text.length && text[end] != '\n' ? '\n' : '';
      final inserted = '$before```\n$selected\n```$after';
      final out = text.replaceRange(start, end, inserted);
      final inner = start + before.length + 4;
      return TextEditingValue(
        text: out,
        selection: TextSelection(
          baseOffset: inner,
          extentOffset: inner + selected.length,
        ),
      );

    case ComposerFormat.quote ||
        ComposerFormat.bullets ||
        ComposerFormat.numbers:
      return _prefixLines(value.copyWith(selection: selection), format);

    default:
      final marker = format.marker;
      final m = marker.length;
      // Already wrapped, just outside the selection: take it off.
      if (start >= m &&
          end + m <= text.length &&
          text.substring(start - m, start) == marker &&
          text.substring(end, end + m) == marker) {
        final out = text
            .replaceRange(end, end + m, '')
            .replaceRange(start - m, start, '');
        return TextEditingValue(
          text: out,
          selection: TextSelection(
            baseOffset: start - m,
            extentOffset: end - m,
          ),
        );
      }
      // Wrapped inside the selection: the same.
      if (selected.length >= 2 * m &&
          selected.startsWith(marker) &&
          selected.endsWith(marker)) {
        final inner = selected.substring(m, selected.length - m);
        return TextEditingValue(
          text: text.replaceRange(start, end, inner),
          selection: TextSelection(
            baseOffset: start,
            extentOffset: start + inner.length,
          ),
        );
      }
      final out = text.replaceRange(start, end, '$marker$selected$marker');
      return TextEditingValue(
        text: out,
        selection: TextSelection(baseOffset: start + m, extentOffset: end + m),
      );
  }
}

TextEditingValue _prefixLines(TextEditingValue value, ComposerFormat format) {
  final text = value.text;
  final from = value.selection.start;
  final lineStart = from == 0 ? 0 : text.lastIndexOf('\n', from - 1) + 1;
  var lineEnd = text.indexOf('\n', value.selection.end);
  if (lineEnd < 0) lineEnd = text.length;
  final lines = text.substring(lineStart, lineEnd).split('\n');

  final numbered = RegExp(r'^\d+\. ');
  bool has(String line) => format == ComposerFormat.numbers
      ? numbered.hasMatch(line)
      : line.startsWith(format.marker);
  final remove = lines.every(has);

  final out = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (remove) {
      out.add(
        format == ComposerFormat.numbers
            ? line.replaceFirst(numbered, '')
            : line.substring(format.marker.length),
      );
    } else {
      final prefix = format == ComposerFormat.numbers
          ? '${i + 1}. '
          : format.marker;
      out.add('$prefix$line');
    }
  }
  final replaced = out.join('\n');
  return TextEditingValue(
    text: text.replaceRange(lineStart, lineEnd, replaced),
    selection: lines.length == 1 && value.selection.isCollapsed
        ? TextSelection.collapsed(offset: lineStart + replaced.length)
        : TextSelection(
            baseOffset: lineStart,
            extentOffset: lineStart + replaced.length,
          ),
  );
}
