// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../activity/activity_prefs_controller.dart';
import '../../activity/activity_prefs_state.dart';
import '../../activity/message_activity_log.dart';
import '../../activity/widgets/following_manager.dart';
import '../widgets/settings_layout.dart';
import '../../../l10n/l10n.dart';

/// What the Home screen's activity summary watches, and how far back it looks.
class ActivityPane extends ConsumerWidget {
  const ActivityPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(activityPrefsProvider);
    final controller = ref.read(activityPrefsProvider.notifier);
    if (context.shapes.floating) {
      return _floating(context, prefs, controller);
    }

    return SettingsPane(
      title: l10n.activity,
      description: l10n.summaryHomeScreenShowing,
      children: [
        SettingsLabel(l10n.whatShow),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            children: [
              SettingsSwitchTile(
                value: prefs.showVoice,
                title: l10n.peopleVoiceChannels,
                hint: l10n.whoCallRightNow,
                onChanged: controller.setShowVoice,
              ),
              SettingsSwitchTile(
                value: prefs.showActive,
                title: l10n.peopleTypingRecentlyActive,
                hint: l10n.showsLiveTypingBadge,
                onChanged: controller.setShowActive,
              ),
              SettingsSwitchTile(
                value: prefs.showMessages,
                title: l10n.recentMessages,
                hint: l10n.messagesThemselvesNewestFirst,
                onChanged: controller.setShowMessages,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SettingsLabel(l10n.howFarBackRecent),
        SettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsChoice<Duration>(
                values: kRecentWindowChoices,
                selected: _nearestChoice(prefs.recentWindow),
                labelOf: _labelOf,
                onChanged: controller.setRecentWindow,
              ),
              const SizedBox(height: 10),
              Text(
                l10n.appliesBothRecentlyActive,
                style: context.text.timestamp,
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SettingsLabel(l10n.history),
        const _HistoryCard(),
        const SizedBox(height: 24),
        SettingsLabel(l10n.followingFollowingCount(prefs.following.length)),
        const SettingsCard(child: FollowingManager(showHeader: false)),
      ],
    );
  }

  /// The design's Activity page: what to show and how far back, the people
  /// followed, history; a preview of Home › Activity on the right.
  Widget _floating(
    BuildContext context,
    ActivityPrefsState prefs,
    ActivityPrefsController controller,
  ) {
    final note = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.6,
    );
    return SettingsPane(
      title: l10n.activity,
      description: l10n.summaryHomeWherePeople,
      aside: _ActivityPreview(
        prefs: prefs,
        window: _labelOf(prefs.recentWindow),
      ),
      children: [
        SettingsLabel(l10n.whatShow),
        SettingsToggleRow(
          value: prefs.showVoice,
          title: l10n.peopleVoiceChannels,
          hint: l10n.whoCallRightNowAny,
          onChanged: controller.setShowVoice,
        ),
        SettingsToggleRow(
          value: prefs.showActive,
          title: l10n.peopleTypingRecentlyActive,
          onChanged: controller.setShowActive,
        ),
        SettingsToggleRow(
          value: prefs.showMessages,
          title: l10n.recentMessages,
          inline: l10n.newestFirst,
          onChanged: controller.setShowMessages,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            SizedBox(
              width: 170,
              child: Text(
                l10n.howFarBack,
                style: context.text.messageBody.copyWith(
                  color: context.colors.textHeader,
                ),
              ),
            ),
            Expanded(
              child: SettingsChoice<Duration>(
                key: const Key('activity_window'),
                values: kRecentWindowChoices,
                selected: _nearestChoice(prefs.recentWindow),
                labelOf: _labelOf,
                onChanged: controller.setRecentWindow,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 170, top: 6),
          child: Text(l10n.onlyChangesWhatShown, style: note),
        ),
        const SizedBox(height: 22),
        SettingsLabel(l10n.followingFollowingCount(prefs.following.length)),
        const FollowingManager(showHeader: false),
        const SizedBox(height: 4),
        Text(l10n.followingNoteYourselfNobody, style: note),
        const SizedBox(height: 22),
        SettingsLabel(l10n.history),
        const _HistoryCard(),
      ],
    );
  }

  /// A stored window that is not one of the offered steps — hand-edited, or
  /// left over from a build with different choices — still has to select
  /// something, or the row would render with nothing highlighted.
  static Duration _nearestChoice(Duration window) {
    var best = kRecentWindowChoices.first;
    for (final choice in kRecentWindowChoices) {
      final delta = (choice - window).abs();
      if (delta < (best - window).abs()) best = choice;
    }
    return best;
  }

  static String _labelOf(Duration window) =>
      window.inMinutes < 60 ? '${window.inMinutes} min' : '${window.inHours} h';
}

/// The opt-in start-up fetch, and the button that runs it now.
///
/// Both live in one card because they are the same operation: the switch says
/// "do this every launch", the button says "do it once".
class _HistoryCard extends ConsumerWidget {
  const _HistoryCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(activityPrefsProvider);
    final backfill = ref.watch(
      messageActivityLogProvider.select((state) => state.backfill),
    );

    Future<void> toggle(bool value) async {
      await ref.read(activityPrefsProvider.notifier).setBackfillOnLaunch(value);
      if (value) {
        await ref.read(messageActivityLogProvider.notifier).backfillNow();
      }
    }

    if (context.shapes.floating) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsToggleRow(
            key: const Key('activity_backfill_on_launch'),
            value: prefs.backfillOnLaunch,
            title: l10n.fetchHistoryWhenApp,
            subtitle: l10n.mightDelayStartupTime,
            details: l10n.withoutSummaryOnlyKnows,
            onChanged: toggle,
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.fetchHistoryNow,
                      style: context.text.messageBody.copyWith(
                        color: context.colors.textHeader,
                      ),
                    ),
                    _StatusLine(backfill: backfill),
                  ],
                ),
              ),
              TextButton(
                key: const Key('activity_backfill_now'),
                onPressed: backfill.isRunning || !prefs.hasFollowing
                    ? null
                    : () => ref
                          .read(messageActivityLogProvider.notifier)
                          .backfillNow(),
                child: Text(l10n.fetchHistory),
              ),
            ],
          ),
        ],
      );
    }

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHint(
            message: l10n.withoutSummaryOnlyKnows,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: prefs.backfillOnLaunch,
              title: Text(
                l10n.fetchHistoryWhenApp,
                style: context.text.messageBody,
              ),
              onChanged: (value) async {
                await ref
                    .read(activityPrefsProvider.notifier)
                    .setBackfillOnLaunch(value);
                // Switching it on takes effect now rather than at next launch:
                // being told to wait for a restart is a poor answer to "why is
                // this list empty".
                if (value) {
                  await ref
                      .read(messageActivityLogProvider.notifier)
                      .backfillNow();
                }
              },
            ),
          ),
          const SettingsDivider(),
          Row(
            children: [
              Expanded(child: _StatusLine(backfill: backfill)),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: backfill.isRunning || !prefs.hasFollowing
                    ? null
                    : () => ref
                          .read(messageActivityLogProvider.notifier)
                          .backfillNow(),
                icon: const Icon(Icons.history, size: 18),
                label: Text(l10n.catchUpNow),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.backfill});

  final BackfillProgress backfill;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    final (text, color) = switch (backfill.phase) {
      BackfillPhase.idle => (l10n.notRunYetSession, colors.textMuted),
      BackfillPhase.running => (
        l10n.catchingUpDoneTotalRooms(backfill.done, backfill.total),
        colors.textMuted,
      ),
      BackfillPhase.done => (
        l10n.caughtUpRooms(backfill.total, backfill.fetched),
        colors.success,
      ),
      BackfillPhase.failed => (
        l10n.couldNotFinishError(backfill.error ?? l10n.unknownError2),
        colors.voiceError,
      ),
    };

    return Text(text, style: context.text.timestamp.copyWith(color: color));
  }
}

