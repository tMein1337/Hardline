// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/storage/cross_process_prefs.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Behaves as `shared_preferences` does on Windows and Linux: reads the file
/// once, then writes its own copy back whole on every change.
class _WholeFileStore extends SharedPreferencesStorePlatform {
  _WholeFileStore(this.file);

  final File file;
  Map<String, Object>? _cache;

  Map<String, Object> _read() => _cache ??= file.existsSync()
      ? (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object>()
      : <String, Object>{};

  Future<bool> _write() async {
    await file.writeAsString(jsonEncode(_cache));
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    _read()[key] = value;
    return _write();
  }

  @override
  Future<bool> remove(String key) {
    _read().remove(key);
    return _write();
  }

  @override
  Future<bool> clear() {
    _read().clear();
    return _write();
  }

  @override
  Future<Map<String, Object>> getAll() async => Map.of(_read());
}

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hardline_prefs_');
    file = File(p.join(dir.path, 'shared_preferences.json'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, Object?> onDisk() =>
      jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

  CrossProcessPrefsStore window() => CrossProcessPrefsStore(
    fresh: () => _WholeFileStore(file),
    lockPath: () async => p.join(dir.path, 'shared_preferences.lock'),
  );

  // The failure this store exists for, so the test below means something.
  test('two plain stores undo each other', () async {
    final first = _WholeFileStore(file);
    final second = _WholeFileStore(file);
    await first.getAll();
    await second.getAll();

    await first.setValue('String', 'flutter.a', 'one');
    await second.setValue('String', 'flutter.b', 'two');

    expect(onDisk(), {'flutter.b': 'two'});
  });

  test('two windows each change only their own key', () async {
    final first = window();
    final second = window();
    await first.getAll();
    await second.getAll();

    await first.setValue('String', 'flutter.a', 'one');
    await second.setValue('String', 'flutter.b', 'two');
    await first.remove('flutter.a');
    await first.setValue('Bool', 'flutter.c', true);

    expect(onDisk(), {'flutter.b': 'two', 'flutter.c': true});
    expect(await second.getAll(), {'flutter.b': 'two', 'flutter.c': true});
  });

  test('writes started together all arrive', () async {
    final first = window();
    final second = window();
    await Future.wait([
      for (var i = 0; i < 20; i++)
        (i.isEven ? first : second).setValue('Int', 'flutter.k$i', i),
    ]);

    expect(onDisk(), {for (var i = 0; i < 20; i++) 'flutter.k$i': i});
  });

  test('a failed write does not stop the ones after it', () async {
    final store = window();
    file.writeAsStringSync('{not json');
    await expectLater(
      store.setValue('String', 'flutter.a', 'one'),
      throwsA(isA<FormatException>()),
    );
    file.deleteSync();
    await store.setValue('String', 'flutter.b', 'two');
    expect(onDisk(), {'flutter.b': 'two'});
  });
}
