// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/accounts/account_lock.dart';
import 'package:path/path.dart' as p;

/// The Dart SDK that came with the Flutter running this test, for a second
/// process. Null when the test runner does not say where Flutter is.
String? _dartExecutable() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return null;
  final dart = p.join(
    root,
    'bin',
    'cache',
    'dart-sdk',
    'bin',
    Platform.isWindows ? 'dart.exe' : 'dart',
  );
  return File(dart).existsSync() ? dart : null;
}

/// Another process holding [lockPath] the way a second Hardline window does,
/// until its stdin closes.
Future<Process> _holdInAnotherProcess(Directory dir, String lockPath) async {
  final script = File(p.join(dir.path, 'hold.dart'))
    ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> args) async {
  final handle = await File(args.single).open(mode: FileMode.append);
  await handle.lock(FileLock.exclusive);
  stdout.writeln('locked');
  await stdin.drain<void>();
}
''');
  final process = await Process.start(_dartExecutable()!, [
    script.path,
    lockPath,
  ]);
  final ready = Completer<void>();
  process.stdout.transform(utf8.decoder).listen((line) {
    if (line.contains('locked') && !ready.isCompleted) ready.complete();
  });
  process.stderr.transform(utf8.decoder).listen(stderr.write);
  await ready.future.timeout(const Duration(seconds: 60));
  return process;
}

/// Whether another process can take [lockPath] right now.
Future<bool> _freeForAnotherProcess(Directory dir, String lockPath) async {
  final script = File(p.join(dir.path, 'probe.dart'))
    ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> args) async {
  final handle = await File(args.single).open(mode: FileMode.append);
  try {
    await handle.lock(FileLock.exclusive);
    stdout.write('free');
  } on FileSystemException {
    stdout.write('taken');
  }
}
''');
  final result = await Process.run(_dartExecutable()!, [script.path, lockPath]);
  return (result.stdout as String).contains('free');
}

void main() {
  late Directory dir;
  late AccountLocks locks;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hardline_lock_');
    locks = AccountLocks((key) async => p.join(dir.path, '$key.lock'));
  });

  tearDown(() async {
    for (final key in ['a', 'b', 'c']) {
      await locks.release(key);
    }
    dir.deleteSync(recursive: true);
  });

  test(
    'a lock this process holds can be taken again and released once',
    () async {
      expect(await locks.tryAcquire('a'), isTrue);
      expect(locks.holds('a'), isTrue);
      expect(await locks.tryAcquire('a'), isTrue);
      // Open here, not elsewhere.
      expect(await locks.isOpenElsewhere('a'), isFalse);
      expect(locks.holds('a'), isTrue);

      await locks.release('a');
      expect(locks.holds('a'), isFalse);
      await locks.release('a');
    },
  );

  test('asking whether an account is open elsewhere leaves it free', () async {
    expect(await locks.isOpenElsewhere('b'), isFalse);
    expect(locks.holds('b'), isFalse);
    expect(await locks.tryAcquire('b'), isTrue);
  });

  test(
    'an account another process has open cannot be opened here',
    () async {
      final lockPath = p.join(dir.path, 'a.lock');
      final other = await _holdInAnotherProcess(dir, lockPath);
      addTearDown(other.kill);

      expect(await locks.isOpenElsewhere('a'), isTrue);
      expect(await locks.tryAcquire('a'), isFalse);
      expect(locks.holds('a'), isFalse);
      await expectLater(
        locks.acquire('a'),
        throwsA(isA<AccountInUseElsewhere>()),
      );

      // The other window closes: the account is free again, with no clean-up.
      await other.stdin.close();
      await other.exitCode;
      expect(await locks.tryAcquire('a'), isTrue);
    },
    skip: _dartExecutable() == null
        ? 'needs FLUTTER_ROOT to start a second process'
        : false,
  );
  test('taking several locks returns only the ones it took', () async {
    expect(await locks.tryAcquire('a'), isTrue);

    final taken = await locks.tryAcquireAll(['a', 'b', 'c']);
    expect(taken, ['b', 'c']);
    expect(locks.holds('b') && locks.holds('c'), isTrue);

    // Giving them back leaves the lock this process had before.
    await locks.releaseAll(taken!);
    expect(locks.holds('a'), isTrue);
    expect(locks.holds('b') || locks.holds('c'), isFalse);
  });

  test(
    'taking several locks takes none when another process has one',
    () async {
      final other = await _holdInAnotherProcess(
        dir,
        p.join(dir.path, 'c.lock'),
      );
      addTearDown(other.kill);

      expect(await locks.tryAcquireAll(['a', 'b', 'c']), isNull);
      expect(locks.holds('a') || locks.holds('b'), isFalse);

      await other.stdin.close();
      await other.exitCode;
      expect(await locks.tryAcquireAll(['a', 'b', 'c']), ['a', 'b', 'c']);
    },
    skip: _dartExecutable() == null
        ? 'needs FLUTTER_ROOT to start a second process'
        : false,
  );

  test(
    'probing for another window while taking the lock keeps it taken',
    () async {
      // The account settings poll while an account switch takes the lock.
      final results = await Future.wait([
        locks.isOpenElsewhere('a'),
        locks.tryAcquire('a'),
        locks.isOpenElsewhere('a'),
      ]);
      expect(results, [false, true, false]);
      expect(locks.holds('a'), isTrue);
      expect(
        await _freeForAnotherProcess(dir, p.join(dir.path, 'a.lock')),
        isFalse,
      );
    },
    skip: _dartExecutable() == null
        ? 'needs FLUTTER_ROOT to start a second process'
        : false,
  );
}
