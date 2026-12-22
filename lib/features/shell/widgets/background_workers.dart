// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../activity/message_activity_log.dart';
import '../../hotkeys/hotkey_provider.dart';
import '../../hotkeys/share_hotkey.dart';
import '../../notifications/message_notifications.dart';
import '../../notifications/quiet_hours.dart';
import '../../notifications/timed_mute.dart';
import '../../overlay/overlay_provider.dart';
import '../../people/own_status.dart';
import '../../updates/update_controller.dart';
import '../../voice/stale_membership_sweeper.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/push_to_talk_provider.dart';
import '../../voice/stale_ring_sweeper.dart';
import '../../voice/voice_prefs_controller.dart';
import '../../voice/widgets/screen_source_picker.dart';
import '../../search/search_indexer.dart';
import '../../home/for_you.dart';
import '../../chat/viewer/open_copies.dart';
import '../../accounts/account_settings_store.dart';
import '../../accounts/account_windows.dart';
import '../../settings/sync/settings_sync.dart';
import '../../settings/sync/settings_sync_ui.dart';
import '../chat_windows.dart';
import '../floating/first_start_tour.dart';

/// Whether to ask about synced settings now: not over the first-start tour,
/// which often runs just then.
final _askAboutSyncProvider = Provider<bool>(
  (ref) =>
      ref.watch(settingsSyncProvider.select((s) => s.ask)) &&
      ref.watch(tourProvider) == null,
);

/// The work that has to happen whether or not anyone is looking at it.
///
/// Zero-sized, and sits in the shell so all of these are running from the
/// first sync rather than from whenever their screen is first opened.
///
/// Two different subscriptions, because they want different things:
///
///  * The **activity log** is `ref.listen` — it must be built and stay built,
///    but nothing here draws its contents, and watching it would rebuild this
///    widget on every message in every room.
///  * The **sweeps** are `ref.watch` — the whole point is to re-run them when
///    the clock or the sync moves, and rebuilding a `SizedBox.shrink()` is
///    free. Both sweepers throttle themselves.
///
/// The two sweeps clean up after opposite halves of a call that ended badly:
/// `stale_ring_sweeper.dart` clears the unread badge a dead ring left behind,
/// `stale_membership_sweeper.dart` withdraws a membership this device was
/// killed before it could withdraw itself.
///
/// The **overlay driver** is here for the same reason the sweeps are: the
/// overlay has to follow a call whether or not anybody has opened its
/// settings. The **hotkey driver** likewise — every global chord, the
/// overlay's two included, has to be bound before the pane that describes it
/// has ever been visited. **Desktop notifications** too: a message has to be
/// announced whether or not its room, or any room, is on screen. The
/// **update check** runs from here so a new release is noticed without anybody
/// opening Settings → Updates. The **push-to-talk watch** too: the key has to
/// open the microphone in a call joined before Settings was ever opened.
class BackgroundWorkers extends ConsumerWidget {
  const BackgroundWorkers({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(messageActivityLogProvider, (_, _) {});
    ref.watch(staleRingSweepProvider);
    ref.watch(staleMembershipSweepProvider);
    ref.watch(messageNotificationsProvider);
    // The overlay, the global shortcuts and the updater exist once per
    // computer, so they run in the main window only — not in one opened with
    // "Open in new window" (see `account_windows.dart`).
    if (!ref.watch(isAccountWindowProvider)) {
      ref.watch(overlayDriverProvider);
      ref.watch(hotkeyDriverProvider);
      ref.watch(updateDriverProvider);
    }
    // Push to talk belongs to the call, and each window has its own, so it
    // runs in every window. It watches nothing outside a call.
    ref.watch(pushToTalkBinderProvider);
    // Last time's chat windows, when Settings › System says so.
    ref.watch(chatWindowsReopenProvider);
    // Applies the saved status to the first sync, whatever the layout.
    ref.watch(ownStatusProvider);
    // Ends rooms muted for a while, and switches "Do not disturb" on and off
    // on the quiet-hours schedule.
    ref.watch(timedMuteDriverProvider);
    ref.watch(quietHoursDriverProvider);
    // The search index collects while no search is open.
    ref.listen(searchIndexerProvider, (_, _) {});
    // Home's "For you" notes replies, mentions and reactions as they arrive.
    ref.listen(forYouProvider, (_, _) {});
    // Deletes decrypted copies handed to other programs once they are free.
    ref.watch(openCopiesProvider);
    // Puts back settings an account kept, encrypted, when it signed out.
    ref.watch(keptSettingsRestorerProvider);
    // Keeps the settings the same on this account's computers, and asks once
    // when it finds some that this computer does not use.
    ref.watch(settingsSyncOnResumeProvider);
    ref.listen(_askAboutSyncProvider, (_, ask) {
      if (ask) unawaited(askAboutSyncedSettings(context, ref));
    });
    // The share hotkey could not tell what to share: ask here.
    ref.listen(sharePickerRequestsProvider, (_, _) async {
      final source = await ScreenSourcePicker.show(context);
      if (source == null) return;
      await ref
          .read(callControllerProvider)
          .startScreenShare(
            source.id,
            withSystemAudio: ref.read(voicePrefsProvider).shareSystemAudio,
            name: source.name,
          );
    });
    return const SizedBox.shrink();
  }
}
