// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import '../../phone/phone_layout.dart';
import '../../common/app_tooltip.dart';
import '../../common/measure_size.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/app_layout.dart';
import '../../shell/floating/shell_prefs.dart';
import '../../../theme/app_theme_state.dart';
import '../../../theme/color_derivation.dart';
import '../../../theme/color_slots.dart';
import '../../../theme/theme_context.dart';
import '../../../theme/theme_controller.dart';
import '../../../theme/theme_entry.dart';
import '../../../theme/theme_library.dart';
import '../../../theme/theme_shape.dart';
import '../widgets/settings_layout.dart';
import '../widgets/slot_color_editor.dart';
import '../widgets/theme_library_card.dart';
import '../../chat/backgrounds/background_picker.dart';
import '../../chat/backgrounds/chat_background.dart';
import '../../../theme/palettes.dart';
import '../../../theme/typography.dart';
import '../../../l10n/l10n.dart';
import 'system_pane.dart' show LanguageSettings;
import '../../common/emoji_text.dart';

part 'appearance_floating.dart';

/// The theme library, and the colours of whichever theme is selected.
///
/// The grid renders from [ColorSlot.all] rather than a hardcoded list, so a
/// slot added to the palette becomes editable here without anyone remembering
/// to come back. That property is inherited from the development swatch page
/// this replaces, and is the reason it was written that way in the first place.
///
/// Edits land in the active theme itself, not in a patch on top of it: what is
/// on screen is what an export writes out.
class AppearancePane extends ConsumerWidget {
  const AppearancePane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const _FloatingAppearance();
  }
}

/// Swatches for [slots] of [entry]; tapping one edits it, unless the theme
/// is built in.
/// The language picker, which a browser shows here because it has no System
/// page; on the desktop it stays under System.
List<Widget> _webLanguage() => [
  if (kIsWeb) ...[
    SettingsLabel(l10n.language),
    const SettingsCard(
      key: Key('settings_appearance_language'),
      child: LanguageSettings(),
    ),
    const SizedBox(height: 22),
  ],
];

class _SwatchGrid extends StatelessWidget {
  const _SwatchGrid({
    required this.entry,
    required this.slots,
    required this.onEdit,
    this.labels = const {},
  });

  final ThemeEntry entry;
  final List<String> slots;
  final void Function(String slot) onEdit;
  final Map<String, String> labels;

  @override
  Widget build(BuildContext context) => GridView.builder(
    shrinkWrap: true,
    // The pane already scrolls; a second scrollable inside it would trap the
    // wheel over the grid.
    physics: const NeverScrollableScrollPhysics(),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 300,
      mainAxisExtent: 64,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
    ),
    itemCount: slots.length,
    itemBuilder: (context, index) {
      final slot = slots[index];
      final follows =
          ColorSlot.isInherited(slot) && !entry.colors.containsKey(slot);
      return _SwatchTile(
        key: Key('swatch_$slot'),
        slot: slot,
        label: labels[slot],
        follows: follows
            ? ColorSlot.labelOf(ColorSlot.inherited[slot]!.first)
            : null,
        onEdit: entry.isSeeded ? null : () => onEdit(slot),
      );
    },
  );
}

enum _ColorView { simple, advanced, full }

/// Simple (four base colours, the rest worked out), Advanced (the most-used
/// slots, grouped) and Full (every slot, with search).
class _ColorViews extends ConsumerStatefulWidget {
  const _ColorViews({required this.entry, required this.onEdit});

  final ThemeEntry entry;
  final void Function(String slot) onEdit;

  @override
  ConsumerState<_ColorViews> createState() => _ColorViewsState();
}

class _ColorViewsState extends ConsumerState<_ColorViews> {
  _ColorView _view = _ColorView.simple;
  String _query = '';

