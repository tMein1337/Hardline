// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bootstrap/app_router.dart';
import 'features/accounts/account_windows.dart';
import 'features/accounts/browser_session.dart';
import 'features/notifications/push_routes.dart';
import 'features/notifications/web_push.dart';
import 'features/phone/browser_safe_area.dart';
import 'features/settings/sync/settings_sync.dart';
import 'features/shell/chat_window_views.dart';
import 'features/shell/chat_windows.dart';
import 'features/shell/window_return.dart';
import 'features/settings/system/system_prefs.dart';
import 'features/settings/system/window_geometry.dart';
import 'l10n/l10n.dart';
import 'theme/theme_controller.dart';

/// The keys on the two `ProviderScope`s a launch can put at the root.
///
/// A locked installation calls `runApp` twice: once for the lock screen, then
/// again for the app itself once the passphrase has opened the store. The
/// second call does not start a fresh tree — Flutter reconciles the new root
/// against the old one, and two `ProviderScope`s of the same type and key are
/// "the same widget, updated". Riverpod then asserts, because the scopes carry
/// different numbers of overrides (the gate knows only the preferences; the app
/// also knows the client, the passphrase and whether encryption is available)
/// and overrides may be updated but never added or removed.
///
/// Distinct keys are what make the second `runApp` *replace* the first scope
/// rather than update it, disposing the gate's container and building the app's
/// from scratch. They must stay different; that is the whole job.
const kUnlockScopeKey = ValueKey<String>('hardline-unlock-scope');
const kAppScopeKey = ValueKey<String>('hardline-app-scope');

/// Root widget.
///
/// Watching [themeDataProvider] here is the whole customization story: a
/// settings screen mutates the theme controller, `MaterialApp` rebuilds, and
/// every widget below recolors through `context.colors` without being touched.
class HardlineApp extends ConsumerWidget {
  const HardlineApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One tray icon per computer: the main window's.
    if (!ref.watch(isAccountWindowProvider)) ref.watch(trayEffectsProvider);
    ref.watch(windowTitleEffectsProvider);
    ref.watch(windowGeometryEffectsProvider);
    ref.watch(windowReturnProvider);
    if (kIsWeb) {
      ref.watch(removedSettingsReloadProvider);
      ref.watch(browserSessionEffectsProvider);
    }
    ref.watch(pushAccountsProvider);
    ref.watch(webPushDriverProvider);
    // The chat windows draw beside the main window, under the same
    // ProviderScope (features/shell/chat_windows.dart).
    return ViewAnchor(
      view: const ChatWindowViews(),
      child: FollowWindowFocus(
        active: ref.watch(
          mainWindowStateProvider.select((main) => main.active),
        ),
        child: MaterialApp(
          title: 'Hardline',
          navigatorObservers: [ref.watch(pushRoutesProvider)],
          debugShowCheckedModeBanner: false,
          theme: ref.watch(themeDataProvider),
          locale: ref.watch(appLocaleProvider),
          supportedLocales: kSupportedLocales,
          localizationsDelegates: kLocalizationsDelegates,
          builder: (context, child) =>
              L10nScope(child: kIsWeb ? BrowserSafeArea(child: child!) : child),
          home: const AppRouter(),
        ),
      ),
    );
  }
}
