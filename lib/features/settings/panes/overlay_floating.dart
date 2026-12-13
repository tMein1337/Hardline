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
      title: 'Overlay',
      description: 'Shows who is talking on top of a full-screen game.',
      aside: _OverlayPreview(layout: selected),
      children: [
        const SettingsLabel('Call overlay'),
        SettingsToggleRow(
          key: const Key('overlay_enabled'),
          value: prefs.enabled,
          title: 'Show the overlay during calls',
          subtitle: 'Who is talking, on top of a full-screen game.',
          onChanged: notifier.setEnabled,
        ),
        SettingsToggleRow(
          key: const Key('overlay_exclude_capture'),
          value: prefs.excludeFromCapture,
          title: 'Hide it from screen shares',
          subtitle: 'Others would see a copy of themselves.',
          onChanged: notifier.setExcludeFromCapture,
        ),
        const SizedBox(height: 8),
        Text(
          '• Games in exclusive fullscreen bypass it. Use borderless or '
          'windowed fullscreen.\n'
          '• Windows only for now.',
          style: note,
        ),
        const SizedBox(height: 22),
        const SettingsLabel('Layouts'),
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
                '${layout.name} copy',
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
              'Layout ${prefs.layouts.length + 1}',
              copyOf: prefs.layoutById(prefs.defaultLayoutId),
            );
            setState(() => _selectedId = created.id);
          },
          onAddGame: () => _addGame(selected),
        ),
        const SizedBox(height: 8),
        SettingsMore(
          key: const Key('overlay_more'),
          label: 'Size, fading and placement of "${selected.name}"',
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
        ? 'Used by ${widget.users.join(', ')}'
        : widget.isDefault
        ? 'Everything without its own layout'
        : 'No game uses it yet';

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
                  floatingInitialsOf(layout.name),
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
                          layout.name,
                          style: text.messageBody.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.textHeader,
                          ),
                        ),
                        if (widget.isDefault)
                          _SmallTag(label: 'Default', color: colors.textLink),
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
              TextButton(
                key: Key('overlay_duplicate_${layout.id}'),
                onPressed: widget.onDuplicate,
                child: const Text('Duplicate'),
              ),
              if (!widget.isDefault && widget.canDelete) ...[
                const SizedBox(width: 8),
                TextButton(
                  key: Key('overlay_delete_${layout.id}'),
                  style: TextButton.styleFrom(foregroundColor: colors.danger),
                  onPressed: widget.onDelete,
                  child: const Text('Delete'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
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
                      '+ New layout',
                      style: text.messageBody.copyWith(
                        color: colors.textHeader,
                      ),
                    ),
                  ),
                ),
                Text(
                  'Assign it to a game by its .exe name.',
                  style: text.timestamp.copyWith(color: colors.textMuted),
                ),
              ],
            ),
          ),
          TextButton(
            key: const Key('overlay_add_game'),
            onPressed: onAddGame,
            child: const Text('Add game…'),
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
      title: const Text('Add game'),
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
            Text('• Gets the layout "${widget.layout}"', style: muted),
            if (widget.suggestion.isNotEmpty)
              Text('• Filled in: the last program you were in', style: muted),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('overlay_add_game_confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Add'),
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
                'Name',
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
                child: const Text('Make default'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _Slider(
          label: 'Avatar size',
          value: layout.avatarSize,
          min: kMinOverlayAvatar,
          max: kMaxOverlayAvatar,
          format: (value) => '${value.round()} px',
          onChanged: (value) =>
              change(layout.copyWith(avatarSize: value), write: false),
          onCommit: (value) => change(layout.copyWith(avatarSize: value)),
        ),
        _Slider(
          label: 'Visible when talking',
          value: layout.activeOpacity,
          min: 0,
          max: 1,
          format: (value) =>
              value == 0 ? 'Nothing at all' : '${(value * 100).round()}%',
          onChanged: (value) =>
              change(layout.copyWith(activeOpacity: value), write: false),
          onCommit: (value) => change(layout.copyWith(activeOpacity: value)),
        ),
        _Slider(
          label: 'Visible when silent',
          value: layout.idleOpacity,
          min: 0,
          max: 1,
          format: (value) =>
              value == 0 ? 'Nothing at all' : '${(value * 100).round()}%',
          onChanged: (value) =>
              change(layout.copyWith(idleOpacity: value), write: false),
          onCommit: (value) => change(layout.copyWith(idleOpacity: value)),
        ),
        if (layout.activeOpacity == 0 || layout.idleOpacity == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              layout.activeOpacity == 0 && layout.idleOpacity == 0
                  ? 'Both at zero: the overlay never appears.'
                  : layout.activeOpacity == 0
                  ? 'At zero it stays hidden even while somebody talks.'
                  : 'At zero it vanishes once "Stay up for" has passed.',
              style: context.text.timestamp.copyWith(color: colors.warning),
            ),
          ),
        SettingsToggleRow(
          key: const Key('overlay_show_names'),
          value: layout.showNames,
          title: 'Show names',
          onChanged: (value) => change(layout.copyWith(showNames: value)),
        ),
        SettingsToggleRow(
          key: const Key('overlay_horizontal'),
          value: layout.horizontal,
          title: 'Side by side',
          inline: 'instead of one below the other',
          onChanged: (value) => change(layout.copyWith(horizontal: value)),
        ),
        const SizedBox(height: 18),
        SettingsLabel('Games · ${games.length}'),
        if (games.isEmpty)
          Text(
            isDefault
                ? '• Every game without its own layout uses this one.'
                : '• No game uses this layout yet. Add one with "Add game…".',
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
                  child: const Text('Remove'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 18),
        const SettingsLabel('Fading · all layouts'),
        _LingerCard(linger: prefs.linger),
        const SizedBox(height: 18),
        const SettingsLabel('Placement · all layouts'),
        _MonitorPicker(prefs: prefs),
        const SizedBox(height: 6),
        Text(switch (ref.watch(hotkeysProvider)[HotkeyAction.overlayEdit]) {
          final chord? => '• Drag the overlay itself: ${hotkeyLabel(chord)}',
          _ =>
            '• Drag the overlay itself. Bind '
                '"${HotkeyAction.overlayEdit.label}" in Hotkeys first.',
        }, style: note),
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
    );

    return Column(
      key: const Key('overlay_preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel('Preview · ${layout.name}'),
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
                              people: _people,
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
                      'Game, borderless fullscreen',
                      style: muted.copyWith(fontSize: context.text.sized(11)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '• Jonas is talking (ring). The overlay fades as a whole once '
          'nobody has spoken for a while.\n'
          '• Mouse clicks always go to the game, except while moving the '
          'overlay.',
          style: muted,
        ),
      ],
    );
  }
}
