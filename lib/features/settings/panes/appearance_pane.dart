// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/app_layout.dart';
import '../../../theme/app_theme_state.dart';
import '../../../theme/color_slots.dart';
import '../../../theme/theme_context.dart';
import '../../../theme/theme_controller.dart';
import '../../../theme/theme_entry.dart';
import '../../../theme/theme_library.dart';
import '../../../theme/theme_shape.dart';
import '../widgets/settings_layout.dart';
import '../widgets/slot_color_editor.dart';
import '../widgets/theme_library_card.dart';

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
    final theme = ref.watch(themeControllerProvider);
    final library = ref.watch(themeLibraryProvider);
    // The library keeps itself non-empty, so the fallback is a formality —
    // but `presetId` can name a theme that was deleted in the same frame.
    final active = library.byId(theme.presetId) ?? library.entries.firstOrNull;

    return SettingsPane(
      title: 'Appearance',
      description:
          'Changes apply immediately across the whole app and are remembered '
          'on this computer.',
      children: [
        const SettingsLabel('Layout'),
        const _LayoutCard(),
        const SizedBox(height: 24),
        const ThemeLibraryCard(),
        if (theme.overrides.isNotEmpty) ...[
          const SizedBox(height: 12),
          _LegacyOverridesCard(count: theme.overrides.length),
        ],
        const SizedBox(height: 24),
        const SettingsLabel('Text size'),
        _TextScaleCard(scale: theme.textScale),
        const SizedBox(height: 24),
        const SettingsLabel('Tooltips'),
        _TooltipDelayCard(delay: theme.tooltipDelay),
        const SizedBox(height: 24),
        if (active != null) ...[
          SettingsLabel('Shape · ${active.name}'),
          _ShapeCard(entry: active),
          const SizedBox(height: 24),
          SettingsLabel('Colors · ${active.name}'),
          if (active.isSeeded) ...[
            const _BuiltInNote(),
            const SizedBox(height: 12),
          ],
          GridView.builder(
            shrinkWrap: true,
            // The pane already scrolls; a second scrollable inside it would
            // trap the wheel over the grid.
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 300,
              mainAxisExtent: 64,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: ColorSlot.all.length,
            itemBuilder: (context, index) {
              final slot = ColorSlot.all[index];
              final follows =
                  ColorSlot.isInherited(slot) &&
                  !active.colors.containsKey(slot);
              return _SwatchTile(
                slot: slot,
                follows: follows
                    ? ColorSlot.labelOf(ColorSlot.inherited[slot]!.first)
                    : null,
                onEdit: active.isSeeded
                    ? null
                    : () => _edit(context, ref, active.id, slot),
              );
            },
          ),
        ],
      ],
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    String themeId,
    String slot,
  ) async {
    final library = ref.read(themeLibraryProvider);
    final entry = library.byId(themeId);
    if (entry == null) return;

    final result = await SlotColorEditor.show(
      context,
      slot: slot,
      initial: ref.read(paletteProvider).slot(slot),
      // Only an inherited slot that has a colour of its own has anything to
      // go back to.
      canRevert: ColorSlot.isInherited(slot) && entry.colors.containsKey(slot),
    );
    if (result == null) return;

    final controller = ref.read(themeLibraryProvider.notifier);
    if (result.reset) {
      await controller.inheritSlot(themeId, slot);
    } else if (result.color case final color?) {
      await controller.setSlot(themeId, slot, color);
    }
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
                ? '1 colour customisation from an earlier version'
                : '$count colour customisations from an earlier version',
            subtitle:
                'These were made before themes could be named and saved, and '
                'currently sit on top of whichever theme is selected. Keep '
                'them as a theme of their own, or drop them.',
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
                  'Discard',
                  style: TextStyle(color: colors.textMuted),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _save(ref),
                child: const Text('Save as a theme'),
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
            name: '${source?.name ?? 'Theme'} (customised)',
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

/// How long the pointer has to rest on something before its tooltip appears.
///
/// A live preview sits next to the slider, because the only way to judge a
/// How large everything is drawn.
///
/// The preview is the pane itself: the slider changes the theme live, so every
/// word on screen resizes under the pointer as it moves. That is deliberate,
/// and it is the only honest way to choose a size — a percentage means nothing
/// until you can see what it does to the thing you are reading.
class _TextScaleCard extends ConsumerWidget {
  const _TextScaleCard({required this.scale});

  final double scale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(themeControllerProvider.notifier);

    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRow(
            title: 'Text size',
            subtitle: scale == kDefaultTextScale
                ? 'The size everything was designed at.'
                : '${(scale * 100).round()}% of the designed size.',
            hint:
                'Row heights, avatars and spacing follow the text, so lines '
                'do not clip at larger sizes. The two sidebar columns keep '
                'their width — that space belongs to the conversation.',
          ),
          Slider(
            value: scale.clamp(kMinTextScale, kMaxTextScale),
            min: kMinTextScale,
            max: kMaxTextScale,
            // 5% steps. Finer is false precision at these sizes, and it makes
            // returning to exactly 100% a matter of luck.
            divisions: ((kMaxTextScale - kMinTextScale) * 20).round(),
            label: '${(scale * 100).round()}%',
            // Same split as the hover delay below: dragging redraws, only the
            // release is written to disk.
            onChanged: (value) => controller.setTextScale(value, commit: false),
            onChangeEnd: controller.setTextScale,
          ),
          Row(
            children: [
              Text(
                '${(kMinTextScale * 100).round()}%',
                style: context.text.timestamp,
              ),
              const Spacer(),
              if (scale != kDefaultTextScale)
                TextButton(
                  onPressed: () => controller.setTextScale(kDefaultTextScale),
                  child: const Text('Reset'),
                ),
              const Spacer(),
              Text(
                '${(kMaxTextScale * 100).round()}%',
                style: context.text.timestamp,
              ),
            ],
          ),
        ],
      ),
    );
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
            title: 'Hover delay',
            subtitle: milliseconds == 0
                ? 'Tooltips appear immediately.'
                : 'Tooltips appear after ${_format(milliseconds)}.',
            trailing: AppTooltip(
              message: 'This is what a tooltip looks like.',
              child: OutlinedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.info_outline, size: 18),
                label: const Text('Hover me'),
              ),
            ),
          ),
          Slider(
            value: milliseconds.toDouble(),
            max: kMaxTooltipDelay.inMilliseconds.toDouble(),
            // 50ms steps: finer than anyone can perceive, coarse enough that
            // the slider lands on round numbers.
            divisions: kMaxTooltipDelay.inMilliseconds ~/ 50,
            label: milliseconds == 0 ? 'Instant' : _format(milliseconds),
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
              Text('Instant', style: context.text.timestamp),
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
    required this.slot,
    required this.follows,
    required this.onEdit,
  });

  final String slot;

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
                      ColorSlot.labelOf(slot),
                      style: context.text.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      follows != null
                          ? 'Follows $follows'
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

