// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'appearance_pane.dart';

/// Appearance in the floating layouts, after the design board: layout, theme
/// tiles, colours, chat background, card background, text and shape on the
/// left; a live preview and the colour editor on the right.
///
/// Everything rarely changed sits behind a "more" row. The legacy layout keeps
/// [AppearancePane]'s own column.
class _FloatingAppearance extends ConsumerStatefulWidget {
  const _FloatingAppearance();

  @override
  ConsumerState<_FloatingAppearance> createState() =>
      _FloatingAppearanceState();
}

class _FloatingAppearanceState extends ConsumerState<_FloatingAppearance> {
  /// The colour shown in the editor on the right.
  String _slot = ColorSlot.accent;
  _ColorView _view = _ColorView.simple;
  String _query = '';

  bool get _editsBase =>
      _view == _ColorView.simple && simpleColorSlots.containsKey(_slot);

  Future<void> _apply(ThemeEntry entry, Color color) async {
    if (entry.isSeeded) return;
    final library = ref.read(themeLibraryProvider.notifier);
    if (!_editsBase) {
      await library.setSlot(entry.id, _slot, color);
      return;
    }
    // A base colour of the Simple view: the others follow from the four.
    final palette = ref.read(paletteProvider);
    Color base(String s) => s == _slot ? color : palette.slot(s);
    await library.setSlots(
      entry.id,
      deriveFromBases(
        accent: base(ColorSlot.accent),
        background: base(ColorSlot.timelineBackground),
        cards: base(ColorSlot.cardSurface),
        text: base(ColorSlot.textHeader),
      ),
    );
  }

  Future<void> _custom(ThemeEntry entry) async {
    final result = await SlotColorEditor.show(
      context,
      slot: _slot,
      initial: ref.read(paletteProvider).slot(_slot),
      canRevert: false,
    );
    if (result?.color case final color?) await _apply(entry, color);
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeControllerProvider);
    final library = ref.watch(themeLibraryProvider);
    final active = library.byId(theme.presetId) ?? library.entries.firstOrNull;

    return SettingsPane(
      title: 'Appearance',
      floatingDescription: false,
      aside: active == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SettingsLabel('Live preview'),
                const _LivePreview(),
                const SizedBox(height: 14),
                _SlotEditor(
                  entry: active,
                  slot: _slot,
                  canRevert:
                      !_editsBase &&
                      ColorSlot.isInherited(_slot) &&
                      active.colors.containsKey(_slot),
                  onPick: (color) => _apply(active, color),
                  onCustom: () => _custom(active),
                  onRevert: () => ref
                      .read(themeLibraryProvider.notifier)
                      .inheritSlot(active.id, _slot),
                ),
              ],
            ),
      children: [
        const SettingsLabel('Layout'),
        const _FloatingLayout(),
        const SizedBox(height: 22),
        const SettingsLabel('Theme'),
        _ThemeTiles(activeId: active?.id),
        if (active != null)
          SettingsMore(
            key: const Key('more_themes'),
            label: 'Import, export and edit themes',
            children: [_ThemeActions(entry: active)],
          ),
        if (theme.overrides.isNotEmpty) ...[
          const SizedBox(height: 8),
          _LegacyOverridesCard(count: theme.overrides.length),
        ],
        const SizedBox(height: 22),
        if (active != null) ...[
          const SettingsLabel('Colors'),
          SettingsMore(
            key: const Key('more_colors'),
            label: 'Customize colors',
            children: [_colors(active)],
          ),
          const SizedBox(height: 22),
        ],
        const SettingsLabel('Chat background'),
        const _FloatingChatBackground(),
        const SizedBox(height: 22),
        if (active != null) ...[
          const SettingsLabel('Card background'),
          _FloatingCardBackground(entry: active),
          const SizedBox(height: 22),
        ],
        const SettingsLabel('Text'),
        _TextRows(scale: theme.textScale, delay: theme.tooltipDelay),
        const SizedBox(height: 22),
        const SettingsLabel('Shape and layout'),
        if (active != null)
          SettingsMore(
            key: const Key('more_shape'),
            label: 'Corners, avatars, pinned dock, window sizes',
            children: [_FloatingShape(entry: active)],
          ),
      ],
    );
  }

  Widget _colors(ThemeEntry entry) {
    final text = context.text;
    final colors = context.colors;
    final query = _query.trim().toLowerCase();
    Widget grid(List<String> slots, [Map<String, String> labels = const {}]) =>
        _FloatingSwatches(
          entry: entry,
          slots: slots,
          labels: labels,
          selected: _slot,
          onSelect: (slot) => setState(() => _slot = slot),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: SettingsLabel(entry.name)),
            SettingsChoice<_ColorView>(
              key: const Key('color_view'),
              values: _ColorView.values,
              selected: _view,
              compact: true,
              labelOf: (v) => switch (v) {
                _ColorView.simple => 'Simple',
                _ColorView.advanced => 'Advanced',
                _ColorView.full => 'Full',
              },
              onChanged: (v) => setState(() {
                _view = v;
                if (v == _ColorView.simple &&
                    !simpleColorSlots.containsKey(_slot)) {
                  _slot = ColorSlot.accent;
                }
              }),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(switch (_view) {
          _ColorView.simple =>
            'Four colors; the rest follow from them. Advanced and Full change '
                'single colors.',
          _ColorView.advanced =>
            'The colors you notice most, by where they are.',
          _ColorView.full => 'Every color slot.',
        }, style: text.timestamp.copyWith(color: colors.textMuted)),
        const SizedBox(height: 10),
        switch (_view) {
          _ColorView.simple => grid(
            simpleColorSlots.keys.toList(),
            simpleColorSlots,
          ),
          _ColorView.advanced => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final MapEntry(key: title, value: slots)
                  in advancedColorGroups.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 6),
                  child: Text(
                    title,
                    style: text.timestamp.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                grid(slots),
                const SizedBox(height: 8),
              ],
            ],
          ),
          _ColorView.full => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('color_search'),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 18),
                  hintText: 'Search ${ColorSlot.all.length} colors…',
                  isDense: true,
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 10),
              grid([
                for (final slot in ColorSlot.all)
                  if (query.isEmpty ||
                      ColorSlot.labelOf(slot).toLowerCase().contains(query))
                    slot,
              ]),
            ],
          ),
        },
      ],
    );
  }
}

