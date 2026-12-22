// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../notifications/quiet_hours.dart';
import '../../phone/phone_layout.dart';
import '../widgets/settings_layout.dart';

/// Settings › Notifications › Quiet hours: a weekly span that switches to "Do not
/// disturb" by itself.
class QuietHoursSettings extends ConsumerWidget {
  const QuietHoursSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hours = ref.watch(quietHoursProvider);
    Future<void> update(QuietHours next) =>
        ref.read(quietHoursProvider.notifier).set(next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchTile(
          key: const Key('settings_quiet_hours'),
          value: hours.enabled,
          title: l10n.quietHours,
          subtitle: l10n.quietHoursSubtitle,
          details: l10n.quietHoursDetails,
          onChanged: (value) => update(hours.copyWith(enabled: value)),
        ),
        if (hours.enabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _Caption(l10n.quietHoursFrom),
                    _TimeDropdown(
                      key: const Key('quiet_hours_start'),
                      value: hours.start,
                      onChanged: (time) => update(hours.copyWith(start: time)),
                    ),
                    _Caption(l10n.quietHoursTo),
                    _TimeDropdown(
                      key: const Key('quiet_hours_end'),
                      value: hours.end,
                      onChanged: (time) => update(hours.copyWith(end: time)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final day in _weekOrder)
                      _DayToggle(
                        key: Key('quiet_hours_day_$day'),
                        label: _dayLabel(day),
                        on: hours.days.contains(day),
                        onTap: () => update(
                          hours.copyWith(
                            days: hours.days.contains(day)
                                ? ({...hours.days}..remove(day))
                                : {...hours.days, day},
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Monday first, as [DateTime.weekday] counts.
const _weekOrder = [1, 2, 3, 4, 5, 6, 7];

String _dayLabel(int day) => switch (day) {
  1 => l10n.weekdayShortMon,
  2 => l10n.weekdayShortTue,
  3 => l10n.weekdayShortWed,
  4 => l10n.weekdayShortThu,
  5 => l10n.weekdayShortFri,
  6 => l10n.weekdayShortSat,
  _ => l10n.weekdayShortSun,
};

class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.text.timestamp.copyWith(
      fontSize: context.text.sized(12),
      color: context.colors.textMuted,
    ),
  );
}

/// A time of day in half-hour steps. A time saved off the grid (by an older
/// or newer version) is kept as an extra entry rather than changed.
class _TimeDropdown extends StatelessWidget {
  const _TimeDropdown({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final Duration value;
  final ValueChanged<Duration> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final times = {
      for (var minutes = 0; minutes < 24 * 60; minutes += 30)
        Duration(minutes: minutes),
      value,
    }.toList()..sort();
    String label(Duration time) => formatClockTime(
      DateTime(2000, 1, 1, time.inHours, time.inMinutes % 60),
    );
    return SizedBox(
      width: 110,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<Duration>(
          isExpanded: true,
          isDense: !isPhoneLayout(context),
          dropdownColor: colors.floatingSurface,
          menuMaxHeight: 320,
          value: value,
          items: [
            for (final time in times)
              DropdownMenuItem(
                value: time,
                child: Text(
                  label(time),
                  style: context.text.messageBody.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
          ],
          onChanged: (time) {
            if (time != null) onChanged(time);
          },
        ),
      ),
    );
  }
}

class _DayToggle extends StatelessWidget {
  const _DayToggle({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final phone = isPhoneLayout(context);
    return Hoverable(
      onTap: onTap,
      builder: (context, hovered) {
        final fill = on
            ? colors.switchOn
            : hovered
            ? Color.alphaBlend(
                colors.textHeader.withValues(alpha: 0.08),
                colors.inputBackgroundAlt,
              )
            : colors.inputBackgroundAlt;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: phone ? kPhoneTouchTarget : 36,
          height: phone ? kPhoneTouchTarget : 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: context.text.buttonLabel.copyWith(
              fontSize: context.text.sized(12),
              fontWeight: FontWeight.w600,
              color: on
                  ? colors.textOnSwitchOn
                  : hovered
                  ? colors.textHeader
                  : colors.textPrimary,
            ),
          ),
        );
      },
    );
  }
}
