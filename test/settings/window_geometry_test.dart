// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/features/accounts/account_windows.dart';
import 'package:hardline/features/settings/system/system_prefs.dart';
import 'package:hardline/features/settings/system/window_geometry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('hardline/windows');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // The runner side of this lives in the Windows and Linux runners.
  final runnerRestores = Platform.isWindows || Platform.isLinux;

  const geometry = <String, Object?>{
    'x': 40,
    'y': 30,
    'width': 1500,
    'height': 950,
    'maximized': false,
  };

  late List<MethodCall> calls;
  Object? current;

  setUp(() {
    calls = [];
    current = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getGeometry' => current,
        'restoreGeometry' => true,
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  /// What the runner does when the window has stopped moving.
  Future<void> runnerReports(Object? geometry) async {
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('geometryChanged', geometry),
      ),
      (_) {},
    );
  }

  ProviderContainer container(SharedPreferences prefs, {String? account}) {
    final container = ProviderContainer(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        windowAccountProvider.overrideWithValue(account),
      ],
    );
    addTearDown(container.dispose);
    container.listen(windowGeometryEffectsProvider, (_, _) {});
    return container;
  }

  test('remembering the window is on unless turned off', () {
    expect(const SystemPrefs().rememberWindow, isTrue);
    expect(SystemPrefs.fromJson(const {}).rememberWindow, isTrue);
    expect(
      SystemPrefs.fromJson(const {'rememberWindow': false}).rememberWindow,
      isFalse,
    );
    expect(
      SystemPrefs.fromJson(
        const SystemPrefs(rememberWindow: false).toJson(),
      ).rememberWindow,
      isFalse,
    );
  });

  test('each account window has a key of its own', () {
    expect(windowGeometryKey(null), isNot(windowGeometryKey('a')));
    expect(windowGeometryKey('a'), isNot(windowGeometryKey('b')));
  });

  test('only what a runner reports counts as geometry', () {
    expect(isValidWindowGeometry(geometry), isTrue);
    // Wayland: no position.
    expect(
      isValidWindowGeometry(const {
        'width': 800,
        'height': 600,
        'maximized': true,
      }),
      isTrue,
    );
    expect(
      isValidWindowGeometry(const {
        'x': 1,
        'width': 800,
        'height': 600,
        'maximized': false,
      }),
      isFalse,
    );
    expect(
      isValidWindowGeometry(const {
        'width': 0,
        'height': 600,
        'maximized': false,
      }),
      isFalse,
    );
    expect(isValidWindowGeometry(const {'width': 800}), isFalse);
  });

  group('on Windows and Linux', skip: !runnerRestores, () {
    test('what the runner reports is stored and handed back', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container(prefs);
      await pumpEventQueue();

      await runnerReports(geometry);
      await pumpEventQueue();
      expect(jsonDecode(prefs.getString(windowGeometryKey(null))!), geometry);

      calls.clear();
      await restoreWindowGeometry(prefs, null);
      expect(calls.single.method, 'restoreGeometry');
      expect(calls.single.arguments, geometry);
    });

    test('an account window keeps its own geometry', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container(prefs, account: 'second');
      await pumpEventQueue();

      await runnerReports(geometry);
      await pumpEventQueue();
      expect(prefs.getString(windowGeometryKey('second')), isNotNull);
      expect(prefs.getString(windowGeometryKey(null)), isNull);

      calls.clear();
      await restoreWindowGeometry(prefs, null);
      expect(calls, isEmpty);
    });

    test('the window as it is now is stored when it starts', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      current = geometry;
      container(prefs);
      await pumpEventQueue();
      expect(calls.map((c) => c.method), contains('getGeometry'));
      expect(jsonDecode(prefs.getString(windowGeometryKey(null))!), geometry);
    });

    test('turned off, nothing is stored and what was is forgotten', () async {
      SharedPreferences.setMockInitialValues({
        'flutter.${windowGeometryKey(null)}': jsonEncode(geometry),
      });
      final prefs = await SharedPreferences.getInstance();
      final c = container(prefs);
      await pumpEventQueue();

      await c
          .read(systemPrefsProvider.notifier)
          .update((p) => p.copyWith(rememberWindow: false));
      await pumpEventQueue();
      expect(prefs.getString(windowGeometryKey(null)), isNull);

      await runnerReports(geometry);
      await pumpEventQueue();
      expect(prefs.getString(windowGeometryKey(null)), isNull);

      calls.clear();
      await prefs.setString(windowGeometryKey(null), jsonEncode(geometry));
      await restoreWindowGeometry(prefs, null);
      expect(calls, isEmpty);
    });

    test('a broken entry is not handed to the runner', () async {
      SharedPreferences.setMockInitialValues({
        'flutter.${windowGeometryKey(null)}': '{"width": "wide"',
      });
      final prefs = await SharedPreferences.getInstance();
      await restoreWindowGeometry(prefs, null);
      expect(calls, isEmpty);
    });
  });
}
