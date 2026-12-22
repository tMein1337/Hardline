// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../../notifications/quiet_hours.dart';
import '../../phone/phone_layout.dart';
import '../widgets/settings_layout.dart';
import '../widgets/settings_menu_button.dart';

/// Settings › Notifications › Quiet hours: a weekly span that switches to "Do not
/// disturb" by itself.
class QuietHoursSettings extends ConsumerWidget {
  const QuietHoursSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hours = ref.watch(quietHoursProvider);
    // From the hours as they are now, not as last built: one click can both
    // take over a typed time and change something else.
    Future<void> update(QuietHours Function(QuietHours) change) => ref
        .read(quietHoursProvider.notifier)
        .set(change(ref.read(quietHoursProvider)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSwitchTile(
          key: const Key('settings_quiet_hours'),
          value: hours.enabled,
          title: l10n.quietHours,
          subtitle: l10n.quietHoursSubtitle,
          details: l10n.quietHoursDetails,
          onChanged: (value) => update((h) => h.copyWith(enabled: value)),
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
                    _TimeField(
                      key: const Key('quiet_hours_start'),
                      value: hours.start,
                      onChanged: (time) =>
                          update((h) => h.copyWith(start: time)),
                    ),
                    _Caption(l10n.quietHoursTo),
                    _TimeField(
                      key: const Key('quiet_hours_end'),
                      value: hours.end,
                      onChanged: (time) => update((h) => h.copyWith(end: time)),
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
                          (h) => h.copyWith(
                            days: h.days.contains(day)
                                ? ({...h.days}..remove(day))
                                : {...h.days, day},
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

String _timeLabel(Duration time) =>
    formatClockTime(DateTime(2000, 1, 1, time.inHours, time.inMinutes % 60));

/// A time of day: typed to the minute, or picked in half-hour steps from the
/// menu behind the arrow.
///
/// Typing takes effect with Enter or on leaving the field; what does not read
/// as a time, or Escape, puts the old one back.
class _TimeField extends StatefulWidget {
  const _TimeField({super.key, required this.value, required this.onChanged});

  final Duration value;
  final ValueChanged<Duration> onChanged;

  @override
  State<_TimeField> createState() => _TimeFieldState();
}

class _TimeFieldState extends State<_TimeField> {
  late final _text = TextEditingController(text: _timeLabel(widget.value));
  late final _focus = FocusNode()..addListener(_focusChanged);
  bool _hovered = false;

  /// Something was typed that is neither saved nor taken back yet.
  bool _dirty = false;

  /// Where a finger went down beside the field.
  Offset? _outside;

  /// The focus left the whole page, for another program or another window of
  /// Hardline. Not the end of typing: "1" on the way to "15:30" is not a time
  /// to save. It is kept until the focus is back.
  bool _away = false;
  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusMoved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void didUpdateWidget(_TimeField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && !_away) _reset();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusMoved);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _reset() {
    _dirty = false;
    _text.text = _timeLabel(widget.value);
  }

  void _focusChanged() {
    setState(() {});
    if (_focus.hasFocus) {
      if (_away) {
        _away = false;
        return;
      }
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
      return;
    }
    // A page being closed loses the focus as well, but nobody comes back to
    // finish: that is leaving the field.
    final closing = !(_route?.isActive ?? true);
    _away = _dirty && !closing && !_pageHasFocus;
    if (!_away) _commit();
  }

  bool get _pageHasFocus => _focus.enclosingScope?.hasFocus ?? false;

  /// Back on the page, but at something else on it.
  void _focusMoved() {
    if (!_away || _focus.hasFocus || !_pageHasFocus) return;
    _away = false;
    _commit();
  }

  /// Saves what was typed, and returns the time that now holds.
  Duration _commit() {
    final typed = _dirty
        ? parseClockTime(_text.text, current: widget.value)
        : null;
    if (typed == null || typed == widget.value) {
      _reset();
      return widget.value;
    }
    _dirty = false;
    _text.text = _timeLabel(typed);
    widget.onChanged(typed);
    return typed;
  }

  void _cancel() {
    _reset();
    _leave();
  }

  /// Hands the focus to the page around the field. A plain unfocus gives it to
  /// the route, outside the page's shortcuts, and Escape would no longer close
  /// the settings.
  void _leave() {
    final page = _focus.ancestors
        .takeWhile((node) => node is! FocusScopeNode)
        .where((node) => node.canRequestFocus)
        .firstOrNull;
    if (page == null) {
      _focus.unfocus();
    } else {
      page.requestFocus();
    }
  }

  void _openMenu() {
    // Before the menu takes the focus, so that nothing typed is left over to
    // be saved after the pick.
    final value = _commit();
    showSettingsMenu<Duration>(
      context,
      values: {
        for (var minutes = 0; minutes < 24 * 60; minutes += 30)
          Duration(minutes: minutes),
        // A time off the grid is an entry of its own.
        value,
      }.toList()..sort(),
      selected: value,
      labelOf: _timeLabel,
      onChanged: widget.onChanged,
      // Room for the padding, the tick and the longest time, "10:00 PM".
      width: 48 + context.text.sized(80),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final phone = isPhoneLayout(context);
    final focused = _focus.hasFocus;
    final arrow = phone ? kPhoneTouchTarget : 34.0;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: 12 + context.text.sized(76) + arrow,
        height: phone ? kPhoneTouchTarget : 30,
        // The look of the settings' neutral buttons, see
        // FloatingSettingsTheme.
        decoration: BoxDecoration(
          color: colors.textHeader.withValues(
            alpha: _hovered || focused ? 0.14 : 0.08,
          ),
          borderRadius: BorderRadius.circular(9),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: focused ? colors.inputBorderFocused : Colors.transparent,
          ),
        ),
        child: Row(
          // The field takes clicks over the whole height, not just its line.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): _cancel,
                },
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  onChanged: (_) => _dirty = true,
                  // A click beside the field ends the typing. A finger may be
                  // scrolling: that shows only once it is lifted.
                  onTapOutside: (event) {
                    if (event.kind == PointerDeviceKind.touch) {
                      _outside = event.position;
                    } else {
                      _leave();
                    }
                  },
                  onTapUpOutside: (event) {
                    final down = _outside;
                    _outside = null;
                    if (down != null &&
                        (event.position - down).distance < kTouchSlop) {
                      _leave();
                    }
                  },
                  onEditingComplete: _leave,
                  // Fills the box and centres the text; still one line.
                  expands: true,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.center,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [
                    FilteringTextInputFormatter.singleLineFormatter,
                  ],
                  // A phone's keys for a time have no letters for "pm".
                  keyboardType: use24HourClock
                      ? TextInputType.datetime
                      : TextInputType.text,
                  style: context.text.buttonLabel.copyWith(
                    fontSize: context.text.sized(12.5),
                    fontWeight: FontWeight.w600,
                    color: colors.textHeader,
                  ),
                  decoration: const InputDecoration(
                    isDense: true,
                    filled: false,
                    contentPadding: EdgeInsets.only(left: 12),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
            Hoverable(
              focusable: true,
              onTap: _openMenu,
              builder: (context, hovered) => Semantics(
                button: true,
                child: SizedBox(
                  width: arrow,
                  height: double.infinity,
                  child: Icon(
                    Icons.expand_more,
                    size: 16,
                    color: hovered ? colors.textHeader : colors.textMuted,
                  ),
                ),
              ),
            ),
          ],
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
