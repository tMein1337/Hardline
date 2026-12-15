// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Formulas from `data-mx-maths`, typeset within limits.
///
/// Typesetting runs on the UI thread and its cost grows with the depth of the
/// formula. Without a limit, 10 KB of nested `\frac` held the interface for
/// ten seconds, on every rebuild of the message. Anything past the limits
/// below is shown as the text the sender sent alongside it instead.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_math_fork/tex.dart';

/// The longest formula that is typeset. Far past anything a person writes in
/// a chat message.
const kMaxMathsLength = 2000;

/// The deepest nesting of groups that is typeset.
const kMaxMathsDepth = 40;

/// Whether [tex] is too long or too deep to typeset.
bool mathsTooComplex(String tex) {
  if (tex.length > kMaxMathsLength) return true;
  var depth = 0;
  var deepest = 0;
  var escaped = false;
  for (final unit in tex.codeUnits) {
    if (escaped) {
      escaped = false;
      continue;
    }
    switch (unit) {
      case 0x5C: // backslash: the next character is literal in `\{`
        escaped = true;
      case 0x7B: // {
        depth++;
        if (depth > deepest) deepest = depth;
      case 0x7D: // }
        if (depth > 0) depth--;
    }
  }
  return deepest > kMaxMathsDepth;
}

/// Parsed formulas, so a rebuild of the message does not parse again.
final _parsed = <String, (SyntaxTree?, ParseException?)>{};
const _parsedLimit = 256;

(SyntaxTree?, ParseException?) _parse(String tex) {
  final cached = _parsed.remove(tex);
  if (cached != null) return _parsed[tex] = cached;
  (SyntaxTree?, ParseException?) result;
  try {
    result = (
      SyntaxTree(greenRoot: TexParser(tex, const TexParserSettings()).parse()),
      null,
    );
  } on ParseException catch (error) {
    result = (null, error);
  } on Object catch (error) {
    result = (null, ParseException('$error'));
  }
  _parsed[tex] = result;
  if (_parsed.length > _parsedLimit) _parsed.remove(_parsed.keys.first);
  return result;
}

/// [tex] typeset, or [fallback] when it is too complex or does not parse.
Widget mathsView(
  String tex, {
  required TextStyle style,
  required Widget Function() fallback,
}) {
  if (mathsTooComplex(tex)) return fallback();
  final (ast, error) = _parse(tex);
  return Math(
    ast: ast,
    parseError: error,
    textStyle: style,
    onErrorFallback: (_) => fallback(),
  );
}
