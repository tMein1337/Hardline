// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The folder in the temporary directory that decrypted copies for "Open with
/// default app" go to.
Future<Directory> openCopiesFolder() async =>
    Directory(p.join((await getTemporaryDirectory()).path, 'hardline-open'));

/// Decrypted copies handed to another program, and their removal.
///
/// They lie outside the account database, so nothing protects them, and they
/// should not outlive their use. Whether a program is done with a file is
/// something only Windows can tell: it refuses to delete a file a program
/// still holds open. So there a copy is tried every [interval], starting one
/// [interval] after it was opened (the program needs a moment to open it),
/// and goes as soon as the deletion goes through. A program that reads the
/// file and lets go of it at once (Notepad, Photos) loses it then, though
/// its window still shows what it read.
///
/// macOS and Linux delete open files without complaint, so there nothing is
/// tried while Hardline runs. Everywhere, the folder is emptied when Hardline
/// starts and when it quits.
class OpenCopies {
  OpenCopies({
    this.interval = const Duration(minutes: 1),
    bool? whileRunning,
    DateTime Function()? now,
  }) : _whileRunning = whileRunning ?? (!kIsWeb && Platform.isWindows),
       _now = now ?? DateTime.now;

  final Duration interval;
  final bool _whileRunning;
  final DateTime Function() _now;
  final Map<String, DateTime> _tracked = {};
  Timer? _timer;

  /// Copies still waiting to be deleted.
  @visibleForTesting
  Set<String> get tracked => _tracked.keys.toSet();

  /// [path] was just handed to another program.
  void track(String path) {
    if (!_whileRunning) return;
    _tracked[path] = _now();
    _timer ??= Timer.periodic(interval, (_) => unawaited(sweep()));
  }

  /// Deletes every tracked copy that is old enough and no longer open.
  Future<void> sweep() async {
    final now = _now();
    for (final MapEntry(key: path, value: since) in [..._tracked.entries]) {
      if (now.difference(since) < interval) continue;
      try {
        await File(path).delete();
        _tracked.remove(path);
      } on PathNotFoundException {
        _tracked.remove(path);
      } on FileSystemException {
        // Still open somewhere: next time.
      }
    }
    if (_tracked.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Deletes whatever [folder] holds that can be deleted, except what was
  /// written in the last [spare]: a second Hardline window ("Open in new
  /// window") may just have handed it to a program.
  static Future<void> clear(
    Directory folder, {
    Duration spare = const Duration(minutes: 1),
  }) async {
    if (!await folder.exists()) return;
    final cutoff = DateTime.now().subtract(spare);
    await for (final entry in folder.list()) {
      try {
        if ((await entry.stat()).modified.isAfter(cutoff)) continue;
        await entry.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint('Could not delete ${entry.path}: ${error.message}');
      }
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Kept alive by `BackgroundWorkers`: empties the folder now and when the
/// application quits, and deletes copies once they are free in between.
final openCopiesProvider = Provider<OpenCopies>((ref) {
  final copies = OpenCopies();
  Future<void> clearFolder() async {
    // The web build has no temporary folder and writes no copies there.
    if (kIsWeb) return;
    try {
      await OpenCopies.clear(await openCopiesFolder());
    } catch (error) {
      debugPrint('Could not empty the open-copies folder: $error');
    }
  }

  unawaited(clearFolder());
  final lifecycle = AppLifecycleListener(
    onExitRequested: () async {
      await clearFolder().timeout(const Duration(seconds: 2), onTimeout: () {});
      return AppExitResponse.exit;
    },
  );
  ref.onDispose(() {
    lifecycle.dispose();
    copies.dispose();
  });
  return copies;
});
