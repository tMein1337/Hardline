// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/setting_stored.dart';
import '../core/providers/injected_providers.dart';
import 'color_slots.dart';
import 'palettes.dart';
import 'theme_entry.dart';
import 'theme_shape.dart';

const _prefsKey = 'theme_library_v1';

/// Every theme the user has, and the only thing allowed to change one.
///
/// Follows `AccountRegistry` exactly: a synchronous read from the preferences
/// injected in `main()`, so the first frame is already correctly themed, and a
/// `_persist` that sets state before writing so a repaint never waits on disk.
///
/// Which theme is *active* is not here — `AppThemeState.presetId` already held
/// that and still does, so there is one answer to that question rather than two
/// that can disagree.
class ThemeLibrary extends Notifier<ThemeLibraryState> {
  /// Built-in ids whose edited contents were moved to a copy when the library
  /// was loaded, mapped to the copy's id. See [lockBuiltIns].
  ///
  /// Taken once by `ThemeController` ([takeMovedOnLoad]), so that somebody
  /// who had edited "Dark" and had it selected is still looking at their edit
  /// afterwards.
  Map<String, String> movedOnLoad = const {};

  /// Whether [takeMovedOnLoad] has already answered for this load.
  bool _movedTaken = false;

  /// [movedOnLoad] the first time it is asked for after a load, empty after.
  ///
  /// `ThemeController` rebuilds whenever the library changes; answered again
  /// then, a user who has since picked the original built-in on purpose would
  /// be switched back to the copy at their next edit anywhere in the library.
  Map<String, String> takeMovedOnLoad() {
    if (_movedTaken) return const {};
    _movedTaken = true;
    return movedOnLoad;
  }