  Future<void> _editBase(String slot) async {
    final palette = ref.read(paletteProvider);
    final result = await SlotColorEditor.show(
      context,
      slot: slot,
      initial: palette.slot(slot),
      canRevert: false,
    );
    final color = result?.color;
    if (color == null) return;
    Color base(String s) => s == slot ? color : palette.slot(s);
    await ref
        .read(themeLibraryProvider.notifier)
        .setSlots(
          widget.entry.id,
          deriveFromBases(
            accent: base(ColorSlot.accent),
            background: base(ColorSlot.timelineBackground),
            cards: base(ColorSlot.cardSurface),
            text: base(ColorSlot.textHeader),
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final query = _query.trim().toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsChoice<_ColorView>(
          key: const Key('color_view'),
          values: _ColorView.values,
          selected: _view,
          labelOf: (v) => switch (v) {
            _ColorView.simple => l10n.simple,
            _ColorView.advanced => l10n.advanced,
            _ColorView.full => l10n.full,
          },
          onChanged: (v) => setState(() => _view = v),
        ),
        const SizedBox(height: 12),
        switch (_view) {
          _ColorView.simple => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SwatchGrid(
                entry: entry,
                slots: simpleColorSlots.keys.toList(),
                labels: simpleColorSlots,
                onEdit: _editBase,
              ),
              const SizedBox(height: 8),
              Text(l10n.changingOneSetsOther, style: context.text.timestamp),
            ],
          ),
          _ColorView.advanced => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final MapEntry(key: title, value: slots)
                  in advancedColorGroups.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: Text(title, style: context.text.fieldLabel),
                ),
                _SwatchGrid(entry: entry, slots: slots, onEdit: widget.onEdit),
                const SizedBox(height: 12),
              ],
            ],
          ),
          _ColorView.full => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('color_search'),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 18),
                  hintText: l10n.searchColors,
                  isDense: true,
                ),
                onChanged: (text) => setState(() => _query = text),
              ),
              const SizedBox(height: 12),
              _SwatchGrid(
                entry: entry,
                slots: [
                  for (final slot in ColorSlot.all)
                    if (query.isEmpty ||
                        ColorSlot.labelOf(slot).toLowerCase().contains(query))
                      slot,
                ],
                onEdit: widget.onEdit,
              ),
            ],
          ),
        },
      ],
    );
  }
}

