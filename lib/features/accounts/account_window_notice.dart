// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platform/browser.dart'
    if (dart.library.js_interop) '../../core/platform/browser_web.dart';
import '../../core/platform/browser_push.dart'
    if (dart.library.js_interop) '../../core/platform/browser_push_web.dart';
import '../../core/providers/injected_providers.dart';
import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../../theme/theme_controller.dart';
import '../phone/browser_safe_area.dart';
import '../settings/system/system_prefs.dart';
import 'account_windows.dart';
import 'browser_session.dart';

/// Runs a window that only says why it has no account to show, and closes.
///
/// For a launch that finds the account it was meant to open already open in
/// another window, or finds every account open elsewhere. Opening it anyway
/// would put one database under two processes; see `account_lock.dart`.
void runAccountWindowNotice({
  required SharedPreferences prefs,
  required String Function() title,
  required String Function() message,
}) {
  // In a browser: this page opens no account, which the session worker
  // should know rather than wait for it to.
  if (kIsWeb) pageHasNoAccount();
  browserPush()?.takesNoClicks();
  runApp(
    ProviderScope(
      overrides: [prefsProvider.overrideWithValue(prefs)],
      child: _NoticeApp(title: title, message: message),
    ),
  );
}

class _NoticeApp extends ConsumerWidget {
  const _NoticeApp({required this.title, required this.message});

  // Functions, because the texts are only translated once `L10nScope` is up.
  final String Function() title;
  final String Function() message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Hardline',
      debugShowCheckedModeBanner: false,
      theme: ref.watch(themeDataProvider),
      locale: ref.watch(appLocaleProvider),
      supportedLocales: kSupportedLocales,
      localizationsDelegates: kLocalizationsDelegates,
      builder: (context, child) =>
          L10nScope(child: kIsWeb ? BrowserSafeArea(child: child!) : child),
      home: Builder(
        builder: (_) => AccountWindowNotice(title: title(), message: message()),
      ),
    );
  }
}

/// The notice itself, separate from its app so a test can pump it.
class AccountWindowNotice extends StatelessWidget {
  const AccountWindowNotice({
    super.key,
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.timelineBackground,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.filter_none, color: colors.textMuted, size: 40),
                const SizedBox(height: 16),
                Text(title, style: context.text.title),
                const SizedBox(height: 8),
                Text(message, style: context.text.subtitle),
                const SizedBox(height: 24),
                // A tab cannot close itself; what it can do is start again,
                // once the other tab is closed or the page is fixed.
                FilledButton(
                  key: const Key('account_window_notice_close'),
                  onPressed: kIsWeb ? reloadPage : closeAccountWindow,
                  child: Text(kIsWeb ? l10n.tryAgain : l10n.close),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
