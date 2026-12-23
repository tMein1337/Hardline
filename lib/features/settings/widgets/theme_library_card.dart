// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/app_tooltip.dart';
import '../../../theme/color_slots.dart';
import '../../../theme/theme_context.dart';
import '../../../theme/theme_controller.dart';
import '../../../theme/theme_entry.dart';
import '../../../theme/theme_file_io.dart';
import '../../../theme/theme_library.dart';
import '../sync/settings_sync_ui.dart';
import '../sync/sync_items.dart';
import 'settings_layout.dart';
import 'text_prompt.dart';
import '../../../l10n/l10n.dart';

/// The theme list: one row per theme, with everything that can be done to one.
///
/// Actions are inline icon buttons rather than an overflow menu, because this
/// app has no popup menus anywhere — a `PopupMenuButton` arrives with Material's
/// own colour scheme rather than the palette, the same problem
/// `SettingsChoice` exists to avoid for segmented buttons.
class ThemeLibraryCard extends ConsumerWidget {
  const ThemeLibraryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(themeLibraryProvider);
    final activeId = ref.watch(
      themeControllerProvider.select((state) => state.presetId),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: SettingsLabel(l10n.themes)),
            TextButton.icon(
              onPressed: () => _import(context, ref),
              icon: const Icon(Icons.file_open_outlined, size: 16),
              label: Text(l10n.importLabel),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: () => _create(context, ref),
              icon: const Icon(Icons.add, size: 16),
              label: Text(l10n.newTheme),
            ),
          ],
        ),
        SettingsCard(
          padding: const EdgeInsets.all(6),
          child: Column(
            children: [
              for (final entry in library.entries)
                _ThemeRow(entry: entry, active: entry.id == activeId),
            ],
          ),
        ),
      ],
    );
  }

  static Future<void> _create(BuildContext context, WidgetRef ref) =>
      createTheme(context, ref);

  static Future<void> _import(BuildContext context, WidgetRef ref) =>
      importThemeFile(context, ref);
}

/// Duplicates the active theme under a name the user gives.
///
/// A copy rather than a blank palette: an "empty" theme would be sixty
/// magenta slots and hours of work before it was usable, whereas every real
/// theme starts life as a small change to one that already works.
Future<void> createTheme(BuildContext context, WidgetRef ref) async {
  // The settings page behind the dialog can go away while it is open, for
  // instance when the web app changes to its phone layout, and [ref] with it.
  final container = ProviderScope.containerOf(context, listen: false);
  final library = container.read(themeLibraryProvider);
  final source =
      library.byId(container.read(themeControllerProvider).presetId) ??
      library.entries.firstOrNull;
  if (source == null) return;

  final name = await promptForText(
    context,
    title: l10n.newTheme,
    description: l10n.startsCopyNameEvery(source.name),
    hint: l10n.themeName,
    initial: library.uniqueName('${source.name} (copy)'),
    confirmLabel: l10n.create,
    validate: (name) => _nameError(container, name),
  );
  if (name == null) return;

  final controller = container.read(themeLibraryProvider.notifier);
  final id = controller.duplicate(source.id);
  await controller.rename(id, name);
  await container.read(themeControllerProvider.notifier).setPreset(id);
}

/// Reads a theme file and selects what it held.
Future<void> importThemeFile(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final ThemeEntry? imported;
  try {
    imported = await importTheme();
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(describeThemeFileError(error))),
    );
    return;
  }
  // A cancelled dialog is not an error and says nothing.
  if (imported == null) return;

  final id = ref.read(themeLibraryProvider.notifier).add(imported);
  await ref.read(themeControllerProvider.notifier).setPreset(id);
  // Read back rather than trusting `imported.name`: `add` renames on a
  // collision, and the message must say what is actually in the list.
  final stored = ref.read(themeLibraryProvider).byId(id);
  messenger.showSnackBar(
    SnackBar(content: Text(l10n.importedName2(stored?.name ?? imported.name))),
  );
}

class _ThemeRow extends ConsumerWidget {
  const _ThemeRow({required this.entry, required this.active});

  final ThemeEntry entry;
  final bool active;

  /// Built-in themes are fixed: they can be duplicated and exported, never
  /// renamed, edited or deleted. Always being there is what makes them a safe
  /// place to go back to.
  bool get _builtIn => entry.isSeeded;

