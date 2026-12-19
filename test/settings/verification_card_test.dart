// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/settings/verification/incoming_verification.dart';
import 'package:hardline/features/settings/verification/verification_dialog.dart';
import 'package:hardline/features/settings/verification/verification_session.dart';
import 'package:matrix/encryption.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hardline/theme/metrics.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_builder.dart';

/// Only what the floating card reads.
class _FakeSession extends ChangeNotifier implements VerificationSession {
  _FakeSession(this.state, {this.own = true});

  @override
  KeyVerificationState state;

  final bool own;
  int matched = 0;
  String? unlockedWith;

  @override
  bool get isSelfVerification => own;
  @override
  String get userId => own ? '@me:x' : '@lena:x';
  @override
  String? get deviceId => 'QWERTYUIOP';
  @override
  String? get deviceName => 'Kai’s MacBook';
  @override
  bool get showsEmoji => true;
  @override
  bool get showsDigits => true;
  @override
  List<KeyVerificationEmoji> get emojis => [
    for (final n in [0, 1, 2, 3, 4, 5, 6]) KeyVerificationEmoji(n),
  ];
  @override
  List<String> get digitGroups => const ['182', '340', '965', '117'];
  @override
  Future<void> confirmMatch() async => matched++;
  @override
  Future<void> unlockSsss(String recoveryKey) async =>
      unlockedWith = recoveryKey;
  @override
  Future<bool> signedWithAccountKeys() async => true;

  @override
  String? canceledCode;
  @override
  String? get cancelReason => canceledCode;
  int cancelled = 0;
  @override
  Future<void> cancel() async => cancelled++;

  void go(KeyVerificationState next) {
    state = next;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester, _FakeSession session) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(body: VerificationDialog(session: session)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('comparing shows seven emoji and switches to numbers', (
    tester,
  ) async {
    final session = _FakeSession(KeyVerificationState.askSas);
    await pump(tester, session);
    expect(find.byKey(const Key('verification_card')), findsOneWidget);
    expect(find.text('Do these match?'), findsOneWidget);
    expect(find.text('This computer · Kai’s MacBook · QWERTYUIOP'), findsOne);
    await tester.tap(find.byKey(const Key('verification_show_emoji')));
    await tester.pump();
    expect(find.text(KeyVerificationEmoji(0).name), findsOneWidget);

    await tester.tap(find.byKey(const Key('verification_show_numbers')));
    await tester.pump();
    expect(find.text('182'), findsOneWidget);

    await tester.tap(find.byKey(const Key('verification_match')));
    await tester.pump();
    expect(session.matched, 1);
  });

  testWidgets('the recovery key is typed in the card', (tester) async {
    final session = _FakeSession(KeyVerificationState.askSSSS);
    await pump(tester, session);
    await tester.tap(find.byKey(const Key('verification_unlock')));
    await tester.pump();
    expect(session.unlockedWith, isNull, reason: 'nothing typed yet');

    // Spaces and dashes typed or pasted along fall away; the boxes fill
    // with the rest, and the key goes on in groups of four.
    await tester.enterText(
      find.byKey(const Key('recovery_key_input')),
      'EsT1 2Abc-3def g',
    );
    await tester.pump();
    final group = find.byKey(const Key('recovery_key_group_1'));
    expect(
      find.descendant(of: group, matching: find.text('A')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('verification_unlock')));
    await tester.pump();
    expect(session.unlockedWith, 'EsT1 2Abc 3def g');
  });

  testWidgets('the whole recovery key shows, and no more fits', (tester) async {
    final session = _FakeSession(KeyVerificationState.askSSSS);
    await pump(tester, session);
    await tester.enterText(
      find.byKey(const Key('recovery_key_input')),
      'A' * 60,
    );
    await tester.pump();
    for (var g = 0; g < 12; g++) {
      expect(find.byKey(Key('recovery_key_group_$g')), findsOneWidget);
    }
    expect(find.text('A'), findsNWidgets(48));
  });

  testWidgets('a passphrase goes in a plain field', (tester) async {
    final session = _FakeSession(KeyVerificationState.askSSSS);
    await pump(tester, session);
    await tester.tap(find.byKey(const Key('verification_key_kind')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('verification_passphrase')),
      'correct horse battery',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('verification_unlock')));
    await tester.pump();
    expect(session.unlockedWith, 'correct horse battery');
  });

