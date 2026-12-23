// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/common/context_card.dart';
import 'package:hardline/features/settings/panes/system_pane.dart';
import 'package:hardline/features/settings/system/autostart.dart';
import 'package:hardline/features/settings/system/network_prefs.dart';
import 'package:hardline/features/settings/system/system_prefs.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('parseProxy', () {
    test('reads host and port', () {
      final proxy = parseProxy(' proxy.example.org:3128 ')!;
      expect(proxy.host, 'proxy.example.org');
      expect(proxy.port, 3128);
      expect(proxy.user, isNull);
      expect(proxy.password, isNull);
    });

    test('takes an http:// in front and a name with password', () {
      final proxy = parseProxy('http://ole:p%40ss@10.0.0.1:8080/')!;
      expect(proxy.host, '10.0.0.1');
      expect(proxy.port, 8080);
      expect(proxy.user, 'ole');
      expect(proxy.password, 'p@ss');
    });

    test('refuses what is not a proxy', () {
      expect(parseProxy(''), isNull);
      expect(parseProxy('proxy.example.org'), isNull);
      expect(parseProxy('proxy.example.org:0'), isNull);
      expect(parseProxy('proxy.example.org:70000'), isNull);
      expect(parseProxy('a b:80'), isNull);
      // A stray percent sign is not an escape: invalid, not an exception.
      expect(parseProxy('ole:p%ss@10.0.0.1:8080'), isNull);
      expect(parseProxy('ole:p%E9ss@10.0.0.1:8080'), isNull);
    });
  });

  test('network prefs survive a round trip', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(NetworkPrefs.read(prefs), const NetworkPrefs());
    const saved = NetworkPrefs(mode: ProxyMode.manual, proxy: 'p:1');
    await saved.save(prefs);
    expect(NetworkPrefs.read(prefs), saved);
  });

  group('autostart', () {
    test('a Nix store path is replaced by the command on PATH', () {
      expect(
        Autostart.launchCommand('/nix/store/abc-hardline-1.0/bin/hardline'),
        'hardline',
      );
      expect(
        Autostart.launchCommand('/opt/hardline/hardline'),
        '/opt/hardline/hardline',
      );
    });

    test('the desktop entry passes --minimized when asked', () {
      final entry = Autostart.desktopEntry(
        '/opt/my apps/hardline',
        minimized: true,
      );
      expect(entry, contains('Exec="/opt/my apps/hardline" --minimized\n'));
      expect(
        Autostart.desktopEntry('hardline', minimized: false),
        contains('Exec=hardline\n'),
      );
    });

    test('the launch agent opens the bundle hidden when minimised', () {
      final agent = Autostart.launchAgent(
        '/Applications/Hardline.app',
        label: 'org.hardline.autostart',
        minimized: true,
      );
      expect(agent, contains('<string>-j</string>'));
      expect(agent, contains('<string>/Applications/Hardline.app</string>'));
      expect(agent, contains('<key>RunAtLoad</key><true/>'));
      expect(
        Autostart.launchAgent(
          '/Applications/Hardline.app',
          label: 'x',
          minimized: false,
        ),
        isNot(contains('-j')),
      );
    });
  });

  testWidgets('a manual proxy is saved once it reads as one', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: SystemPane()),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Custom proxy'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('settings_proxy_field')),
      'proxy',
    );
    await tester.pump();
    expect(find.text('Expected host:port'), findsOneWidget);
    FilledButton save() =>
        tester.widget(find.byKey(const Key('settings_proxy_save')));
    expect(save().onPressed, isNull);

    await tester.enterText(
      find.byKey(const Key('settings_proxy_field')),
      'proxy:3128',
    );
    await tester.pump();
    save().onPressed!();
    await tester.pump();
    expect(
      NetworkPrefs.read(prefs),
      const NetworkPrefs(mode: ProxyMode.manual, proxy: 'proxy:3128'),
    );
    expect(
      find.text('Takes effect the next time Hardline starts.'),
      findsOneWidget,
    );
  });

  testWidgets('the settings file card asks before exporting', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: SystemPane()),
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.byKey(const Key('settings_export')));
    expect(find.byKey(const Key('settings_import')), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_export')));
    await tester.pumpAndSettle();
    expect(find.text('Export settings'), findsOneWidget);
    // Nobody is signed in here, so there is no account to include.
    expect(find.byKey(const Key('settings_export_account')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Export settings'), findsNothing);
  });

  testWidgets('the language is picked from a menu, also by keyboard', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp(
            theme: ref.watch(themeDataProvider),
            home: const Scaffold(body: SystemPane()),
          ),
        ),
      ),
    );
    String? language() => container.read(systemPrefsProvider).language;
    final button = find.byKey(const Key('settings_language'));
    Finder inButton(String text) =>
        find.descendant(of: button, matching: find.text(text));
    expect(inButton('Same as the system'), findsOneWidget);
    // Tab shows where it is, with a ring in the button's own shape.
    BorderSide? ring() {
      final material = tester.widget<Material>(
        find.descendant(of: button, matching: find.byType(Material)).first,
      );
      return (material.shape as OutlinedBorder?)?.side;
    }

    final unfocused = ring();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(ring(), isNot(unfocused));

    await tester.tap(button);
    await tester.pumpAndSettle();
    // The menu hangs under the button, right edges in line.
    final menu = tester.getRect(find.byType(ContextMenuCard));
    expect(menu.top, greaterThanOrEqualTo(tester.getRect(button).bottom));
    expect(menu.right, moreOrLessEquals(tester.getRect(button).right));
    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();
    expect(language(), 'de');
    expect(inButton('Deutsch'), findsOneWidget);
    expect(find.byType(ContextMenuCard), findsNothing);

    // Back to the first entry, the system's language, without the mouse.
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget);
    // The menu starts at the current choice, one below it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(language(), isNull);
    expect(inButton('Same as the system'), findsOneWidget);
  });
}
