// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'overlay_pane.dart';

/// The floating layouts' overlay page, after the design board: two switches,
/// the layouts as rows, and everything about one layout behind a "more" row.
///
/// A layout row is also a selector. The preview beside the page and the "more"
/// section below the list both follow it, so a layout is edited where it is
/// seen.
class _FloatingOverlay extends ConsumerStatefulWidget {
  const _FloatingOverlay();

  @override
  ConsumerState<_FloatingOverlay> createState() => _FloatingOverlayState();
}

class _FloatingOverlayState extends ConsumerState<_FloatingOverlay> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(overlayPrefsProvider);
    final notifier = ref.read(overlayPrefsProvider.notifier);
    final selected = prefs.layoutById(_selectedId ?? prefs.defaultLayoutId);
    final note = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
      height: 1.6,
    );

    return SettingsPane(
      title: l10n.overlay,
      description: l10n.showsWhoTalkingTop,
      aside: _OverlayPreview(layout: selected),
      children: [
        const _UnavailableNotice(),
        SettingsLabel(l10n.callOverlay),
        SettingsToggleRow(
          key: const Key('overlay_enabled'),
          value: prefs.enabled,
          title: l10n.showOverlayDuringCalls,
          subtitle: l10n.whoTalkingTopFull,
          onChanged: notifier.setEnabled,
        ),
        if (OverlayChannel.canExcludeFromCapture)
          SettingsToggleRow(
            key: const Key('overlay_exclude_capture'),
            value: prefs.excludeFromCapture,
            title: l10n.hideScreenShares,
            subtitle: l10n.othersWouldSeeCopy,
            onChanged: notifier.setExcludeFromCapture,
          ),
        const SizedBox(height: 8),
        Text(l10n.gamesExclusiveFullscreenBypass, style: note),
        const SizedBox(height: 22),
        SettingsLabel(l10n.layouts),
        for (final layout in prefs.layouts)
          _LayoutRow(
            key: Key('overlay_layout_${layout.id}'),
            layout: layout,
            selected: layout.id == selected.id,
            isDefault: layout.id == prefs.defaultLayoutId,
            users: prefs.executablesFor(layout.id),
            canDelete: prefs.layouts.length > 1,
            onTap: () => setState(() => _selectedId = layout.id),
            onDuplicate: () {
              final copy = notifier.addLayout(
                l10n.layoutCopy(layout.label),
                copyOf: layout,
              );
              setState(() => _selectedId = copy.id);
            },
            onDelete: () {
              notifier.removeLayout(layout.id);
              if (_selectedId == layout.id) setState(() => _selectedId = null);
            },
          ),
        _NewLayoutRow(
          onNew: () {
            final created = notifier.addLayout(
              l10n.layoutLayoutsCount(prefs.layouts.length + 1),
              copyOf: prefs.layoutById(prefs.defaultLayoutId),
            );
            setState(() => _selectedId = created.id);
          },
          onAddGame: () => _addGame(selected),
        ),
        const SizedBox(height: 8),
        SettingsMore(
          key: const Key('overlay_more'),
          label: l10n.sizeFadingPlacementName(selected.label),
          children: [
            _SelectedLayout(
              key: ValueKey(selected.id),
              layout: selected,
              prefs: prefs,
            ),
          ],
        ),
      ],
    );
  }

  /// Points a game at the selected layout. Offers whatever was in front last,
  /// which on the way back from a game is the game.
  Future<void> _addGame(OverlayLayout layout) async {
    final last = ref.read(overlayControllerProvider).foregroundExecutable;
    final exe = await showDialog<String>(
      context: context,
      builder: (_) => _AddGameDialog(layout: layout.name, suggestion: last),
    );
    if (exe == null || exe.trim().isEmpty) return;
    ref.read(overlayPrefsProvider.notifier).assign(exe.trim(), layout.id);
  }
}

class _LayoutRow extends StatefulWidget {
  const _LayoutRow({
    super.key,
    required this.layout,
    required this.selected,
    required this.isDefault,
    required this.users,
    required this.canDelete,
    required this.onTap,
    required this.onDuplicate,
    required this.onDelete,
  });