  testWidgets('a finished verification shows the green shield', (tester) async {
    final session = _FakeSession(KeyVerificationState.askSas);
    await pump(tester, session);
    session.go(KeyVerificationState.done);
    await tester.pump();
    await tester.pump();
    expect(find.text('Session verified'), findsOneWidget);
    expect(find.byKey(const Key('verification_mark_ok')), findsOneWidget);
    expect(find.byKey(const Key('verification_done')), findsOneWidget);
  });

  testWidgets('another person is named by their user id', (tester) async {
    final session = _FakeSession(KeyVerificationState.askAccept, own: false);
    await pump(tester, session);
    expect(find.text('Verify @lena:x'), findsOneWidget);
    expect(find.text('This computer · @lena:x'), findsOneWidget);
    expect(find.byKey(const Key('verification_start')), findsOneWidget);
  });

  testWidgets('the request card names the device and offers Verify', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    var accepted = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: VerificationRequestCard(
                session: _FakeSession(KeyVerificationState.askAccept),
                onAccept: () => accepted++,
                onDecline: () {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      find.text('Kai’s MacBook wants to verify this session'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('verification_request_accept')));
    expect(accepted, 1);
  });

  testWidgets(
    'the request card has no fallback text style outside a Scaffold',
    (tester) async {
      // The listener stacks the card over the shell's Scaffold, so nothing
      // above it is a Material. Text there would otherwise get Flutter's
      // yellow double underline.
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [prefsProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
            home: Stack(
              children: [
                Positioned(
                  top: 16,
                  right: 16,
                  width: 340,
                  child: VerificationRequestCard(
                    session: _FakeSession(KeyVerificationState.askAccept),
                    onAccept: () {},
                    onDecline: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final texts = tester.widgetList<RichText>(
        find.descendant(
          of: find.byKey(const Key('verification_request_card')),
          matching: find.byType(RichText),
        ),
      );
      expect(texts, isNotEmpty);
      for (final text in texts) {
        expect(text.text.style?.decoration, isNot(TextDecoration.underline));
      }
    },
  );

  testWidgets('"Later" puts the request away, "Show" brings it back', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    var later = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: VerificationRequestCard(
                session: _FakeSession(KeyVerificationState.askAccept),
                onAccept: () {},
                onDecline: () {},
                onLater: () => later++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('verification_request_later')));
    expect(later, 1);

    var shown = 0;
    var closed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: VerificationLaterNotice(
                onShow: () => shown++,
                onClose: () => closed++,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Verification request set aside.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('verification_later_show')));
    await tester.tap(find.byKey(const Key('verification_later_close')));
    expect((shown, closed), (1, 1));
  });

  testWidgets('a failed verification offers to try again', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final session = _FakeSession(KeyVerificationState.error)
      ..canceledCode = 'm.mismatched_sas';
    VerificationSession? restarted;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildThemeData(AppPalettes.dark, AppMetrics.standard),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => VerificationDialog.show(
                  context,
                  session,
                  restart: (ended) async {
                    restarted = ended;
                    return null;
                  },
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Verification stopped'), findsOneWidget);
    await tester.tap(find.byKey(const Key('verification_try_again')));
    await tester.pumpAndSettle();
    expect(restarted, same(session));
    expect(find.byKey(const Key('verification_card')), findsNothing);
    // No new request could go out: said so, not left silent.
    expect(find.text('Verification failed.'), findsOneWidget);
  });

  testWidgets('no "Try again" when another device answered', (tester) async {
    final session = _FakeSession(KeyVerificationState.error)
      ..canceledCode = 'm.accepted';
    await pump(tester, session);
    expect(find.byKey(const Key('verification_close')), findsOneWidget);
    expect(find.byKey(const Key('verification_try_again')), findsNothing);
  });
}