  @override
  ThemeLibraryState build() {
    movedOnLoad = const {};
    _movedTaken = false;
    final prefs = ref.watch(prefsProvider);
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return ThemeLibraryState.seeded();

    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final stored = ThemeLibraryState.fromJson(json);
      // An empty list is as unusable as a corrupt one: with no themes there is
      // nothing to select, nothing to edit, and nothing to duplicate from.
      if (stored.isEmpty) return ThemeLibraryState.seeded();

      // The mention bar slot is gone, so only the raw JSON still has it.
      final bars = _formerBars(json);
      var (locked, moved) = lockBuiltIns(stored, bars: bars);
      final version = json['version'];
      final old = version is! int || version < ThemeLibraryState.version;
      // Once, on the first load of a library saved before the change: a wash
      // somebody sets afterwards, even to an old value, is theirs.
      if (old) {
        locked = refreshMentionWashes(
          locked,
          bars: {
            for (final MapEntry(key: id, value: bar) in bars.entries)
              moved[id] ?? id: bar,
          },
        );
      }
      if (old || moved.isNotEmpty || locked != stored) {
        movedOnLoad = moved;
        unawaited(prefs.setString(_prefsKey, jsonEncode(locked.toJson())));
      }
      return locked;
    } catch (error, stack) {
      // A corrupt or hand-edited library must never prevent startup, and
      // re-seeding at least leaves the app usable and recognisable.
      debugPrint('Ignoring unreadable theme library: $error\n$stack');
      return ThemeLibraryState.seeded();
    }
  }

  /// Adds [entry] at the end, renaming it if the name is taken.
  /// Returns the id it was stored under.
  /// The id is returned rather than awaited because every caller's next act is
  /// to select the new theme, which cannot wait for a disk write.
  String add(ThemeEntry entry) {
    final named = entry.copyWith(name: state.uniqueName(entry.name));
    unawaited(_persist(state.copyWith(entries: [...state.entries, named])));
    return named.id;
  }

  /// An independent copy of [id], inserted directly below it.
  ///
  /// Copies every slot and the avatar ramp verbatim — see [ThemeEntry.copyAs],
  /// which rebuilds both rather than sharing them. Applying the copy is
  /// pixel-identical to applying the original, which is what makes duplicating
  /// the safe way to experiment on a theme instead of editing it.
  ///
  /// The copy is never seeded: it gets a generated id, so the original stays
  /// revertible and restorable while the copy is freely editable.
  ///
  /// Returns the new id so the caller can switch to it. Editing the original by
  /// mistake, having meant to edit the copy, is the obvious trap here.
  String duplicate(String id) {
    final source = state.byId(id);
    if (source == null) return id;

    final copy = source.copyAs(
      id: generateThemeId(),
      name: state.uniqueName('${source.name} (copy)'),
    );

    final entries = [...state.entries];
    entries.insert(state.indexOf(id) + 1, copy);
    unawaited(_persist(state.copyWith(entries: entries)));
    return copy.id;
  }

  Future<void> rename(String id, String name) => _updateOwn(
    id,
    (entry) => entry.copyWith(name: state.uniqueName(name, exceptId: id)),
  );

  /// Sets one slot of one theme.
  ///
  /// [commit] false while a colour slider is being dragged: state updates so
  /// the app recolors under the pointer, but the write waits for the release.
  /// The same deliberate exception `ThemeController.setTooltipDelay` and
  /// `VoicePrefsController` make, and for the same reason — every frame would
  /// otherwise be a separate write of a value nobody has settled on.
  Future<void> setSlot(
    String id,
    String slot,
    Color color, {
    bool commit = true,
  }) => _updateOwn(
    id,
    (entry) => entry.copyWith(colors: {slot: color.toARGB32()}),
    write: commit,
  );

  /// Sets several slots of one theme in one write (the Simple colour view).
  Future<void> setSlots(String id, Map<String, Color> colors) => _updateOwn(
    id,
    (entry) => entry.copyWith(
      colors: {
        for (final MapEntry(:key, :value) in colors.entries)
          key: value.toARGB32(),
      },
    ),
  );

  /// Lets an inherited slot (see [ColorSlot.inherited]) follow its parents
  /// again. A no-op for any other slot, and for a built-in theme.
  Future<void> inheritSlot(String id, String slot) =>
      _updateOwn(id, (entry) => entry.withoutColor(slot));

  /// Sets the corners, card background and avatars of one theme.
  ///
  /// [commit] false while the radius slider is dragged, as for [setSlot].
  Future<void> setShape(String id, ThemeShape shape, {bool commit = true}) =>
      _updateOwn(id, (entry) => entry.copyWith(shape: shape), write: commit);

  /// Removes a theme. A no-op for the last one, and for a built-in.
  ///
  /// The library is never allowed to empty: `presetId` would then name nothing,
  /// and while `AppPalettes.byId` falls back to dark rather than crashing,
  /// the appearance pane would offer an empty list and no way out of it. The
  /// pane disables the action too — this is the backstop, not the message.
  Future<void> remove(String id) {
    if (state.entries.length <= 1) return Future.value();
    if (AppPalettes.byIdMap.containsKey(id)) return Future.value();
    return _persist(
      state.copyWith(
        entries: [
          for (final entry in state.entries)
            if (entry.id != id) entry,
        ],
      ),
    );
  }

  /// [_update] for a theme the user owns. Built-in themes are never changed in
  /// place, colours and shape alike: the way to change one is to duplicate it.
  Future<void> _updateOwn(
    String id,
    ThemeEntry Function(ThemeEntry) change, {
    bool write = true,
  }) {
    if (AppPalettes.byIdMap.containsKey(id)) return Future.value();
    return _update(id, change, write: write);
  }

  Future<void> _update(
    String id,
    ThemeEntry Function(ThemeEntry) change, {
    bool write = true,
  }) {
    final existing = state.byId(id);
    if (existing == null) return Future.value();

    final next = change(existing);
    if (next == existing) return Future.value();

    // Mapped in place rather than removed and re-added: a theme must not jump
    // to the bottom of the list because one of its colours was changed.
    return _persist(
      state.copyWith(
        entries: [
          for (final entry in state.entries) entry.id == id ? next : entry,
        ],
      ),
      write: write,
    );
  }

  /// [write] false defers the disk write to the caller's next committing call,
  /// which is what a dragged colour slider relies on.
  Future<void> _persist(ThemeLibraryState next, {bool write = true}) async {
    // Set state first so the repaint is immediate; the write can lag a frame.
    state = next;
    if (!write) return;
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, jsonEncode(next.toJson()));
    settingStored.value++;
  }
}

/// The mention bar colour each stored theme had, by the id it loads as.
Map<String, int> _formerBars(Map<String, Object?> json) {
  final bars = <String, int>{};
  final entries = json['entries'];
  if (entries is! List) return bars;
  for (final entry in entries) {
    if (entry case {'id': final String id, 'colors': final Map colors}) {
      if (colors['mentionBar'] case final int bar) {
        bars[migratePresetId(id)] = bar;
      }
    }
  }
  return bars;
}

final themeLibraryProvider = NotifierProvider<ThemeLibrary, ThemeLibraryState>(
  ThemeLibrary.new,
);

