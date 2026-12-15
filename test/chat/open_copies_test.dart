// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/attachments/media_prefs.dart';
import 'package:hardline/features/chat/viewer/open_copies.dart';
import 'package:hardline/features/chat/viewer/viewer_items.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('hardline_open'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  File write(String name) =>
      File(p.join(dir.path, name))..writeAsStringSync('secret');

  test('a copy is tried only once it has had time to be opened', () async {
    var now = DateTime(2026, 12, 15, 22);
    final copies = OpenCopies(whileRunning: true, now: () => now);
    addTearDown(copies.dispose);
    final file = write('photo.jpg');

    copies.track(file.path);
    await copies.sweep();
    expect(file.existsSync(), isTrue);

    now = now.add(const Duration(minutes: 1));
    await copies.sweep();
    expect(file.existsSync(), isFalse);
    expect(copies.tracked, isEmpty);
  });

  test('nothing is tracked where open files cannot be told apart', () {
    final copies = OpenCopies(whileRunning: false);
    addTearDown(copies.dispose);
    copies.track(write('photo.jpg').path);
    expect(copies.tracked, isEmpty);
  });

  test('clearing empties the folder', () async {
    write('a.pdf');
    write('b.txt');
    await OpenCopies.clear(dir);
    expect(dir.listSync(), hasLength(2), reason: 'just written');
    await OpenCopies.clear(dir, spare: Duration.zero);
    expect(dir.listSync(), isEmpty);
    await OpenCopies.clear(Directory(p.join(dir.path, 'missing')));
  });

  test('a kept file is never overwritten', () async {
    expect(
      await freePath(dir.path, 'report.pdf'),
      p.join(dir.path, 'report.pdf'),
    );
    write('report.pdf');
    write('report (2).pdf');
    expect(
      await freePath(dir.path, 'report.pdf'),
      p.join(dir.path, 'report (3).pdf'),
    );
  });

  test('the folder setting round-trips and can be turned off', () {
    const on = MediaPrefs(keepOpenedIn: r'C:\Users\alice\Downloads\Hardline');
    expect(MediaPrefs.fromJson(on.toJson()), on);
    final off = on.copyWith(keepOpenedIn: () => null);
    expect(off.keepOpenedIn, isNull);
    expect(off.toJson().containsKey('keepOpenedIn'), isFalse);
    expect(on.copyWith(autoLoadMb: 5).keepOpenedIn, on.keepOpenedIn);
  });
}
