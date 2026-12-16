// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bootstrap/matrix_bootstrap.dart';
import '../../core/app_info.dart';
import 'account_entry.dart';
import 'account_registry.dart';
import 'active_client.dart';

/// The command-line argument that opens one account in a window of its own.
const kAccountArgument = '--account=';

/// The account a window was opened for, from the command line, or null for
/// an ordinary launch.
///
/// "Open in new window" starts Hardline again as a second **process** with
/// this argument, rather than a second Flutter engine inside this one. A
/// second engine would need every plugin (WebRTC, SQLite, notifications)
/// registered again by hand in each platform's runner, and Flutter's own
/// multi-window API is not on the stable channel. A second process needs none
/// of that, works the same on all three platforms, and a crash in one window
/// does not take the other down.
///
/// What the two processes share is only on disk: the account list and the
/// settings, through `cross_process_prefs.dart`, and nothing else, because
/// [AccountLocks] keeps each account's database to one window.
String? windowAccountFromArgs(List<String> args) {
  for (final arg in args) {
    if (arg.startsWith(kAccountArgument)) {
      final key = arg.substring(kAccountArgument.length).trim();
      return key.isEmpty ? null : key;
    }
  }
  return null;
}

/// The account this window was opened for with "Open in new window", or null
/// in the window Hardline opened on its own.
///
/// Overridden in `main()`. Anything that exists once per computer rather than
/// once per window — the overlay, global shortcuts, the updater, the tray icon
/// — stays with the main window and checks this to stay out of the others:
/// two windows registering the same shortcut would leave one of them silently
/// without it, and two updaters would race each other to the installer.
final windowAccountProvider = Provider<String?>((ref) => null);

/// Whether this is a window opened with "Open in new window".
final isAccountWindowProvider = Provider<bool>(
  (ref) => ref.watch(windowAccountProvider) != null,
);

/// The storage keys of the remembered accounts that another Hardline window
/// has open right now.
///
/// Asked of the account locks, which are the operating system's, so a window
/// that crashed stops counting the moment it is gone. Polled while something
/// is watching (the account settings): no event tells a process that another
/// one opened or closed.
final accountsOpenElsewhereProvider = StreamProvider.autoDispose<Set<String>>((
  ref,
) async* {
  final keys = [
    for (final entry in ref.watch(accountRegistryProvider).entries)
      entry.storageKey,
  ];
  while (true) {
    yield {
      for (final key in keys)
        if (await accountLocks.isOpenElsewhere(key)) key,
    };
    await Future<void>.delayed(const Duration(seconds: 2));
  }
});

const _windowsChannel = MethodChannel('hardline/windows');

/// Starts another Hardline window on [storageKey]'s account.
///
/// On macOS through LaunchServices, which is how a sandboxed app may start a
/// second instance of itself; elsewhere by running this executable again. The
/// environment is inherited, which on NixOS is what carries the wrapper's
/// library paths over to a binary started directly.
Future<void> openAccountInNewWindow(String storageKey) async {
  final args = ['$kAccountArgument$storageKey'];
  if (!kIsWeb && Platform.isMacOS) {
    await _windowsChannel.invokeMethod<void>('openNewInstance', args);
    return;
  }
  await Process.start(
    Platform.resolvedExecutable,
    args,
    mode: ProcessStartMode.detached,
  );
}

/// Ends this window's process.
///
/// Used when the account an "Open in new window" window was opened for is
/// signed out: the window has nothing left to show, and moving it onto
/// another account would put that one in two windows.
Future<void> closeAccountWindow() async {
  await SystemNavigator.pop();
  // Desktop embedders do not all honour `SystemNavigator.pop`.
  exit(0);
}

/// The title of the window showing [storageKey]'s account.
///
/// Just the app's name while only one account is remembered: there is then
/// only ever one window, and nothing to tell apart. With more than one, every
/// window names its account, the main window included, so that two windows
/// side by side, or two buttons on the taskbar, say which is which. The
/// account comes first because that is the part a taskbar button still shows
/// once it has cut the title short.
///
/// Two accounts can carry the same display name (one person on two
/// homeservers, say); those are named by their Matrix ID instead, which is
/// always different.
String windowTitleFor(AccountsState accounts, String storageKey) {
  final entry = accounts.byKey(storageKey);
  if (entry == null || accounts.entries.length < 2) return kAppName;
  final label = entry.label;
  final shared = accounts.entries.where((e) => e.label == label).length > 1;
  return '${shared ? entry.userId : label} - $kAppName';
}

/// Keeps the native window's title on [windowTitleFor], as the account and
/// its display name change. Watched by the app's root.
///
/// The title is set through the runner, not `MaterialApp.title`: Flutter's
/// desktop embedders do not pass that on to the window.
final windowTitleEffectsProvider = Provider<void>((ref) {
  if (kIsWeb) return;
  final title = windowTitleFor(
    ref.watch(accountRegistryProvider),
    ref.watch(activeClientProvider.select((active) => active.storageKey)),
  );
  _windowsChannel.invokeMethod<void>('setTitle', title).catchError((
    Object error,
  ) {
    debugPrint('[windows] title: $error');
  });
});
