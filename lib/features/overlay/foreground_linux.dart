// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'overlay_channel.dart';

/// Which program a Linux process is, in the form layouts are assigned to.
///
/// Lowercased basename, like the runner reports on Windows. Read from the
/// process's first argument rather than its executable, because that is where
/// the two systems agree on games: Wine (and so Proton) rewrites `argv[0]` to
/// the Windows path of the program it runs, so a game shows up as `game.exe`
/// here too and a layout made on Windows finds it. The executable itself would
/// be `wine64-preloader` for every one of them.
///
/// Empty when the process is gone or not readable.
///
/// The executable is used instead when the first argument has a space in it
/// and does not end in `.exe`: programs that rewrite their command line
/// (`setproctitle`, Chromium-style helpers) leave it as one string with the
/// arguments in it, where the last slash can fall inside an argument.
String executableForPid(int pid, {String procRoot = '/proc'}) {
  if (pid <= 0) return '';
  String? fromArgv;
  try {
    final raw = File('$procRoot/$pid/cmdline').readAsBytesSync();
    final end = raw.indexOf(0);
    final first = utf8
        .decode(end < 0 ? raw : raw.sublist(0, end), allowMalformed: true)
        .trim();
    final name = basenameOfCommand(first);
    if (name.isNotEmpty) {
      final rewritten = first.contains(RegExp(r'\s')) && !name.endsWith('.exe');
      if (!rewritten) return name;
      fromArgv = name;
    }
  } on FileSystemException {
    // Fall through to the executable.
  }
  try {
    final target = Link('$procRoot/$pid/exe').targetSync();
    return basenameOfCommand(target);
  } on FileSystemException {
    // Not readable (another user's process): the rewritten first argument
    // is still better than nothing.
    return fromArgv ?? '';
  }
}

/// The last path component of [command], split on both kinds of slash (a Wine
/// program's is a Windows path), lowercased.
@visibleForTesting
String basenameOfCommand(String command) {
  final trimmed = command.trim();
  final cut = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  return (cut < 0 ? trimmed : trimmed.substring(cut + 1)).toLowerCase();
}

/// Programs whose windows belong to somebody else: they host X11 programs on a
/// Wayland compositor, so their process says nothing about which program is in
/// front. niri reports the bridge's own process for every X11 window.
const _x11Bridges = {'xwayland-satellite', 'xwayland'};