/// The one-time offer to keep colours customised before themes were saveable.
///
/// Shows only while `AppThemeState.overrides` is non-empty, which after this is
/// answered is never again — see the field's own comment. Without it, upgrading
/// would either silently revert those colours or leave them editable from
/// nowhere, with the grid showing values that no theme in the list contains.
class _LegacyOverridesCard extends ConsumerWidget {
  const _LegacyOverridesCard({required this.count});

  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRow(
            leading: Icon(Icons.info_outline, color: colors.warning, size: 20),
            title: count == 1
                ? l10n.colourCustomisationEarlierVersion
                : l10n.countColourCustomisationsEarlier(count),
            subtitle: l10n.theseWereMadeBefore,
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => ref
                    .read(themeControllerProvider.notifier)
                    .clearAllOverrides(),
                child: Text(
                  l10n.discard,
                  style: TextStyle(color: colors.textMuted),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _save(ref),
                child: Text(l10n.saveTheme),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Snapshots what is *currently on screen* — preset plus patch — so the new
  /// theme is indistinguishable from what the user has been looking at.
  Future<void> _save(WidgetRef ref) async {
    final library = ref.read(themeLibraryProvider);
    final presetId = ref.read(themeControllerProvider).presetId;
    final source = library.byId(presetId);

    final id = ref
        .read(themeLibraryProvider.notifier)
        .add(
          ThemeEntry.fromColors(
            id: generateThemeId(),
            name: l10n.nameCustomised(source?.name ?? 'Theme'),
            colors: ref.read(paletteProvider),
          ),
        );

    await ref.read(themeControllerProvider.notifier).setPreset(id);
    // Last, and only once the theme exists: clearing first would repaint the
    // app without the customisations, and the snapshot would be of the wrong
    // colours.
    await ref.read(themeControllerProvider.notifier).clearAllOverrides();
  }
}

/// hover delay is to hover something and count — a number in milliseconds tells
/// nobody anything.
class _TooltipDelayCard extends ConsumerWidget {
  const _TooltipDelayCard({required this.delay});

  final Duration delay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(themeControllerProvider.notifier);
    final milliseconds = delay.inMilliseconds;

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRow(
            title: l10n.hoverDelay,
            subtitle: milliseconds == 0
                ? l10n.tooltipsAppearImmediately
                : l10n.tooltipsAppearAfterMilliseconds(_format(milliseconds)),
            trailing: AppTooltip(
              message: l10n.whatTooltipLooksLike,
              child: OutlinedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.info_outline, size: 18),
                label: Text(l10n.hoverMe),
              ),
            ),
          ),
          Slider(
            value: milliseconds.toDouble(),
            max: kMaxTooltipDelay.inMilliseconds.toDouble(),
            // 50ms steps: finer than anyone can perceive, coarse enough that
            // the slider lands on round numbers.
            divisions: kMaxTooltipDelay.inMilliseconds ~/ 50,
            label: milliseconds == 0 ? l10n.instant : _format(milliseconds),
            // Dragging updates the theme live so the preview button reacts
            // under the pointer; only the release is written to disk.
            onChanged: (value) => controller.setTooltipDelay(
              Duration(milliseconds: value.round()),
              commit: false,
            ),
            onChangeEnd: (value) => controller.setTooltipDelay(
              Duration(milliseconds: value.round()),
            ),
          ),
          Row(
            children: [
              Text(l10n.instant, style: context.text.timestamp),
              const Spacer(),
              Text(
                _format(kMaxTooltipDelay.inMilliseconds),
                style: context.text.timestamp,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _format(int milliseconds) => milliseconds % 1000 == 0
      ? '${milliseconds ~/ 1000} s'
      : '${(milliseconds / 1000).toStringAsFixed(2)} s';
}

class _SwatchTile extends ConsumerWidget {
  const _SwatchTile({
    super.key,
    required this.slot,
    required this.follows,
    required this.onEdit,
    this.label,
  });

  final String slot;

  /// Shown instead of the slot's own name (the Simple view's names).
  final String? label;

  /// The label of the slot this one follows, while it has no colour of its
  /// own; null otherwise.
  final String? follows;

  /// Null for a built-in theme, which cannot be edited.
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final value = colors.slot(slot);
    final radius = BorderRadius.circular(context.metrics.rowRadius);

    return Material(
      color: colors.elevatedSurface,
      borderRadius: radius,
      child: InkWell(
        onTap: onEdit,
        mouseCursor: onEdit == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        borderRadius: radius,
        hoverColor: colors.listItemHover,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              // The marker is a border rather than a badge so a customised slot
              // is findable by scanning the grid, which is how someone hunts
              // down the one change they regret.
              color: colors.divider,
              width: 1,
            ),
          ),
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: value,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.dividerStrong),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label ?? ColorSlot.labelOf(slot),
                      style: context.text.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      follows != null
                          ? l10n.followsFollows(follows!)
                          : '#${value.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
                      style: context.text.timestamp,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row that unfolds the settings nobody needs every day.
class _MoreSection extends StatefulWidget {
  const _MoreSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  State<_MoreSection> createState() => _MoreSectionState();
}

class _MoreSectionState extends State<_MoreSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton.icon(
          key: Key('more_${widget.title}'),
          style: TextButton.styleFrom(alignment: Alignment.centerLeft),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(
            _open ? Icons.expand_less : Icons.expand_more,
            size: 18,
            color: colors.textMuted,
          ),
          label: Text(
            widget.title,
            style: context.text.subtitle.copyWith(color: colors.textMuted),
          ),
        ),
        if (_open) ...widget.children,
      ],
    );
  }
}
