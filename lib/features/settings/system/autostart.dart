// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../../l10n/l10n.dart';

/// The command-line switch that starts Hardline minimised. Autostart passes
/// it; the window runner reads it before the window is first shown.
const kStartMinimizedArg = '--minimized';

/// Starting Hardline when the user signs in to the computer, the way each
/// system expects it, without a plugin:
///
///  * Windows: a value under `HKCU\…\CurrentVersion\Run`, written with
///    `reg.exe`.
///  * Linux: `~/.config/autostart/hardline.desktop` (XDG autostart).
///  * macOS: a LaunchAgent in `~/Library/LaunchAgents`, which opens the app
///    hidden (`open -g -j`).
abstract final class Autostart {
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _valueName = 'Hardline';
  static const _agentLabel = 'org.hardline.autostart';

  static bool get supported =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static String get _home => Platform.environment['HOME'] ?? '';

  static File get _desktopFile {
    final config = Platform.environment['XDG_CONFIG_HOME'];
    final base = config == null || config.isEmpty
        ? p.join(_home, '.config')
        : config;
    return File(p.join(base, 'autostart', 'hardline.desktop'));
  }

  static File get _launchAgent => File(
    p.join(_home, l10n.libraryLabel, 'LaunchAgents', '$_agentLabel.plist'),
  );

  /// The program to start. In a Nix store path the version is part of the
  /// path and goes away with the next update, so there the command on
  /// `PATH` is used instead.
  @visibleForTesting
  static String launchCommand(String executable) =>
      executable.startsWith('/nix/store/') ? 'hardline' : executable;

  /// The `.app` bundle around [executable] on macOS.
  static String _appBundle(String executable) {
    var dir = p.dirname(executable);
    while (dir != p.dirname(dir) && !dir.endsWith('.app')) {
      dir = p.dirname(dir);
    }
    return dir.endsWith('.app') ? dir : executable;
  }

  static Future<bool> isEnabled() async {
    try {
      if (Platform.isWindows) {
        final result = await Process.run('reg', [
          'query',
          _runKey,
          '/v',
          _valueName,
        ]);
        return result.exitCode == 0;
      }
      if (Platform.isLinux) return _desktopFile.exists();
      if (Platform.isMacOS) return _launchAgent.exists();
    } catch (error) {
      debugPrint('[autostart] could not read: $error');
    }
    return false;
  }

  /// Turns it on or off. Throws when the system refused.
  static Future<void> setEnabled(bool on, {required bool minimized}) async {
    final exe = Platform.resolvedExecutable;
    if (Platform.isWindows) {
      final result = on
          ? await Process.run('reg', [
              'add',
              _runKey,
              '/v',
              _valueName,
              '/t',
              'REG_SZ',
              '/d',
              '"$exe"${minimized ? ' $kStartMinimizedArg' : ''}',
              '/f',
            ])
          : await Process.run('reg', [
              'delete',
              _runKey,
              '/v',
              _valueName,
              '/f',
            ]);
      if (result.exitCode != 0) throw Exception('${result.stderr}'.trim());
      return;
    }
    if (Platform.isLinux) {
      final file = _desktopFile;
      if (!on) {
        if (await file.exists()) await file.delete();
        return;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(
        desktopEntry(launchCommand(exe), minimized: minimized),
      );
      return;
    }
    if (Platform.isMacOS) {
      final file = _launchAgent;
      if (!on) {
        if (await file.exists()) await file.delete();
        return;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(
        launchAgent(_appBundle(exe), label: _agentLabel, minimized: minimized),
      );
    }
  }

  /// The XDG autostart entry.
  @visibleForTesting
  static String desktopEntry(String command, {required bool minimized}) {
    final quoted = command.contains(' ') ? '"$command"' : command;
    return '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=Hardline\n'
        'Exec=$quoted${minimized ? ' $kStartMinimizedArg' : ''}\n'
        'X-GNOME-Autostart-enabled=true\n'
        'NoDisplay=true\n';
  }

  /// The LaunchAgent: `open` the bundle at login, hidden when [minimized].
  @visibleForTesting
  static String launchAgent(
    String bundle, {
    required String label,
    required bool minimized,
  }) {
    String xml(String s) => s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    final args = [
      '/usr/bin/open',
      if (minimized) ...['-g', '-j'],
      bundle,
    ];
    return '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0"><dict>\n'
        '  <key>Label</key><string>${xml(label)}</string>\n'
        '  <key>ProgramArguments</key><array>\n'
        '${args.map((a) => '    <string>${xml(a)}</string>\n').join()}'
        '  </array>\n'
        '  <key>RunAtLoad</key><true/>\n'
        '</dict></plist>\n';
  }
}