/// Simple, Information-rich or the legacy columns.
class _LayoutCard extends ConsumerWidget {
  const _LayoutCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(layoutProvider);
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsChoice<AppLayout>(
            values: AppLayout.values,
            selected: layout,
            labelOf: (layout) => layout.label,
            onChanged: ref.read(layoutProvider.notifier).set,
          ),
          const SizedBox(height: 8),
          Text(switch (layout) {
            AppLayout.simple =>
              'Spaces dock and room card run the full height, your account '
                  'sits in the room card, one side card.',
            AppLayout.informationRich =>
              'Your account gets its own card, and "Live now" and "For you" '
                  'fill the space below the rooms.',
            AppLayout.legacy =>
              'The fixed columns from before 1.0: space rail, room list, chat.',
          }, style: context.text.subtitle),
        ],
      ),
    );
  }
}

/// Shown above the colours of a built-in theme, which cannot be edited.
class _BuiltInNote extends StatelessWidget {
  const _BuiltInNote();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(Icons.lock_outline, size: 16, color: context.colors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Built-in themes can’t be changed. Duplicate it to make your own.',
            style: context.text.subtitle,
          ),
        ),
      ],
    );
  }
}

/// Corners, card background and avatars of the selected theme.
///
/// Part of the theme rather than a setting of its own, so a built-in theme's
/// shape is as fixed as its colours: the controls are shown but inert.
class _ShapeCard extends ConsumerWidget {
  const _ShapeCard({required this.entry});