/// Layout segments, what each one means, and the cards Information-rich adds.
class _FloatingLayout extends ConsumerWidget {
  const _FloatingLayout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(layoutProvider);
    final prefs = ref.watch(shellPrefsProvider);
    final shell = ref.read(shellPrefsProvider.notifier);
    final note = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.5,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsChoice<AppLayout>(
          key: const Key('layout_choice'),
          values: AppLayout.values,
          selected: layout,
          accent: true,
          labelOf: (layout) => layout.label,
          onChanged: ref.read(layoutProvider.notifier).set,
        ),
        const SizedBox(height: 8),
        Text(switch (layout) {
          AppLayout.simple =>
            'Default. Spaces dock and room card run the full height, your '
                'account sits in the room card, one side card.',
          AppLayout.informationRich =>
            'Shorter cards with extra cards in the free space: Live now, For '
                'you, and a second side card. Each one can be switched off.',
          AppLayout.legacy =>
            'The column layout from before 1.0. Colors, themes and text size '
                'still apply.',
        }, style: note),
        if (layout == AppLayout.informationRich) ...[
          const SizedBox(height: 4),
          SettingsToggleRow(
            key: const Key('layout_show_live_now'),
            value: prefs.showLiveNow,
            title: 'Live now',
            inline: 'Calls running in this space',
            onChanged: (v) => shell.update((p) => p.copyWith(showLiveNow: v)),
          ),
          SettingsToggleRow(
            key: const Key('layout_show_for_you'),
            value: prefs.showForYou,
            title: 'For you',
            inline: 'Mentions and replies',
            onChanged: (v) => shell.update((p) => p.copyWith(showForYou: v)),
          ),
          SettingsToggleRow(
            key: const Key('layout_show_second_side_card'),
            value: prefs.showSecondSideCard,
            title: 'Second side card',
            inline: 'Below the side card, own tabs',
            onChanged: (v) =>
                shell.update((p) => p.copyWith(showSecondSideCard: v)),
          ),
          const SizedBox(height: 4),
          Text(
            'A card hidden from its own eye button comes back here.',
            style: note,
          ),
        ],
      ],
    );
  }
}

/// The themes as tiles: base, two cards and the accent, as the theme draws
/// them. Built-ins carry a lock.
class _ThemeTiles extends ConsumerWidget {
  const _ThemeTiles({required this.activeId});

