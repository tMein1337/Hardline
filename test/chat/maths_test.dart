// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/widgets/maths.dart';

void main() {
  test('ordinary formulas are typeset', () {
    expect(mathsTooComplex(r'\frac{a^2 + b^2}{\sqrt{c}}'), false);
    expect(mathsTooComplex(r'\{ x \mid x > 0 \}'), false);
  });

  test('deep or long formulas are not', () {
    expect(mathsTooComplex('${r'\frac{1}{' * 1000}x${'}' * 1000}'), true);
    expect(mathsTooComplex(r'\sqrt{x}' * 7500), true);
    expect(mathsTooComplex('${'{' * (kMaxMathsDepth + 1)}x'), true);
    expect(
      mathsTooComplex('${'{' * kMaxMathsDepth}x${'}' * kMaxMathsDepth}'),
      false,
    );
  });

  Future<void> show(WidgetTester tester, String tex) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: mathsView(
            tex,
            style: const TextStyle(fontSize: 15),
            fallback: () => const Text('as text'),
          ),
        ),
      ),
    ),
  );

  testWidgets('a formula bomb is shown as text', (tester) async {
    await show(tester, '${r'\frac{1}{' * 1000}x${'}' * 1000}');
    expect(find.text('as text'), findsOneWidget);
    expect(find.byType(Math), findsNothing);
  });

  testWidgets('a formula at the limits is typeset', (tester) async {
    await show(tester, '${r'\frac{1}{' * 20}x${'}' * 20}');
    expect(find.byType(Math), findsOneWidget);
    expect(find.text('as text'), findsNothing);
  });

  testWidgets('a broken formula falls back', (tester) async {
    await show(tester, r'\frac{');
    expect(find.text('as text'), findsOneWidget);
  });
}