/// [library] with every built-in theme present and exactly as shipped.
///
/// Built-ins used to be ordinary, editable, deletable entries. Now they are
/// fixed, so on the first load after that change an edited built-in is turned
/// into a theme of the user's own, right below the original, and a deleted one
/// comes back. Nothing anybody made is lost: the second value maps each
/// built-in id whose edits moved to the id they moved to.
///
/// [bars] are the mention bar colours from a library saved before that slot
/// went (see `_formerBars`): a built-in whose bar was changed from its accent
/// was edited too, even though nothing else shows it.
(ThemeLibraryState, Map<String, String>) lockBuiltIns(
  ThemeLibraryState library, {
  Map<String, int> bars = const {},
}) {
  final seeded = ThemeLibraryState.seeded();
  final moved = <String, String>{};
  var working = library;
  final entries = <ThemeEntry>[];

  for (final entry in library.entries) {
    final pristine = seeded.byId(entry.id);
    final bar = bars[entry.id];
    if (pristine == null ||
        (_asShipped(entry, pristine) &&
            (bar == null || bar == pristine.toColors().accent.toARGB32()))) {
      // Stored as shipped by this or an earlier version: take today's colours.
      entries.add(pristine ?? entry);
      continue;
    }
    // Edited. The copy keeps a renamed built-in's new name; otherwise it says
    // what it is, so the two rows in the list can be told apart.
    final copy = entry.copyAs(
      id: generateThemeId(),
      name: working.uniqueName(
        entry.name == pristine.name ? '${entry.name} (edited)' : entry.name,
      ),
    );
    moved[entry.id] = copy.id;
    entries
      ..add(pristine)
      ..add(copy);
    working = working.copyWith(entries: [...working.entries, copy]);
  }

  // A missing built-in goes right after the built-in before it, so one that
  // shipped after the library was saved joins the others at the top rather
  // than landing below the user's own themes.
  String? previous;
  for (final id in AppPalettes.byIdMap.keys) {
    if (!entries.any((e) => e.id == id)) {
      final after = previous == null
          ? -1
          : entries.indexWhere((e) => e.id == previous);
      entries.insert(after + 1, seeded.byId(id)!);
    }
    previous = id;
  }

  return (library.copyWith(entries: entries), moved);
}

/// [library] with a new mention wash on every theme of the user's own that
/// still has the wash of a built-in theme as an earlier version shipped it.
///
/// That wash was drawn beside a bar and is too faint to mark a mention on its
/// own. A theme still carrying it unchanged was never given a mention wash of
/// its own, so it now follows its accent and background like a built-in
/// (see [ColorSlot.inherited]); one whose mention bar ([bars], by theme id)
/// had a colour other than the accent keeps that colour as its wash. A wash
/// somebody chose is left alone.
ThemeLibraryState refreshMentionWashes(
  ThemeLibraryState library, {
  Map<String, int> bars = const {},
}) => library.copyWith(
  entries: [
    for (final entry in library.entries)
      withNewMentionWash(entry, bar: bars[entry.id]),
  ],
);

/// [entry] with a new mention wash if it still has an earlier built-in wash;
/// see [refreshMentionWashes]. Also used for a theme file written before the
/// change, which still names its [bar].
ThemeEntry withNewMentionWash(ThemeEntry entry, {int? bar}) {
  if (AppPalettes.byIdMap.containsKey(entry.id)) return entry;
  final colors = entry.colors;
  for (final MapEntry(key: id, value: formers) in formerBuiltInColors.entries) {
    final now = AppPalettes.byIdMap[id]!;
    for (final former in formers) {
      if (colors[ColorSlot.mentionBackground] !=
              former[ColorSlot.mentionBackground] ||
          colors[ColorSlot.mentionHoverBackground] !=
              former[ColorSlot.mentionHoverBackground]) {
        continue;
      }
      // Whatever else changed with the wash (Day's link colour, darkened to
      // stay readable on it) moves along where it is still the old one.
      var next = entry.copyWith(
        colors: {
          for (final MapEntry(key: slot, value: old) in former.entries)
            if (!ColorSlot.isInherited(slot) && colors[slot] == old)
              slot: now.slot(slot).toARGB32(),
        },
      );
      return _followOrBar(
        next
            .withoutColor(ColorSlot.mentionBackground)
            .withoutColor(ColorSlot.mentionHoverBackground),
        bar,
      );
    }
  }
  // Any other wash that barely differs from the timeline was
  // leaning on the bar, too: alone it would hide mentions.
  if (bar != null && _faint(entry.toColors())) {
    return _followOrBar(
      entry
          .withoutColor(ColorSlot.mentionBackground)
          .withoutColor(ColorSlot.mentionHoverBackground),
      bar,
    );
  }
  return entry;
}