  final OverlayLayout layout;
  final bool selected;
  final bool isDefault;
  final List<String> users;
  final bool canDelete;
  final VoidCallback onTap;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  State<_LayoutRow> createState() => _LayoutRowState();
}

class _LayoutRowState extends State<_LayoutRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final layout = widget.layout;
    final fill = widget.selected
        ? 0.06
        : _hovered
        ? 0.035
        : 0.0;
    final sub = widget.users.isNotEmpty
        ? l10n.usedUsers(widget.users.join(', '))
        : widget.isDefault
        ? l10n.everythingWithoutOwnLayout
        : l10n.noGameUsesYet;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: fill),
            shape: context.shapes.rounded(10),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: widget.isDefault
                      ? colors.accent
                      : colors.textHeader.withValues(alpha: 0.1),
                  shape: context.shapes.rounded(10),
                ),
                child: Text(
                  floatingInitialsOf(layout.label),
                  style: text.buttonLabel.copyWith(
                    fontSize: text.sized(12),
                    fontWeight: FontWeight.w700,
                    color: widget.isDefault
                        ? colors.textOnAccent
                        : colors.textHeader,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          layout.label,
                          style: text.messageBody.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.textHeader,
                          ),
                        ),
                        if (widget.isDefault)
                          _SmallTag(
                            label: l10n.defaultLabel,
                            color: colors.textLink,
                          ),
                      ],
                    ),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.timestamp.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _MoveOverlayButton(layoutId: layout.id),
              const SizedBox(width: 6),
              TextButton(
                key: Key('overlay_duplicate_${layout.id}'),
                style: _compactButton(context),
                onPressed: widget.onDuplicate,
                child: Text(l10n.duplicate),
              ),
              if (!widget.isDefault && widget.canDelete) ...[
                const SizedBox(width: 6),
                TextButton(
                  key: Key('overlay_delete_${layout.id}'),
                  style: _compactButton(context, foreground: colors.danger),
                  onPressed: widget.onDelete,
                  child: Text(l10n.delete),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A compact neutral button, for actions inside a row or a card.
///
/// 26 high with a faint fill, so a row of them reads as secondary next to the
/// one accent button a page may have.
ButtonStyle _compactButton(BuildContext context, {Color? foreground}) {
  final colors = context.colors;
  return TextButton.styleFrom(
    foregroundColor: foreground ?? colors.textHeader,
    backgroundColor: colors.textHeader.withValues(alpha: 0.06),
    disabledForegroundColor: colors.textMuted,
    disabledBackgroundColor: colors.textHeader.withValues(alpha: 0.03),
    minimumSize: const Size(0, 26),
    fixedSize: const Size.fromHeight(26),
    padding: const EdgeInsets.symmetric(horizontal: 10),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    textStyle: context.text.buttonLabel.copyWith(
      fontSize: context.text.sized(12),
      fontWeight: FontWeight.w600,
    ),
  );
}

class _SmallTag extends StatelessWidget {
  const _SmallTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: context.text.timestamp.copyWith(
        fontSize: context.text.sized(11),
        fontWeight: FontWeight.w600,
        color: color,
      ),
    ),
  );
}

class _NewLayoutRow extends StatelessWidget {
  const _NewLayoutRow({required this.onNew, required this.onAddGame});

  final VoidCallback onNew;
  final VoidCallback onAddGame;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    key: const Key('overlay_new_layout'),
                    onTap: onNew,
                    child: Text(
                      l10n.newLayout,
                      style: text.messageBody.copyWith(
                        color: colors.textHeader,
                      ),
                    ),
                  ),
                ),
                Text(
                  l10n.assignGameExeName,
                  style: text.timestamp.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
          TextButton(
            key: const Key('overlay_add_game'),
            onPressed: onAddGame,
            child: Text(l10n.addGame),
          ),
        ],
      ),
    );
  }
}

class _AddGameDialog extends StatefulWidget {
  const _AddGameDialog({required this.layout, required this.suggestion});

  final String layout;
  final String suggestion;

  @override
  State<_AddGameDialog> createState() => _AddGameDialogState();
}