  final String? activeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(themeLibraryProvider);
    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
      childAspectRatio: 1.45,
      children: [
        for (final entry in library.entries)
          _ThemeTile(
            key: Key('theme_tile_${entry.id}'),
            entry: entry,
            selected: entry.id == activeId,
            onTap: () =>
                ref.read(themeControllerProvider.notifier).setPreset(entry.id),
          ),
      ],
    );
  }
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile({
    super.key,
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final ThemeEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final preview = entry.toColors();
    return _Pressable(
      onTap: onTap,
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: colors.textHeader.withValues(alpha: hovered ? 0.08 : 0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? preview.accent : Colors.transparent,
            width: 2,
            strokeAlign: BorderSide.strokeAlignOutside,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: ColoredBox(
                  color: preview.timelineBackground,
                  child: Stack(
                    children: [
                      _block(left: 6, width: 14, radius: 5, color: preview),
                      _block(left: 24, width: 34, radius: 6, color: preview),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: preview.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Flexible(
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.messageBody.copyWith(
                      fontSize: context.text.sized(13),
                      fontWeight: FontWeight.w600,
                      color: colors.textHeader,
                    ),
                  ),
                ),
                if (entry.isSeeded) ...[
                  const SizedBox(width: 5),
                  AppTooltip(
                    message: 'Built-in. Duplicate it to make changes.',
                    child: Icon(
                      Icons.lock_outline,
                      size: 12,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Widget _block({
    required double left,
    required double width,
    required double radius,
    required AppPalette color,
  }) => Positioned(
    left: left,
    top: 6,
    bottom: 6,
    width: width,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color.cardSurface,
        borderRadius: BorderRadius.circular(radius),
      ),
    ),
  );
}

/// Duplicate, rename, export and delete the selected theme; import or start
/// a new one.
class _ThemeActions extends ConsumerWidget {
  const _ThemeActions({required this.entry});

  final ThemeEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final own = !entry.isSeeded;
    final danger = TextButton.styleFrom(
      backgroundColor: colors.danger.withValues(alpha: 0.12),
      foregroundColor: colors.danger,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${entry.name}:',
              style: context.text.timestamp.copyWith(color: colors.textMuted),
            ),
            TextButton(
              key: const Key('theme_duplicate'),
              onPressed: () => duplicateTheme(ref, entry),
              child: const Text('Duplicate'),
            ),
            TextButton(
              key: const Key('theme_rename'),
              onPressed: own ? () => renameTheme(context, ref, entry) : null,
              child: const Text('Rename…'),
            ),
            TextButton(
              key: const Key('theme_export'),
              onPressed: () => exportThemeFile(context, entry),
              child: const Text('Export…'),
            ),
            TextButton(
              key: const Key('theme_delete'),
              style: own ? danger : null,
              onPressed: own ? () => deleteTheme(context, ref, entry) : null,
              child: const Text('Delete'),
            ),
            const SizedBox(width: 12),
            TextButton(
              key: const Key('theme_import'),
              onPressed: () => importThemeFile(context, ref),
              child: const Text('Import…'),
            ),
            TextButton(
              key: const Key('theme_new'),
              onPressed: () => createTheme(context, ref),
              child: const Text('New theme'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          own
              ? 'Your own theme. Export writes colors and shape settings into '
                    'one file; older Hardline versions read the colors and '
                    'ignore the rest.'
              : 'Built-in themes can’t be changed: duplicate one to make your '
                    'own. A theme file carries the colors and the shape '
                    'settings (corners, card background, avatars).',
          style: context.text.timestamp.copyWith(
            color: colors.textMuted,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

/// Compact colour swatches, three to a row; the chosen one is ringed and
/// shown in the editor on the right.
class _FloatingSwatches extends StatelessWidget {
  const _FloatingSwatches({
    required this.entry,
    required this.slots,
    required this.selected,
    required this.onSelect,
    this.labels = const {},
  });

  final ThemeEntry entry;
  final List<String> slots;
  final Map<String, String> labels;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisExtent: 40,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: slots.length,
      itemBuilder: (context, index) {
        final slot = slots[index];
        final chosen = slot == selected;
        final follows =
            ColorSlot.isInherited(slot) && !entry.colors.containsKey(slot);
        final label = labels[slot] ?? ColorSlot.labelOf(slot);
        return _Pressable(
          key: Key('swatch_$slot'),
          onTap: () => onSelect(slot),
          builder: (hovered) => AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: colors.textHeader.withValues(
                alpha: chosen
                    ? 0.10
                    : hovered
                    ? 0.07
                    : 0.04,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: chosen ? colors.textHeader : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: colors.slot(slot),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                      color: colors.textHeader.withValues(alpha: 0.15),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppTooltip(
                    message: follows
                        ? '$label · follows '
                              '${ColorSlot.labelOf(ColorSlot.inherited[slot]!.first)}'
                        : label,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.messageBody.copyWith(
                        fontSize: context.text.sized(12.5),
                        color: chosen ? colors.textHeader : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The selected colour: its value, quick picks, a full picker and Revert.
class _SlotEditor extends StatelessWidget {
  const _SlotEditor({
    required this.entry,
    required this.slot,
    required this.canRevert,
    required this.onPick,
    required this.onCustom,
    required this.onRevert,
  });

  final ThemeEntry entry;
  final String slot;
  final bool canRevert;
  final ValueChanged<Color> onPick;
  final VoidCallback onCustom;
  final VoidCallback onRevert;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final value = colors.slot(slot);
    final locked = entry.isSeeded;
    final hex =
        '#${(value.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    final editor = Container(
      key: const Key('slot_editor'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.textHeader.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.textHeader.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: value,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.textHeader.withValues(alpha: 0.15),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      simpleColorSlots[slot] ?? ColorSlot.labelOf(slot),
                      style: context.text.messageBody.copyWith(
                        color: colors.textHeader,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      hex,
                      style: context.text.timestamp.copyWith(
                        fontFamily: AppTypography.monoFamily,
                        fontFamilyFallback: AppTypography.monoFamilyFallback,
                        fontSize: context.text.sized(12),
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (canRevert) ...[
                TextButton(onPressed: onRevert, child: const Text('Revert')),
                const SizedBox(width: 6),
              ],
              TextButton(
                key: const Key('slot_editor_custom'),
                onPressed: onCustom,
                child: const Text('Custom…'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, chip) in ColorChips.all.indexed)
                _Pressable(
                  key: Key('color_chip_$i'),
                  onTap: () => onPick(chip),
                  builder: (hovered) => AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: chip,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: colors.textHeader.withValues(
                          alpha: hovered ? 0.6 : 0.15,
                        ),
                        width: hovered ? 2 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            locked
                ? 'Built-in themes can’t be changed. Duplicate it to make '
                      'your own.'
                : 'Click a color slot on the left, then a color here. The '
                      'preview follows at once.',
            style: context.text.timestamp.copyWith(
              color: colors.textMuted,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
    if (!locked) return editor;
    return IgnorePointer(child: Opacity(opacity: 0.5, child: editor));
  }
}

class _FloatingChatBackground extends ConsumerWidget {
  const _FloatingChatBackground();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final global = ref.watch(chatBackgroundsProvider.select((b) => b.global));
    final controller = ref.read(chatBackgroundsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatBackgroundPicker(
          value: global,
          fallback: global,
          showDim: false,
          onChanged: controller.setGlobal,
        ),
        const SizedBox(height: 4),
        SettingsMore(
          key: const Key('more_chat_background'),
          label: 'Dim, per-room backgrounds',
          children: [
            ChatBackgroundDim(value: global, onChanged: controller.setGlobal),
            const SizedBox(height: 4),
            Text(
              'Applies to every room. A room or space can have its own: '
              'right-click it. Images stay on this computer; a theme file '
              'only carries the built-in backgrounds.',
              style: context.text.timestamp.copyWith(
                color: context.colors.textMuted,
                height: 1.5,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Real blur, translucent or solid cards, and what changes during calls.
/// Part of the theme's shape, so fixed on a built-in theme.
class _FloatingCardBackground extends ConsumerWidget {
  const _FloatingCardBackground({required this.entry});

  final ThemeEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shape = entry.shape;
    void set(ThemeShape next) =>
        ref.read(themeLibraryProvider.notifier).setShape(entry.id, next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Locked(
          locked: entry.isSeeded,
          child: SettingsChoice<CardBackground>(
            key: const Key('card_background'),
            values: CardBackground.values,
            selected: shape.cardBackground,
            accent: true,
            labelOf: (value) => switch (value) {
              CardBackground.blur => 'Real blur',
              CardBackground.translucent => 'Translucent',
              CardBackground.solid => 'Solid',
            },
            onChanged: (value) => set(shape.copyWith(cardBackground: value)),
          ),
        ),
        const SizedBox(height: 4),
        SettingsMore(
          key: const Key('more_card_background'),
          label: 'Performance per option · separate setting for calls',
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: colors.textHeader.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(switch (shape.cardBackground) {
                CardBackground.blur =>
                  'Real blur: looks best. Every card blurs what is behind '
                      'it on each frame, which costs the most GPU time, '
                      'especially in large windows and at high refresh '
                      'rates.',
                CardBackground.translucent =>
                  'Translucent: the background shows through the cards '
                      'without being blurred. Costs almost nothing extra.',
                CardBackground.solid =>
                  'Solid: opaque cards, no transparency. The lowest load, '
                      'about the same as the legacy layout.',
              }, style: context.text.messageBody.copyWith(height: 1.5)),
            ),
            if (shape.cardBackground != CardBackground.solid) ...[
              const SizedBox(height: 10),
              _Locked(
                locked: entry.isSeeded,
                quiet: true,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'During calls and while the overlay is up',
                            style: context.text.messageBody.copyWith(
                              color: colors.textHeader,
                            ),
                          ),
                          Text(
                            'Used instead, then back to the setting above',
                            style: context.text.timestamp.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    SettingsChoice<CallCardBackground>(
                      key: const Key('call_card_background'),
                      compact: true,
                      accent: true,
                      values: [
                        CallCardBackground.noChange,
                        if (shape.cardBackground == CardBackground.blur)
                          CallCardBackground.translucent,
                        CallCardBackground.solid,
                      ],
                      selected: shape.callBackground,
                      labelOf: (value) => switch (value) {
                        CallCardBackground.noChange => 'No change',
                        CallCardBackground.translucent => 'Translucent',
                        CallCardBackground.solid => 'Solid',
                      },
                      onChanged: (value) =>
                          set(shape.copyWith(callBackground: value)),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// Text size and tooltip delay: sliders with their value beside them.
class _TextRows extends ConsumerWidget {
  const _TextRows({required this.scale, required this.delay});

  final double scale;
  final Duration delay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(themeControllerProvider.notifier);
    final ms = delay.inMilliseconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SliderRow(
          label: 'Text size',
          value: '${(scale * 100).round()} %',
          slider: Slider(
            key: const Key('text_scale'),
            value: scale.clamp(kMinTextScale, kMaxTextScale),
            min: kMinTextScale,
            max: kMaxTextScale,
            divisions: ((kMaxTextScale - kMinTextScale) * 20).round(),
            onChanged: (value) => controller.setTextScale(value, commit: false),
            onChangeEnd: controller.setTextScale,
          ),
          trailing: scale == kDefaultTextScale
              ? null
              : TextButton(
                  onPressed: () => controller.setTextScale(kDefaultTextScale),
                  child: const Text('Reset'),
                ),
        ),
        _SliderRow(
          label: 'Tooltip delay',
          labelTooltip: 'This is what a tooltip looks like.',
          value: ms == 0 ? 'Instant' : _TooltipDelayCard._format(ms),
          slider: Slider(
            key: const Key('tooltip_delay'),
            value: ms.toDouble(),
            max: kMaxTooltipDelay.inMilliseconds.toDouble(),
            divisions: kMaxTooltipDelay.inMilliseconds ~/ 50,
            onChanged: (value) => controller.setTooltipDelay(
              Duration(milliseconds: value.round()),
              commit: false,
            ),
            onChangeEnd: (value) => controller.setTooltipDelay(
              Duration(milliseconds: value.round()),
            ),
          ),
        ),
      ],
    );
  }
}

/// Corners, translucency, corner style and avatars of the theme; then the
/// dock, the drag edge and the window sizes, which are not.
class _FloatingShape extends ConsumerWidget {
  const _FloatingShape({required this.entry});

  final ThemeEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final shape = entry.shape;
    final library = ref.read(themeLibraryProvider.notifier);
    final prefs = ref.watch(shellPrefsProvider);
    final shell = ref.read(shellPrefsProvider.notifier);
    final rich = ref.watch(layoutProvider) == AppLayout.informationRich;
    void set(ThemeShape next, {bool commit = true}) =>
        library.setShape(entry.id, next, commit: commit);

    Widget pixels(
      Key key,
      String label,
      double value,
      (double, double) range,
      ShellPrefs Function(ShellPrefs, double) apply,
    ) => _SliderRow(
      label: label,
      value: '${value.round()} px',
      slider: Slider(
        key: key,
        value: value.clamp(range.$1, range.$2),
        min: range.$1,
        max: range.$2,
        divisions: ((range.$2 - range.$1) / 50).round(),
        onChanged: (v) => shell.update((p) => apply(p, v), commit: false),
        onChangeEnd: (v) => shell.update((p) => apply(p, v)),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Locked(
          locked: entry.isSeeded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SliderRow(
                label: 'Card corners',
                value: '${shape.cardRadius.round()} px',
                slider: Slider(
                  key: const Key('card_corners'),
                  value: shape.cardRadius,
                  max: kMaxCardRadius,
                  divisions: kMaxCardRadius.round(),
                  onChanged: (value) =>
                      set(shape.copyWith(cardRadius: value), commit: false),
                  onChangeEnd: (value) =>
                      set(shape.copyWith(cardRadius: value)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 184, bottom: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final MapEntry(key: label, value: radius)
                        in kCardRadiusPresets.entries)
                      _OptionChip(
                        label: label,
                        selected: shape.cardRadius.round() == radius.round(),
                        onTap: () => set(shape.copyWith(cardRadius: radius)),
                      ),
                  ],
                ),
              ),
              _SliderRow(
                label: 'Translucency',
                value: '${(shape.translucency * 100).round()} %',
                slider: Slider(
                  key: const Key('card_translucency'),
                  value: shape.translucency.clamp(0, kMaxTranslucency),
                  max: kMaxTranslucency,
                  divisions: (kMaxTranslucency * 100).round(),
                  onChanged: shape.cardBackground == CardBackground.solid
                      ? null
                      : (value) => set(
                          shape.copyWith(translucency: value),
                          commit: false,
                        ),
                  onChangeEnd: (value) =>
                      set(shape.copyWith(translucency: value)),
                ),
              ),
              const SizedBox(height: 6),
              _ChipRow(
                label: 'Corner style',
                children: [
                  for (final style in CornerStyle.values)
                    _OptionChip(
                      label: switch (style) {
                        CornerStyle.squircle => 'Squircle',
                        CornerStyle.circular => 'Circular',
                      },
                      icon: _ShapeIcon(
                        color: colors.accent,
                        shape: switch (style) {
                          CornerStyle.squircle => RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                          CornerStyle.circular => RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                        },
                      ),
                      selected: shape.cornerStyle == style,
                      onTap: () => set(shape.copyWith(cornerStyle: style)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              _ChipRow(
                label: 'Avatars',
                children: [
                  for (final avatar in AvatarShape.values)
                    _OptionChip(
                      label: switch (avatar) {
                        AvatarShape.round => 'Round',
                        AvatarShape.squircle => 'Squircle',
                        AvatarShape.roundedSquare => 'Rounded square',
                      },
                      icon: _ShapeIcon(
                        color: colors.avatarColorAwayFromAccent('Lena'),
                        shape: switch (avatar) {
                          AvatarShape.round => const CircleBorder(),
                          AvatarShape.squircle => RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          AvatarShape.roundedSquare => RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                        },
                      ),
                      selected: shape.avatarShape == avatar,
                      onTap: () => set(shape.copyWith(avatarShape: avatar)),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SettingsToggleRow(
          key: const Key('layout_dock_pinned'),
          value: !prefs.dockAutoHide,
          title: 'Pin spaces dock',
          inline: 'otherwise slides out on hover',
          onChanged: (v) => shell.update((p) => p.copyWith(dockAutoHide: !v)),
        ),
        SettingsToggleRow(
          key: const Key('layout_dock_pinned_wide'),
          value: !prefs.dockAutoHideWide,
          title: 'Pin it on ultrawide windows',
          inline: 'its own setting there',
          onChanged: (v) =>
              shell.update((p) => p.copyWith(dockAutoHideWide: !v)),
        ),
        if (rich)
          SettingsToggleRow(
            key: const Key('layout_drag_fill_edge'),
            value: prefs.dragFillEdge,
            title: 'Drag the edge above "Live now"',
            inline: 'double-click resets it',
            onChanged: (v) => shell.update((p) => p.copyWith(dragFillEdge: v)),
          ),
        const SizedBox(height: 6),
        pixels(
          const Key('layout_portrait_below'),
          'Narrow window below',
          prefs.portraitBelow,
          kPortraitRange,
          (p, v) => p.copyWith(portraitBelow: v),
        ),
        pixels(
          const Key('layout_ultrawide_above'),
          'Wide window above',
          prefs.ultrawideAbove,
          kUltrawideRange,
          (p, v) => p.copyWith(ultrawideAbove: v),
        ),
        pixels(
          const Key('layout_max_chat_width'),
          'Chat width when wide',
          prefs.maxChatWidth,
          kMaxChatRange,
          (p, v) => p.copyWith(maxChatWidth: v),
        ),
        Text(
          '• Narrower than the first, cards only float over the chat\n'
          '• Wider than the second, the chat stops growing and the side card '
          'stays open',
          style: context.text.timestamp.copyWith(
            color: colors.textMuted,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

/// A miniature of the app in the selected layout, drawn with the theme's
/// own colours, corners and avatars, so a change shows here at once.
class _LivePreview extends ConsumerWidget {
  const _LivePreview();

  static const _width = 500.0;
  static const _height = 320.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final layout = ref.watch(layoutProvider);
    final prefs = ref.watch(shellPrefsProvider);
    final backdrop = ref.watch(chatBackgroundsProvider.select((b) => b.global));
    final rich = layout == AppLayout.informationRich;

    final scene = layout == AppLayout.legacy
        ? _legacy(context)
        : _cards(context, rich: rich, prefs: prefs);

    return Container(
      key: const Key('live_preview'),
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.textHeader.withValues(alpha: 0.08)),
        ),
      ),
      child: AspectRatio(
        aspectRatio: _width / _height,
        child: FittedBox(
          child: SizedBox(
            width: _width,
            height: _height,
            child: DefaultTextStyle.merge(
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: layout == AppLayout.legacy
                        ? ColoredBox(color: colors.timelineBackground)
                        : ChatBackdropView(
                            background: backdrop,
                            base: colors.timelineBackground,
                          ),
                  ),
                  ...scene,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _cards(
    BuildContext context, {
    required bool rich,
    required ShellPrefs prefs,
  }) {
    final colors = context.colors;
    final shapes = context.shapes;
    final r = (shapes.cardRadius * 0.7).roundToDouble();
    final rowR = (shapes.cardRadius * 0.3).clamp(2.0, 99.0);
    final small = context.text.timestamp.copyWith(
      fontSize: 10,
      height: 1.3,
      color: colors.textMuted,
    );
    final bold = small.copyWith(
      fontWeight: FontWeight.w700,
      color: colors.textHeader,
    );
    Widget avatar(String name, double size) => Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(
        color: colors.avatarColorAwayFromAccent(name),
        shape: shapes.avatar(size),
      ),
    );
    Widget card(
      Key key,
      Rect at, {
      Widget? child,
      bool shown = true,
      EdgeInsets padding = EdgeInsets.zero,
      double? radius,
      Color? fill,
    }) => AnimatedPositioned(
      key: key,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: at.left,
      top: at.top,
      width: at.width,
      height: at.height,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        opacity: shown ? 1 : 0,
        child: Container(
          padding: padding,
          clipBehavior: Clip.antiAlias,
          decoration: ShapeDecoration(
            color: fill ?? colors.cardSurface,
            shape: shapes.rounded(
              radius ?? r,
              BorderSide(color: colors.cardBorder),
            ),
            shadows: const [
              BoxShadow(
                color: Color(0x59000000),
                blurRadius: 14,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );

    final liveOn = rich && prefs.showLiveNow;
    final forYouOn = rich && prefs.showForYou;
    final mediaOn = rich && prefs.showSecondSideCard;
    var bottom = 280.0;
    if (forYouOn) bottom -= 50;
    final forYouY = forYouOn ? bottom : bottom - 50;
    if (liveOn) bottom -= 50;
    final liveY = liveOn ? bottom : bottom - 50;
    final dock = rich
        ? const Rect.fromLTWH(8, 8, 34, 150)
        : const Rect.fromLTWH(8, 8, 34, 302);
    final rooms = rich
        ? Rect.fromLTWH(48, 8, 130, bottom - 14)
        : const Rect.fromLTWH(48, 8, 130, 302);

    Widget small2(
      String title,
      String tag,
      List<(String, Color)> lines,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: bold.copyWith(fontSize: 9.5))),
            Text(tag, style: small.copyWith(fontSize: 9.5)),
          ],
        ),
        for (final (line, dot) in lines)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                    style: small.copyWith(fontSize: 9),
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    Widget room(String name, {bool selected = false}) => Container(
      height: 18,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.centerLeft,
      decoration: selected
          ? ShapeDecoration(
              color: colors.textHeader.withValues(alpha: 0.10),
              shape: shapes.rounded(rowR),
            )
          : null,
      child: Text(
        name,
        style: small.copyWith(
          color: selected ? colors.textHeader : colors.textMuted,
        ),
      ),
    );

    return [
      card(
        const ValueKey('dock'),
        dock,
        padding: const EdgeInsets.only(top: 7),
        child: Column(
          children: [
            for (final (i, fill) in [
              colors.textHeader.withValues(alpha: 0.85),
              colors.textHeader.withValues(alpha: 0.12),
              colors.textHeader.withValues(alpha: 0.12),
            ].indexed)
              Container(
                width: 20,
                height: 20,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: ShapeDecoration(
                  color: fill,
                  shape: shapes.rounded(
                    6,
                    i == 0
                        ? BorderSide(color: colors.textHeader, width: 1.5)
                        : BorderSide.none,
                  ),
                ),
              ),
          ],
        ),
      ),
      card(
        const ValueKey('rooms'),
        rooms,
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Text('Hardline Dev', style: bold.copyWith(fontSize: 11)),
            ),
            room('# general', selected: true),
            room('# windows-builds'),
            room('# design-1-0'),
            const Spacer(),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 220),
              opacity: rich ? 0 : 1,
              child: Container(
                height: rich ? 0 : 26,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.cardBorder)),
                ),
                child: Row(
                  children: [
                    avatar('Kai', 14),
                    const SizedBox(width: 6),
                    Flexible(child: Text('Kai', style: bold)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      card(
        const ValueKey('user'),
        rich
            ? const Rect.fromLTWH(8, 280, 170, 30)
            : const Rect.fromLTWH(48, 280, 130, 30),
        shown: rich,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            avatar('Kai', 14),
            const SizedBox(width: 6),
            Expanded(child: Text('Kai', style: bold.copyWith(fontSize: 9.5))),
            Text('Online', style: small.copyWith(fontSize: 9.5)),
          ],
        ),
      ),
      card(
        const ValueKey('live'),
        Rect.fromLTWH(8, liveY, 170, 44),
        shown: liveOn,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: small2('Live now', '1 call', [
          ('# voice · 3 people', colors.success),
        ]),
      ),
      card(
        const ValueKey('for_you'),
        Rect.fromLTWH(8, forYouY, 170, 44),
        shown: forYouOn,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: small2('For you', '2', [
          ('Jonas replied to you', colors.avatarColorAwayFromAccent('Jonas')),
        ]),
      ),
      card(
        const ValueKey('members'),
        Rect.fromLTWH(400, 8, 90, mediaOn ? 110 : 302),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: small2('Members', '3', [
          for (final name in ['Mara', 'Jonas', 'Lena'])
            (name, colors.avatarColorAwayFromAccent(name)),
        ]),
      ),
      card(
        const ValueKey('media'),
        const Rect.fromLTWH(400, 124, 90, 186),
        shown: mediaOn,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: small2('Media', '12', [
          ('shot.png', FileTypeColors.image),
          ('build.log', FileTypeColors.log),
        ]),
      ),
      card(
        const ValueKey('bar'),
        const Rect.fromLTWH(186, 8, 208, 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('# general', style: bold.copyWith(fontSize: 11)),
        ),
      ),
      card(
        const ValueKey('composer'),
        const Rect.fromLTWH(186, 280, 208, 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('Message #general', style: small),
        ),
      ),
      Positioned(
        left: 196,
        top: 64,
        width: 190,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (name, line) in const [
              ('Mara', 'Pushed the new room list.'),
              ('Jonas', 'Building the profile version now.'),
              ('Lena', 'Calls tonight at 8?'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    avatar(name, 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: bold),
                          Text(line, style: small),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      card(
        const ValueKey('menu'),
        const Rect.fromLTWH(268, 196, 120, 74),
        radius: (shapes.cardRadius * 0.5).roundToDouble(),
        fill: colors.menuSurface,
        padding: const EdgeInsets.all(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, item) in const [
              'Mark as read',
              'Mute',
              'Room settings…',
            ].indexed)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: i == 1
                    ? BoxDecoration(
                        color: colors.menuHighlight,
                        borderRadius: BorderRadius.circular(5),
                      )
                    : null,
                child: Text(
                  item,
                  style: small.copyWith(
                    color: i == 1 ? colors.textOnAccent : colors.textHeader,
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _legacy(BuildContext context) {
    final colors = context.colors;
    final small = context.text.timestamp.copyWith(
      fontSize: 10,
      color: colors.textMuted,
    );
    final bold = small.copyWith(
      fontWeight: FontWeight.w700,
      color: colors.textHeader,
      fontSize: 11,
    );
    Widget square(Color color) => Container(
      width: 20,
      height: 20,
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return [
      Positioned.fill(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 34,
              color: colors.spaceRail,
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                children: [square(colors.accent), square(colors.listItemHover)],
              ),
            ),
            Container(
              width: 130,
              color: colors.roomSidebar,
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                    child: Text('Hardline Dev', style: bold),
                  ),
                  Container(
                    height: 18,
                    color: colors.listItemSelected,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '# general',
                      style: small.copyWith(color: colors.textHeader),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 3, 6, 0),
                    child: Text('# windows-builds', style: small),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: colors.divider)),
                    ),
                    child: Text('# general', style: bold),
                  ),
                  const Spacer(),
                  Container(
                    height: 26,
                    margin: const EdgeInsets.all(8),
                    color: colors.inputBackground,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }
}

/// A label on the left and a slider with its value; [trailing] after it.
class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.slider,
    this.labelTooltip,
    this.trailing,
  });

  final String label;
  final String? labelTooltip;
  final String value;
  final Widget slider;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget title = Text(
      label,
      style: context.text.messageBody.copyWith(color: colors.textHeader),
    );
    if (labelTooltip case final message?) {
      title = AppTooltip(message: message, child: title);
    }
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          SizedBox(
            width: 170,
            child: Align(alignment: Alignment.centerLeft, child: title),
          ),
          Expanded(child: slider),
          SizedBox(
            width: 64,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: context.text.messageBody.copyWith(color: colors.textMuted),
            ),
          ),
          if (trailing case final widget?) ...[
            const SizedBox(width: 8),
            widget,
          ],
        ],
      ),
    );
  }
}

/// A label, then a run of [_OptionChip]s.
class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 170,
        height: 30,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            style: context.text.messageBody.copyWith(
              color: context.colors.textHeader,
            ),
          ),
        ),
      ),
      Expanded(child: Wrap(spacing: 8, runSpacing: 8, children: children)),
    ],
  );
}

/// One of a few options, as a small pill with an optional picture.
class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return _Pressable(
      onTap: onTap,
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: icon == null ? 26 : 30,
        padding: EdgeInsets.fromLTRB(icon == null ? 10 : 6, 0, 10, 0),
        decoration: BoxDecoration(
          color: colors.textHeader.withValues(
            alpha: selected
                ? 0.12
                : hovered
                ? 0.08
                : 0.04,
          ),
          borderRadius: BorderRadius.circular(icon == null ? 8 : 9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon case final picture?) ...[
              picture,
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: context.text.messageBody.copyWith(
                fontSize: context.text.sized(icon == null ? 12 : 13),
                color: selected || hovered
                    ? colors.textHeader
                    : colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShapeIcon extends StatelessWidget {
  const _ShapeIcon({required this.color, required this.shape});

  final Color color;
  final ShapeBorder shape;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    height: 20,
    child: DecoratedBox(
      decoration: ShapeDecoration(color: color, shape: shape),
    ),
  );
}

/// Shape settings of a built-in theme: shown, but inert, with the way out.
class _Locked extends StatelessWidget {
  const _Locked({
    required this.locked,
    required this.child,
    this.quiet = false,
  });

  final bool locked;
  final Widget child;

  /// Without the note under it, for a second locked control nearby.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    if (!locked) return child;
    final inert = IgnorePointer(child: Opacity(opacity: 0.5, child: child));
    if (quiet) return inert;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        inert,
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(Icons.lock_outline, size: 13, color: context.colors.textMuted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Part of the theme. Duplicate a built-in theme to change it.',
                style: context.text.timestamp.copyWith(
                  color: context.colors.textMuted,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Click and hover for the hand-drawn tiles and chips on this page.
class _Pressable extends StatefulWidget {
  const _Pressable({super.key, required this.onTap, required this.builder});

  final VoidCallback onTap;
  final Widget Function(bool hovered) builder;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: widget.builder(_hovered),
    ),
  );
}