/// [entry], whose wash follows the accent, with a wash from its former [bar]
/// instead where that bar had a colour of its own.
ThemeEntry _followOrBar(ThemeEntry entry, int? bar) {
  final palette = entry.toColors();
  if (bar == null || bar == palette.accent.toARGB32()) return entry;
  final wash = mentionWash(Color(bar), palette.timelineBackground);
  return entry.copyWith(
    colors: {
      ColorSlot.mentionBackground: wash.rest.toARGB32(),
      ColorSlot.mentionHoverBackground: wash.hover.toARGB32(),
    },
  );
}

/// Whether [palette]'s resting mention wash is too close to its timeline to
/// see without a bar beside it. Such a wash is replaced on the one load after
/// the update even if it was picked on purpose: next to the bar it was a
/// subtle extra, alone it would hide mentions. The faintest built-in wash before 1.0 was
/// about 17 apart in RGB; today's are 25 and more.
bool _faint(AppPalette palette) {
  final b = palette.timelineBackground;
  // As drawn: a translucent wash is only as far from the timeline as it shows.
  final a = Color.alphaBlend(palette.mentionBackground, b);
  double d(double x, double y) => (x - y) * 255;
  final distance =
      d(a.r, b.r) * d(a.r, b.r) +
      d(a.g, b.g) * d(a.g, b.g) +
      d(a.b, b.b) * d(a.b, b.b);
  return distance < 20 * 20;
}

/// Whether [entry] is the built-in [pristine] as this version ships it, or as
/// an earlier version shipped it.
///
/// A stored built-in keeps the colours it was saved with, so without the
/// second test every built-in whose colours change in an update would look
/// edited and be split into an "(edited)" copy with the old colours.
bool _asShipped(ThemeEntry entry, ThemeEntry pristine) {
  if (entry == pristine) return true;
  // Newest first, each update's old values laid over the ones before, so a
  // library that missed several updates is recognised too.
  final older = <String, int>{};
  for (final former in formerBuiltInColors[pristine.id] ?? const []) {
    older.addAll(former);
    if (entry == pristine.copyWith(colors: older)) return true;
  }
  return false;
}

/// Colours the built-in themes shipped with before, by built-in id: each map
/// holds the slots one update changed, at their old values, newest update
/// first.
///
/// Add to the front whenever a built-in colour changes in `palettes.dart`.
const Map<String, List<Map<String, int>>> formerBuiltInColors = {
  // 1.0.0-beta.5 and earlier: the mention wash before it became the only
  // mark of a mention, and Day's lighter link colour.
  'hardline_dark': [
    {
      ColorSlot.mentionBackground: 0xFF241A10,
      ColorSlot.mentionHoverBackground: 0xFF2E2114,
    },
  ],
  'hardline_night': [
    {
      ColorSlot.mentionBackground: 0xFF1B140C,
      ColorSlot.mentionHoverBackground: 0xFF241A0F,
    },
  ],
  'hardline_day': [
    {
      ColorSlot.mentionBackground: 0xFFFDF0E1,
      ColorSlot.mentionHoverBackground: 0xFFFAE5CE,
      ColorSlot.textLink: 0xFF0A6E9E,
    },
  ],
  'hardline_blue_hour': [
    {
      ColorSlot.mentionBackground: 0xFF172133,
      ColorSlot.mentionHoverBackground: 0xFF1A273E,
    },
  ],
  'hardline_twilight': [
    {
      ColorSlot.mentionBackground: 0xFF241E31,
      ColorSlot.mentionHoverBackground: 0xFF2B243D,
    },
  ],
  'hardline_sea_level': [
    {
      ColorSlot.mentionBackground: 0xFF102726,
      ColorSlot.mentionHoverBackground: 0xFF11302E,
    },
  ],
  'hardline_high_contrast': [
    {
      ColorSlot.mentionBackground: 0xFF171301,
      ColorSlot.mentionHoverBackground: 0xFF241E01,
    },
  ],
  'hardline_overcast': [
    {
      ColorSlot.mentionBackground: 0xFFDEE6F5,
      ColorSlot.mentionHoverBackground: 0xFFD1DEF3,
    },
  ],
  'hardline_logbook': [
    {
      ColorSlot.mentionBackground: 0xFFDBDFD3,
      ColorSlot.mentionHoverBackground: 0xFFCED8CD,
    },
  ],
};
