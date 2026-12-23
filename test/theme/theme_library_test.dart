// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/core/providers/injected_providers.dart';
import 'package:hardline/theme/color_slots.dart';
import 'package:hardline/theme/palettes.dart';
import 'package:hardline/theme/theme_controller.dart';
import 'package:hardline/theme/theme_entry.dart';
import 'package:hardline/theme/theme_library.dart';
import 'package:hardline/theme/theme_shape.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  /// A container whose preferences start as [stored], so the seeding and
  /// recovery paths in `build()` can each be reached.
  Future<void> open([Map<String, Object> stored = const {}]) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [prefsProvider.overrideWithValue(prefs)],
    );
  }

  ThemeLibraryState read() => container.read(themeLibraryProvider);
  ThemeLibrary notifier() => container.read(themeLibraryProvider.notifier);

  tearDown(() => container.dispose());

  group('seeding', () {
    test('a fresh install starts with the three built-in themes', () async {
      await open();

      expect(read().entries.map((e) => e.id), AppPalettes.byIdMap.keys);
      expect(read().entries.map((e) => e.name), AppPalettes.labels.values);
    });

    // The ids are the ones `presetId` already held, so an installation that
    // upgrades keeps the theme it had selected without a migration step.
    test('seeded themes keep the ids the app already persisted', () async {
      await open();

      expect(read().byId(AppPalettes.defaultId), isNotNull);
      expect(read().byId(AppPalettes.defaultId)!.isSeeded, isTrue);
    });

    test('a seeded theme carries every slot', () async {
      await open();
      final entry = read().byId('hardline_day')!;

      expect(entry.colors.keys.toSet(), _ownSlots);
      expect(entry.toColors(), AppPalettes.day);
    });

    test('a corrupt stored library degrades to the built-ins', () async {
      await open({'theme_library_v1': 'not json'});

      expect(read().entries.length, AppPalettes.byIdMap.length);
    });

    // An empty list is as unusable as a corrupt one: nothing to select, edit,
    // or duplicate from.
    test('an empty stored library is re-seeded', () async {
      await open({
        'theme_library_v1': jsonEncode({'version': 1, 'entries': <Object>[]}),
      });

      expect(read().entries.length, AppPalettes.byIdMap.length);
    });

    test('a stored library is used as-is', () async {
      await open();
      final id = notifier().duplicate('hardline_dark');
      final stored = container
          .read(prefsProvider)
          .getString('theme_library_v1');

      await open({'theme_library_v1': stored!});

      expect(read().entries.length, AppPalettes.byIdMap.length + 1);
      expect(read().byId(id), isNotNull);
    });
  });

  group('duplicate', () {
    test('copies every colour and the avatar ramp verbatim', () async {
      await open();
      final source = read().byId('hardline_dark')!;
      final id = notifier().duplicate('hardline_dark');
      final copy = read().byId(id)!;

      expect(copy.colors, source.colors);
      expect(copy.avatarPalette, source.avatarPalette);
      // The point of the feature: applying the copy is indistinguishable from
      // applying the original.
      expect(copy.toColors(), source.toColors());
    });

    test('the copy is its own theme, not a built-in', () async {
      await open();
      final id = notifier().duplicate('hardline_dark');
      final copy = read().byId(id)!;

      expect(copy.id, isNot('hardline_dark'));
      // False even though it was copied from Dark: the original stays
      // revertible and restorable, the copy is freely editable.
      expect(copy.isSeeded, isFalse);
    });

    test('lands directly below its source', () async {
      await open();
      final id = notifier().duplicate('hardline_dark');

      expect(read().indexOf(id), read().indexOf('hardline_dark') + 1);
    });

    test('names disambiguate rather than collide', () async {
      await open();
      final first = notifier().duplicate('hardline_dark');
      final second = notifier().duplicate('hardline_dark');

      expect(read().byId(first)!.name, 'Flight Deck (copy)');
      expect(read().byId(second)!.name, 'Flight Deck (copy) (2)');
    });

    // The failure this guards against is invisible until somebody duplicates a
    // theme and watches both of them change together.
    test('editing the copy leaves the source untouched', () async {
      await open();
      final id = notifier().duplicate('hardline_dark');
      await notifier().setSlot(id, ColorSlot.accent, const Color(0xFF00FF00));

      expect(read().byId(id)!.toColors().accent, const Color(0xFF00FF00));
      expect(
        read().byId('hardline_dark')!.toColors().accent,
        AppPalettes.dark.accent,
      );
    });

    test('duplicating a copy works, and is independent again', () async {
      await open();
      final first = notifier().duplicate('hardline_dark');
      await notifier().setSlot(
        first,
        ColorSlot.accent,
        const Color(0xFF00FF00),
      );
      final second = notifier().duplicate(first);

      expect(read().byId(second)!.toColors().accent, const Color(0xFF00FF00));

      await notifier().setSlot(
        second,
        ColorSlot.accent,
        const Color(0xFF0000FF),
      );
      expect(read().byId(first)!.toColors().accent, const Color(0xFF00FF00));
    });

    test('an unknown id is a no-op', () async {
      await open();
      final before = read().entries.length;

      expect(notifier().duplicate('nope'), 'nope');
      expect(read().entries.length, before);
    });
  });

  group('editing', () {
    /// A theme of the user's own to edit; built-ins are fixed.
    String own() => notifier().duplicate('hardline_dark');

    test('setSlot changes only the named slot of the named theme', () async {
      await open();
      final id = own();
      await notifier().setSlot(id, ColorSlot.accent, const Color(0xFF00FF00));

      final entry = read().byId(id)!;
      expect(entry.toColors().accent, const Color(0xFF00FF00));
      expect(
        entry.toColors().timelineBackground,
        AppPalettes.dark.timelineBackground,
      );
      expect(
        read().byId('hardline_dark')!.toColors().accent,
        AppPalettes.dark.accent,
      );
    });

    // A theme jumping to the bottom of the list because a colour changed would
    // make the list unusable while editing.
    test('editing does not reorder the list', () async {
      await open();
      final id = own();
      final index = read().indexOf(id);
      await notifier().setSlot(id, ColorSlot.accent, const Color(0xFF00FF00));

      expect(read().indexOf(id), index);
    });

    test('a dragged slider does not write until it is released', () async {
      await open();
      final id = own();
      final before = container
          .read(prefsProvider)
          .getString('theme_library_v1');
      await notifier().setSlot(
        id,
        ColorSlot.accent,
        const Color(0xFF00FF00),
        commit: false,
      );

      // State moves so the app repaints under the pointer...
      expect(read().byId(id)!.toColors().accent, const Color(0xFF00FF00));
      // ...but nothing new has been persisted yet.
      expect(
        container.read(prefsProvider).getString('theme_library_v1'),
        before,
      );
    });

    test('renaming disambiguates against the existing names', () async {
      await open();
      final id = own();
      await notifier().rename(id, 'Day Panel');

      expect(read().byId(id)!.name, 'Day Panel (2)');
    });

    // A theme does not clash with itself. Without this, confirming the rename
    // dialog without editing it — or the New theme dialog, which offers
    // "X (copy)" as its initial value — bumps the number every time.
    test(
      'renaming a theme to the name it already has changes nothing',
      () async {
        await open();
        final id = own();
        await notifier().rename(id, 'Cockpit');
        await notifier().rename(id, 'Cockpit');

        expect(read().byId(id)!.name, 'Cockpit');
      },
    );

    test('a name at the length limit still gets a number', () async {
      await open();
      final id = own();
      final long = 'x' * kMaxThemeNameLength;
      await notifier().rename(id, long);

      final copyId = notifier().duplicate(id);
      final copy = read().byId(copyId)!.name;
      expect(copy, '${'x' * (kMaxThemeNameLength - 4)} (2)');
      expect(copy, hasLength(kMaxThemeNameLength));
    });

    test('shortening a name never cuts an emoji in half', () async {
      await open();
      final id = own();
      // The emoji sits exactly where the name is cut to fit the number.
      final long = '${'x' * (kMaxThemeNameLength - 5)}🎨yyy';
      await notifier().rename(id, long);
      final copyId = notifier().duplicate(id);
      expect(
        read().byId(copyId)!.name,
        '${'x' * (kMaxThemeNameLength - 5)} (2)',
      );

      await notifier().rename(id, '${'x' * (kMaxThemeNameLength - 1)}🎨');
      expect(read().byId(id)!.name, 'x' * (kMaxThemeNameLength - 1));
    });

    test('creating a theme under the name duplicate already gave it', () async {
      await open();
      final id = own();
      await notifier().rename(id, 'Flight Deck (copy)');

      expect(read().byId(id)!.name, 'Flight Deck (copy)');
    });

    test('setShape changes the shape of the named theme', () async {
      await open();
      final id = own();
      const square = ThemeShape(
        cornerStyle: CornerStyle.circular,
        cardRadius: 4,
        avatarShape: AvatarShape.roundedSquare,
        cardBackground: CardBackground.solid,
      );
      await notifier().setShape(id, square);

      expect(read().byId(id)!.shape, square);
      expect(read().byId('hardline_dark')!.shape, ThemeShape.standard);
    });
  });

  group('built-in themes are fixed', () {
    test('colours cannot be changed', () async {
      await open();
      await notifier().setSlot(
        'hardline_dark',
        ColorSlot.accent,
        const Color(0xFF00FF00),
      );

      expect(read().byId('hardline_dark')!.toColors(), AppPalettes.dark);
    });

    test('the shape cannot be changed', () async {
      await open();
      await notifier().setShape(
        'hardline_dark',
        const ThemeShape(cardRadius: 4),
      );

      expect(read().byId('hardline_dark')!.shape, ThemeShape.standard);
    });

    test('they cannot be renamed or removed', () async {
      await open();
      await notifier().rename('hardline_day', 'Mine');
      await notifier().remove('hardline_day');

      expect(read().byId('hardline_day')!.name, 'Day Panel');
    });

    test('a theme of the user’s own can be removed', () async {
      await open();
      final id = notifier().duplicate('hardline_day');
      await notifier().remove(id);

      expect(read().byId(id), isNull);
      expect(read().entries.length, AppPalettes.byIdMap.length);
    });

    // A library saved when built-ins were editable: the edit must survive as a
    // theme of the user's own, and the original come back as shipped.
    test('an edited built-in moves to a copy on load', () async {
      final edited = ThemeLibraryState.seeded().copyWith(
        entries: [
          for (final entry in ThemeLibraryState.seeded().entries)
            entry.id == 'hardline_dark'
                ? entry.copyWith(colors: {ColorSlot.accent: 0xFF00FF00})
                : entry,
        ],
      );
      await open({'theme_library_v1': jsonEncode(edited.toJson())});

      expect(read().byId('hardline_dark')!.toColors(), AppPalettes.dark);
      final moved = notifier().movedOnLoad['hardline_dark']!;
      final copy = read().byId(moved)!;
      expect(copy.name, 'Flight Deck (edited)');
      expect(copy.toColors().accent, const Color(0xFF00FF00));
      expect(read().indexOf(moved), read().indexOf('hardline_dark') + 1);
    });

    // A built-in saved by an older version, whose colours have changed since,
    // was never edited: it takes the new colours and leaves no copy behind.
    test('a built-in as an earlier version shipped it is not edited', () async {
      final old = ThemeLibraryState.seeded().copyWith(
        entries: [
          for (final entry in ThemeLibraryState.seeded().entries)
            entry.copyWith(colors: {...?formerBuiltInColors[entry.id]?.first}),
        ],
      );
      await open({'theme_library_v1': jsonEncode(old.toJson())});

      expect(notifier().movedOnLoad, isEmpty);
      expect(read(), ThemeLibraryState.seeded());
    });

    test(
      'a copy of Day also takes the darker link made for the wash',
      () async {
        final copy = ThemeLibraryState.seeded()
            .byId('hardline_day')!
            .copyAs(id: 'mine', name: 'Mine')
            .copyWith(colors: formerBuiltInColors['hardline_day']!.first);
        final stored = ThemeLibraryState.seeded().copyWith(
          entries: [...ThemeLibraryState.seeded().entries, copy],
        );
        await open({
          'theme_library_v1': jsonEncode({...stored.toJson(), 'version': 1}),
        });

        expect(
          read().byId('mine')!.toColors().textLink,
          AppPalettes.day.textLink,
        );
      },
    );

    // Only once: a wash set after the update, even an old one, is the user's.
    test('a library saved since keeps its washes as they are', () async {
      final copy = ThemeLibraryState.seeded()
          .byId('hardline_day')!
          .copyAs(id: 'mine', name: 'Mine')
          .copyWith(colors: formerBuiltInColors['hardline_day']!.first);
      final stored = ThemeLibraryState.seeded().copyWith(
        entries: [...ThemeLibraryState.seeded().entries, copy],
      );
      await open({'theme_library_v1': jsonEncode(stored.toJson())});

      expect(read().byId('mine'), copy);
    });

    // A theme made before the bar went still has the faint wash meant to sit
    // beside it, which alone would hide mentions. It gets a new one from its
    // old bar colour, or else its accent, over its own background.
    test('an old built-in mention wash is made anew', () async {
      final copy = ThemeLibraryState.seeded()
          .byId('hardline_dark')!
          .copyAs(id: 'mine', name: 'Mine')
          .copyWith(
            colors: {
              ...formerBuiltInColors['hardline_dark']!.first,
              ColorSlot.accent: 0xFF00FF00,
            },
          );
      final light = copy
          .copyAs(id: 'light', name: 'Light')
          .copyWith(colors: {ColorSlot.timelineBackground: 0xFFF0F0F0});
      final custom = copy
          .copyAs(id: 'own', name: 'Own')
          .copyWith(colors: {ColorSlot.mentionBackground: 0xFF123456});
      final faint = copy
          .copyAs(id: 'faint', name: 'Faint')
          .copyWith(colors: {ColorSlot.mentionBackground: 0xFF18181A});
      final json = {
        ...ThemeLibraryState.seeded()
            .copyWith(
              entries: [
                ...ThemeLibraryState.seeded().entries,
                copy,
                light,
                custom,
                faint,
              ],
            )
            .toJson(),
        'version': 1,
      };
      // As a version 1 library stored it: the bar slot still there.
      for (final entry in json['entries']! as List) {
        final map = entry as Map<String, Object?>;
        final colors = map['colors']! as Map<String, int>;
        if (map['id'] == 'mine') colors['mentionBar'] = 0xFFFF00FF;
        if (map['id'] == 'faint') colors['mentionBar'] = 0xFF00FF00;
      }
      await open({'theme_library_v1': jsonEncode(json)});

      void hasWash(String id, Color hue, Color plate) {
        final colors = read().byId(id)!.toColors();
        final wash = mentionWash(hue, plate);
        // Stored as packed ARGB, so compared that way.
        expect(
          colors.mentionBackground.toARGB32(),
          wash.rest.toARGB32(),
          reason: id,
        );
        expect(
          colors.mentionHoverBackground.toARGB32(),
          wash.hover.toARGB32(),
          reason: id,
        );
      }

      final plate = AppPalettes.dark.timelineBackground;
      hasWash('mine', const Color(0xFFFF00FF), plate);
      hasWash('light', const Color(0xFF00FF00), const Color(0xFFF0F0F0));
      expect(read().byId('mine')!.toColors().accent, const Color(0xFF00FF00));
      // A wash of its own that was only visible beside the bar follows too.
      hasWash('faint', const Color(0xFF00FF00), plate);
      // A wash somebody chose stays theirs.
      expect(
        read().byId('own')!.toColors().mentionBackground,
        const Color(0xFF123456),
      );
    });

    // Changing only the bar of a built-in was an edit too, though nothing
    // else shows it: it moves to a copy whose wash has the bar's colour.
    test('a built-in whose only edit was its mention bar is copied', () async {
      final json = {...ThemeLibraryState.seeded().toJson(), 'version': 1};
      for (final entry in json['entries']! as List) {
        final map = entry as Map<String, Object?>;
        (map['colors']! as Map<String, int>).addAll({
          ...?formerBuiltInColors[map['id']]?.first,
          if (map['id'] == 'hardline_dark') 'mentionBar': 0xFFFF00FF,
        });
      }
      await open({'theme_library_v1': jsonEncode(json)});

      expect(notifier().movedOnLoad.keys, ['hardline_dark']);
      final copy = read().byId(notifier().movedOnLoad['hardline_dark'])!;
      final wash = mentionWash(
        const Color(0xFFFF00FF),
        AppPalettes.dark.timelineBackground,
      );
      expect(
        copy.toColors().mentionBackground.toARGB32(),
        wash.rest.toARGB32(),
      );
      expect(read().byId('hardline_dark')!.toColors(), AppPalettes.dark);
    });

    // Somebody who had their edited built-in selected keeps seeing their edit.
    test('the selection follows an edited built-in to its copy', () async {
      final edited = ThemeLibraryState.seeded().copyWith(
        entries: [
          for (final entry in ThemeLibraryState.seeded().entries)
            entry.id == 'hardline_dark'
                ? entry.copyWith(colors: {ColorSlot.accent: 0xFF00FF00})
                : entry,
        ],
      );
      await open({
        'theme_library_v1': jsonEncode(edited.toJson()),
        'app_theme_v1': jsonEncode({'presetId': 'hardline_dark'}),
      });

      final selected = container.read(themeControllerProvider).presetId;
      expect(selected, notifier().movedOnLoad['hardline_dark']);
      expect(container.read(paletteProvider).accent, const Color(0xFF00FF00));
    });

    // Following the move is a one-off: picking the original afterwards must
    // stick, even though the controller rebuilds on every library change.
    test('choosing the original built-in later is not undone', () async {
      final edited = ThemeLibraryState.seeded().copyWith(
        entries: [
          for (final entry in ThemeLibraryState.seeded().entries)
            entry.id == 'hardline_dark'
                ? entry.copyWith(colors: {ColorSlot.accent: 0xFF00FF00})
                : entry,
        ],
      );
      await open({
        'theme_library_v1': jsonEncode(edited.toJson()),
        'app_theme_v1': jsonEncode({'presetId': 'hardline_dark'}),
      });
      final sub = container.listen(themeControllerProvider, (_, _) {});
      addTearDown(sub.close);
      expect(sub.read().presetId, isNot('hardline_dark'));
      // Lets the controller's deferred write of the copy's id land first.
      await Future<void>.delayed(Duration.zero);

      await container
          .read(themeControllerProvider.notifier)
          .setPreset('hardline_dark');
      final mine = notifier().duplicate('hardline_day');
      await notifier().rename(mine, 'Mine');

      expect(sub.read().presetId, 'hardline_dark');
    });

    test('a deleted built-in comes back on load', () async {
      final missing = ThemeLibraryState(
        entries: [
          for (final entry in ThemeLibraryState.seeded().entries)
            if (entry.id != 'hardline_day') entry,
        ],
      );
      await open({'theme_library_v1': jsonEncode(missing.toJson())});

      expect(read().byId('hardline_day')!.toColors(), AppPalettes.day);
      expect(notifier().movedOnLoad, isEmpty);
    });

    // A library saved before more built-ins shipped: the new ones join the
    // built-ins at the top instead of landing below the user's own themes.
    test('new built-ins join the old ones, ahead of the user’s', () async {
      final seeded = ThemeLibraryState.seeded().entries;
      final mine = seeded.first.copyAs(id: 'theme_mine', name: 'Mine');
      final old = ThemeLibraryState(entries: [...seeded.take(3), mine]);
      await open({'theme_library_v1': jsonEncode(old.toJson())});

      expect(read().entries.map((e) => e.id), [
        ...AppPalettes.byIdMap.keys,
        'theme_mine',
      ]);
    });
  });

  group('inherited slots', () {
    test('follow their parents until set, and again after', () async {
      await open();
      final id = notifier().duplicate('hardline_dark');
      await notifier().setSlot(id, ColorSlot.accent, const Color(0xFF00FF00));

      // The menu highlight follows the accent...
      expect(
        read().byId(id)!.toColors().menuHighlight,
        const Color(0xFF00FF00),
      );

      // ...until it is given a colour of its own...
      await notifier().setSlot(
        id,
        ColorSlot.menuHighlight,
        const Color(0xFF0000FF),
      );
      expect(
        read().byId(id)!.toColors().menuHighlight,
        const Color(0xFF0000FF),
      );

      // ...and follows again once that is taken away.
      await notifier().inheritSlot(id, ColorSlot.menuHighlight);
      expect(
        read().byId(id)!.toColors().menuHighlight,
        const Color(0xFF00FF00),
      );
    });

    test('inheritSlot leaves an ordinary slot alone', () async {
      await open();
      final id = notifier().duplicate('hardline_dark');
      await notifier().inheritSlot(id, ColorSlot.accent);

      expect(read().byId(id)!.colors[ColorSlot.accent], isNotNull);
    });
  });

  group('add', () {
    test('appends and returns the stored id', () async {
      await open();
      final entry = ThemeEntry.fromColors(
        id: generateThemeId(),
        name: 'Imported',
        colors: AppPalettes.day,
      );
      final id = notifier().add(entry);

      expect(id, entry.id);
      expect(read().entries.last.id, id);
    });

    test(
      'importing the same theme twice gives two rows, named apart',
      () async {
        await open();
        ThemeEntry incoming() => ThemeEntry.fromColors(
          id: generateThemeId(),
          name: 'Midnight',
          colors: AppPalettes.day,
        );

        final first = notifier().add(incoming());
        final second = notifier().add(incoming());

        expect(read().byId(first)!.name, 'Midnight');
        expect(read().byId(second)!.name, 'Midnight (2)');
      },
    );
  });

  group('ThemeEntry', () {
    test('round-trips through JSON', () async {
      final entry = ThemeEntry.fromColors(
        id: 'x',
        name: 'Midnight',
        colors: AppPalettes.day,
      );

      expect(ThemeEntry.fromJson(entry.toJson()), entry);
    });

    test('a stored entry missing a slot is completed, not dropped', () {
      // What a theme saved before a slot was added to the app looks like.
      final entry = ThemeEntry.fromJson({
        'id': 'x',
        'name': 'Midnight',
        'colors': {ColorSlot.accent: 0xFF00FF00},
        'avatarPalette': <int>[],
      })!;

      expect(entry.colors.keys.toSet(), _ownSlots);
      expect(entry.toColors().accent, const Color(0xFF00FF00));
      expect(
        entry.toColors().timelineBackground,
        AppPalettes.dark.timelineBackground,
      );
      expect(entry.avatarPalette, defaultAvatarPalette);
    });

    test('an unusable entry is null rather than fatal', () {
      expect(ThemeEntry.fromJson('not a map'), isNull);
      expect(
        ThemeEntry.fromJson({'id': '', 'name': 'x', 'colors': {}}),
        isNull,
      );
      expect(
        ThemeEntry.fromJson({'id': 'x', 'name': '  ', 'colors': {}}),
        isNull,
      );
      expect(ThemeEntry.fromJson({'id': 'x', 'name': 'y'}), isNull);
    });

    test('one bad entry drops out without taking the list down', () {
      final state = ThemeLibraryState.fromJson({
        'entries': [
          {'id': 'good', 'name': 'Good', 'colors': <String, int>{}},
          'rubbish',
          {'id': '', 'name': 'Nameless', 'colors': <String, int>{}},
        ],
      });

      expect(state.entries.map((e) => e.id), ['good']);
    });

    test('copyAs shares no mutable structure with its source', () {
      final source = ThemeEntry.fromColors(
        id: 'a',
        name: 'A',
        colors: AppPalettes.dark,
      );
      final copy = source.copyAs(id: 'b', name: 'B');

      expect(identical(copy.colors, source.colors), isFalse);
      expect(identical(copy.avatarPalette, source.avatarPalette), isFalse);
      expect(copy.colors, source.colors);
    });
  });
}

/// Every slot that always has a value: all of them but the inherited ones,
/// which a theme carries only once somebody sets them.
final _ownSlots = {
  for (final slot in ColorSlot.all)
    if (!ColorSlot.isInherited(slot)) slot,
};