  final ThemeEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shape = entry.shape;
    final locked = entry.isSeeded;
    final library = ref.read(themeLibraryProvider.notifier);

    void set(ThemeShape next, {bool commit = true}) =>
        library.setShape(entry.id, next, commit: commit);

    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsRow(title: 'Card background'),
        SettingsChoice<CardBackground>(
          values: CardBackground.values,
          selected: shape.cardBackground,
          labelOf: (value) => switch (value) {
            CardBackground.blur => 'Real blur',
            CardBackground.translucent => 'Translucent',
            CardBackground.solid => 'Solid',
          },
          onChanged: (value) => set(shape.copyWith(cardBackground: value)),
        ),
        const SizedBox(height: 4),
        Text(switch (shape.cardBackground) {
          CardBackground.blur =>
            'Looks best. Blurs what is behind every card on each frame, which '
                'costs the most GPU time.',
          CardBackground.translucent =>
            'The background shows through without being blurred. Much cheaper.',
          CardBackground.solid => 'Opaque cards. The cheapest to draw.',
        }, style: context.text.subtitle),
        const SizedBox(height: 16),
        const SettingsRow(title: 'During calls and while the overlay is up'),
        SettingsChoice<CallCardBackground>(
          values: CallCardBackground.values,
          selected: shape.callBackground,
          labelOf: (value) => switch (value) {
            CallCardBackground.noChange => 'No change',
            CallCardBackground.translucent => 'Translucent',
            CallCardBackground.solid => 'Solid',
          },
          onChanged: (value) => set(shape.copyWith(callBackground: value)),
        ),
        const SizedBox(height: 16),
        SettingsRow(
          title: 'Card corners',
          subtitle: '${shape.cardRadius.round()} px',
        ),
        Slider(
          value: shape.cardRadius,
          max: kMaxCardRadius,
          divisions: kMaxCardRadius.round(),
          label: '${shape.cardRadius.round()} px',
          onChanged: (value) =>
              set(shape.copyWith(cardRadius: value), commit: false),
          onChangeEnd: (value) => set(shape.copyWith(cardRadius: value)),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final preset in kCardRadiusPresets.entries)
              TextButton(
                onPressed: () => set(shape.copyWith(cardRadius: preset.value)),
                child: Text(preset.key),
              ),
          ],
        ),
        const SizedBox(height: 16),
        const SettingsRow(title: 'Corner style'),
        SettingsChoice<CornerStyle>(
          values: CornerStyle.values,
          selected: shape.cornerStyle,
          labelOf: (value) => switch (value) {
            CornerStyle.squircle => 'Squircle',
            CornerStyle.circular => 'Circular',
          },
          onChanged: (value) => set(shape.copyWith(cornerStyle: value)),
        ),
        const SizedBox(height: 16),
        const SettingsRow(title: 'Avatars'),
        SettingsChoice<AvatarShape>(
          values: AvatarShape.values,
          selected: shape.avatarShape,
          labelOf: (value) => switch (value) {
            AvatarShape.round => 'Round',
            AvatarShape.squircle => 'Squircle',
            AvatarShape.roundedSquare => 'Rounded square',
          },
          onChanged: (value) => set(shape.copyWith(avatarShape: value)),
        ),
      ],
    );

    return SettingsCard(
      child: locked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _BuiltInNote(),
                const SizedBox(height: 12),
                IgnorePointer(child: Opacity(opacity: 0.5, child: controls)),
              ],
            )
          : controls,
    );
  }
}