  /// The five slots that tell two themes apart at a glance: the three surfaces
  /// stacked left to right as they are on screen, then the accent and the text.
  static const _previewSlots = [
    ColorSlot.spaceRail,
    ColorSlot.roomSidebar,
    ColorSlot.timelineBackground,
    ColorSlot.accent,
    ColorSlot.textPrimary,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final radius = BorderRadius.circular(context.metrics.rowRadius);
    final preview = entry.toColors();

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? colors.listItemSelected : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: active
              ? null
              : () => ref
                    .read(themeControllerProvider.notifier)
                    .setPreset(entry.id),
          borderRadius: radius,
          hoverColor: colors.listItemHover,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
            child: Row(
              children: [
                Icon(
                  active
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: active ? colors.accent : colors.textFaint,
                ),
                const SizedBox(width: 10),
                if (_builtIn) ...[
                  AppTooltip(
                    message: l10n.builtDuplicateMakeChanges,
                    child: Icon(
                      Icons.lock_outline,
                      size: 14,
                      color: colors.textFaint,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    entry.name,
                    style: active
                        ? context.text.channelNameActive
                        : context.text.channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                for (final slot in _previewSlots) ...[
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: preview.slot(slot),
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.dividerStrong),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                const SizedBox(width: 8),
                if (!_builtIn)
                  _Action(
                    icon: Icons.drive_file_rename_outline,
                    tooltip: l10n.rename2,
                    onPressed: () => _rename(context, ref),
                  ),
                _Action(
                  icon: Icons.content_copy_outlined,
                  tooltip: l10n.duplicate,
                  onPressed: () => _duplicate(ref),
                ),
                _Action(
                  icon: Icons.save_alt,
                  tooltip: l10n.exportFile,
                  onPressed: () => _export(context),
                ),
                if (!_builtIn)
                  _Action(
                    icon: Icons.delete_outline,
                    tooltip: l10n.delete,
                    color: colors.danger,
                    onPressed: () => _delete(context, ref),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) =>
      renameTheme(context, ref, entry);

  Future<void> _duplicate(WidgetRef ref) => duplicateTheme(ref, entry);

  Future<void> _export(BuildContext context) => exportThemeFile(context, entry);

  Future<void> _delete(BuildContext context, WidgetRef ref) =>
      deleteTheme(context, ref, entry);
}

/// What is wrong with [name] for a theme, or null if it can be used.
///
/// The library would put a number behind a taken name instead of refusing it,
/// which is right for an import but not for a name somebody just typed.
String? _nameError(
  ProviderContainer container,
  String name, {
  String? exceptId,
}) {
  if (name.isEmpty) return l10n.themeNameEmpty;
  final library = container.read(themeLibraryProvider);
  return library.isNameTaken(name, exceptId: exceptId)
      ? l10n.themeNameTaken
      : null;
}

Future<void> renameTheme(
  BuildContext context,
  WidgetRef ref,
  ThemeEntry entry,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final name = await promptForText(
    context,
    title: l10n.renameTheme,
    initial: entry.name,
    hint: l10n.themeName,
    confirmLabel: l10n.rename2,
    validate: (name) => _nameError(container, name, exceptId: entry.id),
  );
  if (name == null) return;
  await container.read(themeLibraryProvider.notifier).rename(entry.id, name);
}

/// Switches to the copy, so the next colour change lands in it.
///
/// Duplicating and then editing the original by mistake is the trap this
/// avoids, and it is silent when it happens — the theme you meant to protect
/// is the one that changes.
Future<void> duplicateTheme(WidgetRef ref, ThemeEntry entry) async {
  final id = ref.read(themeLibraryProvider.notifier).duplicate(entry.id);
  await ref.read(themeControllerProvider.notifier).setPreset(id);
}

Future<void> exportThemeFile(BuildContext context, ThemeEntry entry) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final path = await exportTheme(entry);
    if (path == null) return;
    messenger.showSnackBar(SnackBar(content: Text(l10n.savedPath(path))));
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(describeThemeFileError(error))),
    );
  }
}

Future<void> deleteTheme(
  BuildContext context,
  WidgetRef ref,
  ThemeEntry entry,
) async {
  final colors = context.colors;
  final synced = isSynced(ref, SyncGroup.appearance);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(l10n.deleteName2(entry.name), style: context.text.title),
      content: Text(
        [
          l10n.coloursLostUnlessHave,
          if (synced) l10n.deletedElsewhereToo,
        ].join(' '),
        style: context.text.subtitle,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.delete, style: TextStyle(color: colors.danger)),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  // Work out where to land *before* removing, while the neighbour is still
  // findable. Deleting the active theme would otherwise leave `presetId`
  // naming nothing, which renders as the fallback palette with no row
  // selected — the app looks like it lost the setting rather than the theme.
  final library = ref.read(themeLibraryProvider);
  final index = library.indexOf(entry.id);
  final neighbour = index + 1 < library.entries.length
      ? library.entries[index + 1]
      : library.entries[index - 1];
  final wasActive = ref.read(themeControllerProvider).presetId == entry.id;

  await ref.read(themeLibraryProvider.notifier).remove(entry.id);
  if (wasActive) {
    await ref.read(themeControllerProvider.notifier).setPreset(neighbour.id);
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return IconButton(
      icon: Icon(icon, size: 18),
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
      color: color ?? colors.textMuted,
      disabledColor: colors.textFaint.withValues(alpha: 0.4),
    );
  }
}
