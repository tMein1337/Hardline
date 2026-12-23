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
import '../../voice/departed_member_check.dart';
import '../../voice/stale_membership_sweeper.dart';
import '../../voice/call_controller_provider.dart';
import '../../voice/push_to_talk_provider.dart';
import '../../voice/livekit_call_controller.dart';
import '../../voice/stale_ring_sweeper.dart';
import '../../voice/widgets/screen_source_picker.dart';
import '../../search/search_indexer.dart';
import '../../home/for_you.dart';
import '../../chat/viewer/open_copies.dart';
import '../../accounts/account_actions.dart';
import '../../accounts/account_settings_store.dart';
import '../../accounts/account_windows.dart';
import '../../settings/sync/settings_sync.dart';
import '../../phone/phone_layout.dart';
import '../../settings/sync/settings_sync_ui.dart';
import '../../voice/voice_prefs_controller.dart';
import '../chat_windows.dart';
import '../floating/first_start_tour.dart';

/// Asks about synced settings when nothing else is going on: not over the
/// first-start tour, and not over another dialog. The key that makes them
/// readable arrives while the one that verifies the session is still open.
class _SyncQuestion extends ConsumerStatefulWidget {
  const _SyncQuestion();

  @override
  ConsumerState<_SyncQuestion> createState() => _SyncQuestionState();
}

class _SyncQuestionState extends ConsumerState<_SyncQuestion> {
  /// The [SettingsSync.session] that was asked. Once is enough: `ask` can go
  /// and come back while the question is still open.
  int? _asked;

  LiveKitCallController? _call;
  bool _inCall = false;

  void _follow(LiveKitCallController call) {
    if (_call == call) return;
    _call?.removeListener(_callChanged);
    _call = call..addListener(_callChanged);
    _inCall = call.isInCall;
  }

  void _callChanged() {
    final inCall = _call?.isInCall ?? false;
    if (!mounted || inCall == _inCall) return;
    setState(() => _inCall = inCall);
    // It may have been said while nobody was here.
    if (inCall && ref.read(settingsSyncProvider.notifier).takeVoiceUnseen()) {
      sayThatPushToTalkChanged(context, ref.read(voicePrefsProvider));
    }
  }

  @override
  void dispose() {
    _call?.removeListener(_callChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ask = ref.watch(settingsSyncProvider.select((s) => s.ask));
    _follow(ref.watch(callControllerProvider));
    final free =
        // It would hide the way to mute.
        !_inCall &&
        // Signing out, or another account is on its way.
        !ref.watch(accountActionsProvider.select((s) => s.busy)) &&
        // On a phone the tour is not on screen, not even one that has begun.
        (ref.watch(tourProvider) == null || isPhoneLayout(context)) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final session = ref.read(settingsSyncProvider.notifier).session;
    // It ends without anybody here having done something.
    ref.listen(settingsSyncProvider, (before, now) {
      if (now.voiceChanges > (before?.voiceChanges ?? now.voiceChanges)) {
        sayThatPushToTalkChanged(context, ref.read(voicePrefsProvider));
      }
      if (!now.stopped || (before?.stopped ?? false)) return;
      // What was answered before does not count any more.
      _asked = null;
      if (!now.ask) sayThatSyncStopped(context, now);
    });
    if (ask && free && _asked != session) {
      _asked = session;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ref.read(accountActionsProvider).busy) {
          // Asked once that is done, if there is still something to ask.
          _asked = null;
          return;
        }
        unawaited(askAboutSyncedSettings(context, ref));
      });
    }
    return const SizedBox.shrink();
  }
}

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
    ref.watch(departedMemberCheckProvider);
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
    // Keeps the settings the same on this account's computers.
    ref.watch(settingsSyncOnResumeProvider);
    ref.listen(settingsSyncProvider, (_, _) {});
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
    return const _SyncQuestion();
  }
}