class _AddGameDialogState extends State<_AddGameDialog> {
  late final _controller = TextEditingController(text: widget.suggestion);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.text.timestamp.copyWith(
      color: context.colors.textMuted,
    );
    return AlertDialog(
      title: Text(l10n.addGame2),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('overlay_add_game_field'),
              controller: _controller,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'game.exe'),
              onSubmitted: (value) => Navigator.of(context).pop(value),
            ),
            const SizedBox(height: 8),
            Text(l10n.getsLayoutLayout(widget.layout), style: muted),
            if (widget.suggestion.isNotEmpty)
              Text(l10n.filledLastProgramWere, style: muted),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('overlay_add_game_confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(l10n.add),
        ),
      ],
    );
  }
}

/// Everything about the selected layout, plus the two settings every layout
/// shares (fading and the monitor).
class _SelectedLayout extends ConsumerWidget {
  const _SelectedLayout({super.key, required this.layout, required this.prefs});

  final OverlayLayout layout;
  final OverlayPrefsState prefs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final notifier = ref.read(overlayPrefsProvider.notifier);
    final isDefault = prefs.defaultLayoutId == layout.id;
    final games = prefs.executablesFor(layout.id);
    final note = context.text.timestamp.copyWith(
      color: colors.textMuted,
      height: 1.6,
    );

    void change(OverlayLayout next, {bool write = true}) {
      notifier.updateLayout(next, write: write);
      // See `_LayoutList`: handed the layout, because the write only reaches
      // the controller a rebuild later.
      if (write) ref.read(overlayControllerProvider).applyLayoutNow(next);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            SizedBox(
              width: 150,
              child: Text(
                l10n.name,
                style: context.text.subtitle.copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 240,
              child: TextFormField(
                key: const Key('overlay_layout_name'),
                initialValue: layout.name,
                style: context.text.subtitle.copyWith(
                  color: colors.textPrimary,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                onChanged: (value) =>
                    change(layout.copyWith(name: value), write: false),
                onFieldSubmitted: (value) =>
                    change(layout.copyWith(name: value)),
              ),
            ),
            const Spacer(),
            if (!isDefault)
              TextButton(
                key: const Key('overlay_make_default'),
                onPressed: () => notifier.setDefaultLayout(layout.id),
                child: Text(l10n.makeDefault),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _Slider(
          label: l10n.avatarSize,
          value: layout.avatarSize,
          min: kMinOverlayAvatar,
          max: kMaxOverlayAvatar,
          format: (value) => '${value.round()} px',
          onChanged: (value) =>
              change(layout.copyWith(avatarSize: value), write: false),
          onCommit: (value) => change(layout.copyWith(avatarSize: value)),
        ),
        _Slider(
          label: l10n.visibleWhenTalking,
          value: layout.activeOpacity,
          min: 0,
          max: 1,
          format: (value) =>
              value == 0 ? l10n.nothingAll : '${(value * 100).round()}%',
          onChanged: (value) =>
              change(layout.copyWith(activeOpacity: value), write: false),
          onCommit: (value) => change(layout.copyWith(activeOpacity: value)),
        ),
        _Slider(
          label: l10n.visibleWhenSilent,
          value: layout.idleOpacity,
          min: 0,
          max: 1,
          format: (value) =>
              value == 0 ? l10n.nothingAll : '${(value * 100).round()}%',
          onChanged: (value) =>
              change(layout.copyWith(idleOpacity: value), write: false),
          onCommit: (value) => change(layout.copyWith(idleOpacity: value)),
        ),
        if (layout.activeOpacity == 0 || layout.idleOpacity == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              layout.activeOpacity == 0 && layout.idleOpacity == 0
                  ? l10n.bothZeroOverlayNever
                  : layout.activeOpacity == 0
                  ? l10n.zeroStaysHiddenEven
                  : l10n.zeroVanishesOnceStay,
              style: context.text.timestamp.copyWith(color: colors.warning),
            ),
          ),
        if (OverlayChannel.hasVideo)
          _VideoSettings(layout: layout, onChanged: change),
        SettingsToggleRow(
          key: const Key('overlay_show_names'),
          value: layout.showNames,
          title: l10n.showNames,
          onChanged: (value) => change(layout.copyWith(showNames: value)),
        ),
        SettingsToggleRow(
          key: const Key('overlay_horizontal'),
          value: layout.horizontal,
          title: l10n.sideSide,
          inline: l10n.insteadOneBelowOther,
          onChanged: (value) => change(layout.copyWith(horizontal: value)),
        ),
        const SizedBox(height: 18),
        SettingsLabel(l10n.gamesGamesCount(games.length)),
        if (games.isEmpty)
          Text(
            isDefault ? l10n.everyGameWithoutOwn : l10n.noGameUsesLayout,
            style: note,
          ),
        for (final exe in games)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    exe,
                    style: context.text.subtitle.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                TextButton(
                  key: Key('overlay_unassign_$exe'),
                  onPressed: () => notifier.unassign(exe),
                  child: Text(l10n.remove),
                ),
              ],
            ),
          ),
        const SizedBox(height: 18),
        SettingsLabel(l10n.fadingAllLayouts),
        _LingerCard(linger: prefs.linger),
        const SizedBox(height: 18),
        SettingsLabel(l10n.placementAllLayouts),
        _MonitorPicker(prefs: prefs),
        const SizedBox(height: 6),
        Text(l10n.positionMoveDragDone, style: note),
      ],
    );
  }
}