/// Home › Activity as these settings would show it, with example people.
class _ActivityPreview extends StatelessWidget {
  const _ActivityPreview({required this.prefs, required this.window});

  final ActivityPrefsState prefs;
  final String window;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final muted = text.timestamp.copyWith(color: colors.textMuted);

    Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Text(
        label.toUpperCase(),
        style: muted.copyWith(
          fontSize: text.sized(11),
          fontWeight: FontWeight.w600,
          letterSpacing: 0.66,
        ),
      ),
    );

    Widget row(
      Widget lead,
      String title,
      String sub,
      String when, {
      Color? whenColor,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          lead,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.messageBody.copyWith(color: colors.textHeader),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ),
          ),
          Text(when, style: muted.copyWith(color: whenColor)),
        ],
      ),
    );

    Widget avatar(String name) => Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: colors.avatarColorAwayFromAccent(name),
        shape: context.shapes.avatar(22),
      ),
      child: Text(
        name.substring(0, 1),
        style: text.timestamp.copyWith(
          fontSize: text.sized(10),
          fontWeight: FontWeight.w700,
          color: colors.textOnAccent,
        ),
      ),
    );

    final nothing =
        !prefs.showVoice && !prefs.showActive && !prefs.showMessages;
    return Column(
      key: const Key('activity_preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(l10n.homeActivity),
        SettingsAsideCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.activity,
                      style: text.messageBody.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textHeader,
                      ),
                    ),
                  ),
                  Text(l10n.lastWindow(window), style: muted),
                ],
              ),
              if (nothing)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(l10n.nothingShown, style: muted),
                ),
              if (prefs.showVoice) ...[
                heading(l10n.voice),
                row(
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      color: colors.success,
                      shape: BoxShape.circle,
                    ),
                  ),
                  'Jonas, Lena',
                  '#voice · Hardline Dev',
                  '24 min',
                ),
              ],
              if (prefs.showActive) ...[
                heading(l10n.recentlyActive),
                row(
                  avatar('Mara'),
                  'Mara',
                  l10n.typingDesign,
                  'now',
                  whenColor: colors.success,
                ),
                row(avatar('Jonas'), 'Jonas', '#windows-builds', '12 min'),
              ],
              if (prefs.showMessages) ...[
                heading(l10n.recentMessages),
                row(avatar('Lena'), l10n.lenaCallsTonight, '#general', '5 min'),
                row(
                  avatar('Jonas'),
                  l10n.jonasBuildingProfileVersion,
                  '#windows-builds',
                  '38 min',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(l10n.nothingHereSentAnywhere, style: muted.copyWith(height: 1.6)),
      ],
    );
  }
}
