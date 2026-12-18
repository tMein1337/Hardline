// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/overlay/foreground_linux.dart';
import 'package:hardline/features/overlay/overlay_channel.dart';

void main() {
  group('executableForPid', () {
    late Directory proc;

    setUp(() => proc = Directory.systemTemp.createTempSync('hardline_proc'));
    tearDown(() => proc.deleteSync(recursive: true));

    void process(int pid, List<String> argv, {String? exe}) {
      final dir = Directory('${proc.path}/$pid')..createSync();
      File('${dir.path}/cmdline').writeAsBytesSync([
        for (final arg in argv) ...[...utf8.encode(arg), 0],
      ]);
      if (exe != null) Link('${dir.path}/exe').createSync(exe);
    }

    test('names a native program by its first argument', () {
      process(10, ['/usr/lib/jvm/bin/java', '-jar', 'game.jar']);
      expect(executableForPid(10, procRoot: proc.path), 'java');
    });

    test('names a Wine program by its Windows path, as Windows does', () {
      // Wine rewrites argv[0]; the executable would be wine64-preloader.
      process(11, [
        r'C:\Games\Some Game\Game.exe',
      ], exe: '/usr/bin/wine64-preloader');
      expect(executableForPid(11, procRoot: proc.path), 'game.exe');
    });

    test('uses the executable when the command line was rewritten', () {
      // setproctitle: one string, arguments and all, so the last slash is in
      // an argument.
      process(13, [
        '/opt/app/app --user-data-dir=/home/u/.config',
      ], exe: '/opt/app/app');
      expect(executableForPid(13, procRoot: proc.path), 'app');
    });

    test('falls back to the executable without a command line', () {
      process(12, const [], exe: '/opt/thing/Thing');
      expect(executableForPid(12, procRoot: proc.path), 'thing');
    });

    test('is empty for a process that is gone', () {
      expect(executableForPid(99, procRoot: proc.path), '');
      expect(executableForPid(0, procRoot: proc.path), '');
    });
    // Symlinks need Developer Mode or an administrator on Windows, and /proc
    // is a Linux thing anyway.
  }, skip: Platform.isLinux ? false : 'Linux only');

  test('basenameOfCommand splits on both slashes and lowercases', () {
    expect(basenameOfCommand('/usr/bin/Steam'), 'steam');
    expect(basenameOfCommand(r'Z:\x\y\Hl2.EXE'), 'hl2.exe');
    expect(basenameOfCommand('plain'), 'plain');
  });

  group('isWaylandSession', () {
    test('follows WAYLAND_DISPLAY without GDK_BACKEND', () {
      expect(isWaylandSession({'WAYLAND_DISPLAY': 'wayland-1'}), isTrue);
      expect(isWaylandSession({'DISPLAY': ':0'}), isFalse);
    });

    test('lets GDK_BACKEND decide, first entry first', () {
      expect(
        isWaylandSession({
          'WAYLAND_DISPLAY': 'wayland-1',
          'DISPLAY': ':0',
          'GDK_BACKEND': 'x11',
        }),
        isFalse,
      );
      expect(
        isWaylandSession({
          'WAYLAND_DISPLAY': 'wayland-1',
          'GDK_BACKEND': 'wayland,x11',
        }),
        isTrue,
      );
    });

    test('skips a backend whose display is not there', () {
      // An X11 session with GDK_BACKEND=wayland,x11 left in the environment:
      // GTK cannot open Wayland and falls through to X11.
      expect(
        isWaylandSession({'DISPLAY': ':0', 'GDK_BACKEND': 'wayland,x11'}),
        isFalse,
      );
      expect(
        isWaylandSession({'WAYLAND_DISPLAY': 'wayland-1', 'GDK_BACKEND': '*'}),
        isTrue,
      );
    });
  });

  group('NiriFocusWatcher', () {
    late NiriFocusWatcher watcher;
    late List<ForegroundApp> reported;
    final names = {100: 'steam', 200: 'xwayland-satellite', 300: 'kitty'};

    setUp(() {
      watcher = NiriFocusWatcher(
        socketPath: '/nonexistent',
        resolve: (pid) => names[pid] ?? '',
        ownPid: 42,
      );
      reported = [];
      watcher.changes.listen(reported.add);
    });
    tearDown(() => watcher.dispose());

    Map<String, Object?> window(
      int id, {
      int? pid,
      String? appId,
      String? title,
      bool focused = false,
    }) => {
      'id': id,
      'title': title,
      'app_id': appId,
      'pid': pid,
      'workspace_id': 1,
      'is_focused': focused,
      'is_floating': false,
      'is_urgent': false,
    };

    void send(Map<String, Object?> event) =>
        watcher.handleLine(jsonEncode(event));

    test('reads the focused window from the initial list', () async {
      watcher.handleLine('{"Ok":"Handled"}');
      send({
        'WindowsChanged': {
          'windows': [
            window(1, pid: 300, appId: 'kitty', title: 'shell'),
            window(2, pid: 100, appId: 'steam', title: 'Steam', focused: true),
          ],
        },
      });
      await pumpEventQueue();
      expect(watcher.current.executable, 'steam');
      expect(reported.single.title, 'Steam');
    });

    test('follows focus changes and new windows', () async {
      send({
        'WindowsChanged': {
          'windows': [
            window(1, pid: 300, appId: 'kitty', focused: true),
            window(2, pid: 100, appId: 'steam'),
          ],
        },
      });
      send({
        'WindowFocusChanged': {'id': 2},
      });
      send({
        'WindowOpenedOrChanged': {
          'window': window(3, pid: 300, appId: 'kitty', focused: true),
        },
      });
      await pumpEventQueue();
      expect(reported.map((app) => app.executable), [
        'kitty',
        'steam',
        'kitty',
      ]);
    });

    test('names an X11 window by its class, not by the bridge', () async {
      send({
        'WindowOpenedOrChanged': {
          'window': window(
            5,
            pid: 200,
            appId: 'Game.exe',
            title: 'Game',
            focused: true,
          ),
        },
      });
      await pumpEventQueue();
      expect(watcher.current.executable, 'game.exe');
    });

    test('says nothing when nothing is focused, and ignores noise', () async {
      send({
        'WindowFocusChanged': {'id': null},
      });
      watcher.handleLine('not json');
      send({
        'WorkspaceActivated': {'id': 1, 'focused': true},
      });
      await pumpEventQueue();
      expect(reported, isEmpty);
      expect(watcher.current, const ForegroundApp.none());
    });

    test("Hardline's own windows are not a program in front", () async {
      send({
        'WindowsChanged': {
          'windows': [window(1, pid: 100, appId: 'steam', focused: true)],
        },
      });
      send({
        'WindowOpenedOrChanged': {
          'window': window(9, pid: 42, appId: 'hardline', focused: true),
        },
      });
      await pumpEventQueue();
      expect(reported.map((app) => app.executable), ['steam']);
      expect(watcher.current, const ForegroundApp.none());
    });

    test('a closed window is forgotten', () async {
      send({
        'WindowsChanged': {
          'windows': [window(2, pid: 100, appId: 'steam', focused: true)],
        },
      });
      send({
        'WindowClosed': {'id': 2},
      });
      await pumpEventQueue();
      expect(watcher.current, const ForegroundApp.none());
    });
  });

  test('reads the macOS major version', () {
    expect(
      OverlayChannel.macOSMajorVersion('Version 14.6.1 (Build 23G93)'),
      14,
    );
    expect(OverlayChannel.macOSMajorVersion('Version 15.0 (Build 24A335)'), 15);
    expect(OverlayChannel.macOSMajorVersion('Linux 6.8.0'), isNull);
  });
}