/// The selected layout over a stand-in game, drawn by the overlay's own
/// widget so the preview cannot disagree with the real thing.
class _OverlayPreview extends ConsumerWidget {
  const _OverlayPreview({required this.layout});

  final OverlayLayout layout;

  /// The pretend monitor the HUD is laid out on before it is scaled down.
  static const _monitor = Size(760, 475);

  static const _people = [
    OverlayPerson(userId: 'jonas', name: 'Jonas', avatar: null),
    OverlayPerson(userId: 'lena', name: 'Lena', avatar: null),
    OverlayPerson(userId: 'mara', name: 'Mara', avatar: null),
  ];

  /// [_people], with a camera for the first one when the layout shows video.
  static List<OverlayPerson> _peopleFor(OverlayLayout layout) => [
    if (!layout.showsVideo)
      _people.first
    else
      _people.first.withVideos(const [OverlayVideo.placeholder]),
    ..._people.skip(1),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final muted = context.text.timestamp.copyWith(
      color: colors.textMuted,
      height: 1.6,
    );
    final palette = OverlayPalette(
      speakingRing: colors.voiceSpeakingRing.toARGB32(),
      text: colors.textPrimary.toARGB32(),
      plate: colors.floatingSurface.toARGB32(),
      accent: colors.accent.toARGB32(),
      onAccent: colors.textOnAccent.toARGB32(),
      quietRing: colors.textMuted.toARGB32() | 0xFF000000,
      danger: colors.voiceControlDanger.toARGB32() | 0xFF000000,
    );

    return Column(
      key: const Key('overlay_preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(l10n.previewLayout(layout.label)),
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(
            aspectRatio: _monitor.width / _monitor.height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: colors.textHeader.withValues(alpha: 0.06),
                ),
                gradient: RadialGradient(
                  center: const Alignment(0.4, 0.2),
                  radius: 1.1,
                  colors: [
                    colors.accent.withValues(alpha: 0.18),
                    colors.textLink.withValues(alpha: 0.10),
                    colors.timelineBackground,
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: SizedBox.fromSize(
                        size: _monitor,
                        child: Opacity(
                          opacity: layout.activeOpacity.clamp(0.0, 1.0),
                          child: OverlayHud(
                            snapshot: OverlaySnapshot(
                              people: _peopleFor(layout),
                              layout: layout,
                              palette: palette,
                              editing: false,
                            ),
                            speaking: const {'jonas'},
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 12,
                    bottom: 8,
                    child: Text(
                      l10n.gameBorderlessFullscreen,
                      style: muted.copyWith(fontSize: context.text.sized(11)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(l10n.jonasTalkingRingOverlay, style: muted),
      ],
    );
  }
}