/// Whether the session is Wayland, as GTK will decide it.
///
/// GTK takes the first backend in `GDK_BACKEND` it can open, and without one
/// prefers Wayland whenever `WAYLAND_DISPLAY` is set. "Can open" is judged by
/// the display variable each backend needs: `GDK_BACKEND=wayland,x11` in an
/// X11 session (common advice for Wayland compositors, left in a shared
/// environment file) falls through to X11, and so must this.
bool isWaylandSession([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final wayland = (env['WAYLAND_DISPLAY'] ?? '').isNotEmpty;
  final x11 = (env['DISPLAY'] ?? '').isNotEmpty;
  for (final entry in (env['GDK_BACKEND'] ?? '').split(',')) {
    switch (entry.trim()) {
      case 'wayland' when wayland:
        return true;
      case 'x11' when x11:
        return false;
      case '*':
        return wayland;
    }
  }
  return wayland;
}

/// The focused window, as niri reports it.
@immutable
class NiriWindow {
  const NiriWindow({
    required this.id,
    required this.title,
    required this.appId,
    required this.pid,
  });

  final int id;
  final String title;
  final String appId;
  final int pid;
}

/// Follows niri's event stream and reports the application in front.
///
/// Wayland has no common way for one program to ask which other one has the
/// keyboard, so this speaks to the compositor itself: niri's IPC socket, named
/// in `NIRI_SOCKET`. Other compositors are simply not watched, and every
/// application uses the default layout there.
class NiriFocusWatcher {
  NiriFocusWatcher({
    required this.socketPath,
    this.resolve = executableForPid,
    int? ownPid,
  }) : ownPid = ownPid ?? pid;

  /// Null outside niri.
  static NiriFocusWatcher? fromEnvironment() {
    final path = Platform.environment['NIRI_SOCKET'];
    if (path == null || path.isEmpty) return null;
    return NiriFocusWatcher(socketPath: path);
  }

  final String socketPath;

  /// Names the program a process is; see [executableForPid].
  final String Function(int pid) resolve;

  /// This process. Its own windows are not a game in front, as the other
  /// systems' runners agree: going back to Hardline's settings must not
  /// switch the HUD to the layout Hardline would get.
  final int ownPid;

  /// Resolved names by process. A window's title changes all the time (a
  /// browser's with every tab) and each change arrives as an event; its
  /// process does not, and reading `/proc` again for it would be waste.
  final Map<int, String> _names = {};

  final _controller = StreamController<ForegroundApp>.broadcast();
  final Map<int, NiriWindow> _windows = {};
  int? _focused;
  Socket? _socket;
  StreamSubscription<String>? _lines;
  bool _closed = false;

  /// Every change of the focused window. Not de-duplicated by application;
  /// the channel does that for every source alike.
  Stream<ForegroundApp> get changes => _controller.stream;

  /// The application in front right now, as far as the stream has told us.
  ForegroundApp get current {
    final window = _focused == null ? null : _windows[_focused];
    return window == null ? const ForegroundApp.none() : _appOf(window);
  }

  Future<void> start() async {
    if (_closed || _socket != null) return;
    try {
      final socket = await Socket.connect(
        InternetAddress(socketPath, type: InternetAddressType.unix),
        0,
      );
      if (_closed) {
        socket.destroy();
        return;
      }
      _socket = socket;
      socket.write('"EventStream"\n');
      await socket.flush();
      _lines = socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            handleLine,
            onError: (Object error) =>
                debugPrint('[overlay] niri event stream failed: $error'),
            cancelOnError: true,
          );
    } on SocketException catch (error) {
      debugPrint('[overlay] could not reach niri: ${error.message}');
    }
  }

  Future<void> dispose() async {
    _closed = true;
    await _lines?.cancel();
    _socket?.destroy();
    await _controller.close();
  }

  /// Takes one line of the event stream. Public for tests.
  @visibleForTesting
  void handleLine(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, Object?>) return;

    final before = current;
    if (decoded['WindowsChanged'] case {'windows': final List<Object?> list}) {
      _windows.clear();
      _names.clear();
      _focused = null;
      for (final entry in list) {
        final window = _windowOf(entry);
        if (window == null) continue;
        _windows[window.id] = window;
        if (entry case {'is_focused': true}) _focused = window.id;
      }
    } else if (decoded['WindowOpenedOrChanged'] case {
      'window': final Object? entry,
    }) {
      final window = _windowOf(entry);
      if (window == null) return;
      _windows[window.id] = window;
      // A newly focused window arrives here rather than as a focus change.
      if (entry case {'is_focused': true}) _focused = window.id;
    } else if (decoded['WindowClosed'] case {'id': final int id}) {
      final closed = _windows.remove(id);
      // A process id can be reused once the process is gone.
      if (closed != null &&
          !_windows.values.any((window) => window.pid == closed.pid)) {
        _names.remove(closed.pid);
      }
      if (_focused == id) _focused = null;
    } else if (decoded['WindowFocusChanged'] case {'id': final Object? id}) {
      _focused = id is int ? id : null;
    } else {
      return;
    }

    final now = current;
    // Nothing in front (a layer-shell surface has the keyboard, or the last
    // window closed) is not news worth a layout change.
    if (now.executable.isEmpty || now == before) return;
    if (!_controller.isClosed) _controller.add(now);
  }

  NiriWindow? _windowOf(Object? entry) {
    if (entry is! Map<String, Object?>) return null;
    final id = entry['id'];
    if (id is! int) return null;
    final title = entry['title'];
    final appId = entry['app_id'];
    final pid = entry['pid'];
    return NiriWindow(
      id: id,
      title: title is String ? title : '',
      appId: appId is String ? appId : '',
      pid: pid is int ? pid : 0,
    );
  }

  ForegroundApp _appOf(NiriWindow window) {
    if (window.pid == ownPid) return const ForegroundApp.none();
    var executable = window.pid > 0
        ? _names.putIfAbsent(window.pid, () => resolve(window.pid))
        : '';
    // An X11 program shows up as the bridge that hosts it. Its class, which
    // niri reports as the app id, names the program instead: for plain Wine
    // that is the `.exe` again, for a Proton game Steam's `steam_app_<id>`.
    // Not the name Windows reports for the same game, but a name, and one
    // that stays the same, so a layout can still be assigned to it.
    if (executable.isEmpty || _x11Bridges.contains(executable)) {
      executable = window.appId.toLowerCase();
    }
    return ForegroundApp(executable: executable, title: window.title);
  }
}
