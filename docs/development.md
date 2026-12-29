<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Development

The short version is in [`CONTRIBUTING.md`](../CONTRIBUTING.md). How the code is
organised: [`architecture.md`](architecture.md). The details:

## Getting set up

Hardline is a Flutter application; Windows desktop is the primary target.

```sh
flutter pub get
flutter run -d windows
```

Needs the Rust toolchain on PATH - `flutter_vodozemac` and, on Windows,
`super_native_extensions` are built from source through cargokit - and MSVC for
the Windows build. The first Windows build downloads a large prebuilt
`libwebrtc`. Windows binaries are built with Control Flow Guard
(`windows/CMakeLists.txt`, `.cargo/config.toml`); `tool/check_windows_cfg.ps1`
checks a build directory for it.

On Linux outside Nix, voice messages need the SDL2, libopus and libogg
development packages (on Debian and Ubuntu: `libsdl2-dev libopus-dev
libogg-dev`), and the call overlay on Wayland needs gtk-layer-shell
(`libgtk-layer-shell-dev`). Without it the app still builds, and the overlay
then works on X11 only. There, `libxres-dev` lets per-game layouts recognise
games started from Flatpak.

There is a Nix flake for a reproducible Linux dev shell — see
[`docs/nix.md`](nix.md).

## Before you open a pull request

```sh
flutter analyze
flutter test
dart run tool/generate_third_party_notices.dart --check
```

All three must pass.

On Windows there is a fourth, which drives the real application in a real
window and asks Windows itself what happened — whether a chord is actually
registered, for instance, rather than whether the app believes it is:

```sh
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/all_test.dart -d windows
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/overlay_window_flow.dart -d windows --profile
```

Every suite against a debug build, then the overlay's again with `--profile`.
That is an AOT build, like the one that ships, and it matters for exactly that
suite: a debug build starts the overlay's second engine slowly enough to hide a
bug that every release had. The others are not run that way because
`flutter_test` cannot type into a profile build — `enterText` arrives empty — so
they would fail there with nothing wrong.

It opens a window, presses real keys, drags the real mouse and puts the overlay
over the whole primary monitor, so only run it on a machine nobody is using; it
refuses to start if some other application has the foreground. It never touches
your own account or preferences. A new suite goes in
`integration_test/<name>_flow.dart` and is listed in `all_test.dart`, which
explains why it is one file and why it is driven rather than run with
`flutter test`.

What only a browser can run is in `test/web/`, which a plain `flutter test`
skips. It needs Chrome, and `web.yml` runs it too:

```sh
flutter test --platform chrome test/web
```

If you changed dependencies, also run the advisory check, which needs network
access:

```sh
dart run tool/check_dependency_advisories.dart
```

## House style

The codebase has a consistent voice, and matching it matters more than any
individual rule below.

- **Widgets never name a colour, a size or a font directly.** They read roles
  through `context.colors`, `context.metrics` and `context.text`.
  `lib/theme/palettes.dart` is the only file allowed to contain hex literals.
- **One look for unread.** New messages are a number (`UnreadBadge`); a chat
  only marked as unread is a red dot. On an avatar, `AvatarUnreadMark` picks
  the right one.
- **Suggestions while typing are a `SuggestionCard`**, as for `@` and `:name:`.
  Enter never turns `:name` into an emoji by itself: that list opens with
  nothing chosen, and Tab goes into it.
  A panel with a message composer at the bottom is laid out by
  `MessagesAndComposer`, so that the text field stays in view when the panel is
  low.
- **A field that sends messages turns `:name:` into emoji** with
  `EmojiShortcodeFormatter`, and calls its `finish` before sending for names
  that were pasted.
- **Text that people write or name is an `EmojiText`**, or `emojiSpans` inside a
  `Text.rich`. A plain `Text` draws ❤️ or ⚠️ in black and white wherever the text
  font has a symbol of its own.
- **A field that sends messages has an `EmojiEditingController`**, or a
  `SpellingController` if it checks spelling. Flutter draws spelling results
  without asking the controller, so that one takes them and underlines the words
  itself.
- **Corners come from the theme**, through `context.shapes`. A dialog, text field
  or filled button needs no shape of its own: the app theme already gives it
  the card or row radius. A dialog whose content runs to the edge sets
  `clipBehavior: Clip.antiAlias`.
- **Asking for one line of text** is `promptForText`. Pass `validate` when an
  entry can be wrong: the dialog stays open and shows why under the field.
- **No Material dropdowns or popup menus.** A choice in the settings is a
  `SettingsChoice`, or a `SettingsMenuButton` when there are too many options
  for one row. Other menus are a `ContextMenuCard` in `showContextCard`.
  A card about somebody in a call starts with `CallPersonHeader` and uses
  `CallVolumeRow` for volumes.
- **A choice whose names do not say what they do shows a picture of each**, as
  the theme tiles and `CallLayoutTiles` do. Draw it from the theme's colours,
  not from an image file.
- **Settings dialogs share their parts.** A small dialog is a `SettingsDialog`;
  its rows, fields and radio lists come from
  `features/settings/widgets/settings_dialog.dart`.
- **No snack bars.** A short message about what just happened goes through
  `Notices.maybeOf(context)`, looked up before any `await`: `done` when it
  worked, `failed` when it did not, `info` for the rest. Short confirmations
  have no full stop.
- **A right-click inside a message goes through `RightClickRegion`**
  (`chat/widgets/message_menu.dart`). A plain `onSecondaryTap` there loses to
  the message's own menu. What the hover bar offers belongs in that menu too.
- **A chat can be unread without a count.** One marked unread by hand has no
  new messages: check `RoomListItem.hasUnread`, not `notificationCount`, and
  show a `MarkedUnreadDot` where the `UnreadBadge` would be.
- **Do not reproduce another product's interface.** Generic patterns — a space
  rail, a room list, a message timeline, a participant list — are fine and
  expected. Copying a specific product's palette, proportions, iconography or
  motion is not, and will be rejected regardless of how well it is implemented.
- **Settings text stays short.** One sentence goes under the title as
  `subtitle`; anything longer goes in `details`, which folds behind "More".
  Whatever else folds in the settings is a `SettingsMore`, so that it all looks
  the same.
- **English**, to match the existing comments.
- **A settings preview that must stay in view is pinned by `SettingsPane`.**
  `pinAsideFrom` keeps the second column still while the first one scrolls;
  `pinnedCard` is its stand-in at the top where there is one column. Without
  them the aside scrolls along. Appearance is the example.
- **A click shows its result where it happened.** A `SettingsPane` puts its
  `aside` at the end of the page when the window is narrow. If a row decides
  what the aside shows, open that content under the row instead, as About does
  (`SettingsPane.fitsAside`).
- Prefer a **small, focused pull request** with a message that says why.

## Interface design changes

Hardline's look is deliberate: a black panel, an orange accent, square-cut
markers, and instrument colours that mean the same thing everywhere — green for
normal, amber for caution, red for warning. The accent is kept for the one
main button of a page; switches and other on/off controls are neutral, light
when on and dark when off (colour slot "Switch on", which a theme can set back
to the accent). A message that mentions you, a reply to you included, is
marked only by a light wash of the accent on its rounded row (colour slots
"Mention background", which follow the accent until a theme sets them); the
message you jumped to gets a neutral wash with an outline. If you are changing
visual design, say in the pull request how the change fits that language.

## License headers

New files that this project authors carry:

```dart
// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later
```

If you would like your own copyright line on files you author, add it as an
additional `SPDX-FileCopyrightText` line rather than replacing the existing one:

```dart
// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-FileCopyrightText: 2026 Your Name
// SPDX-License-Identifier: AGPL-3.0-or-later
```

Never add a copyright line to a file this project did not author, and never
replace a third-party file's notices with ours.

## Adding a dependency

A new dependency is a licensing decision, not just a technical one.

- Its license must be compatible with `AGPL-3.0-or-later` for distribution in a
  combined work.
- After changing `pubspec.yaml` or `pubspec.lock`, regenerate the notices:

  ```sh
  dart run tool/generate_third_party_notices.dart
  ```

  Commit the regenerated `THIRD_PARTY_NOTICES.md` with your change. The
  release checklist runs the same tool with `--check`.

- Check it for known advisories before proposing it:

  ```sh
  dart run tool/check_dependency_advisories.dart
  ```


## Patched packages

`flutter_webrtc` and `livekit_client` are not fetched from pub.dev but used
from patched copies in `third_party/`; [third_party/README.md](../third_party/README.md)
says what was changed and how to update them.

## Licensing of contributions, in full

"Contribution" means anything you submit for inclusion: code, tests,
documentation, translations, icons, themes, build files, or patches sent by any
route.

You also confirm that:

1. You wrote the contribution, or you otherwise have the right to submit it
   under `AGPL-3.0-or-later`.
2. If your employer has rights to work you produce, you have their permission to
   contribute it, or they have waived those rights.
3. You are not knowingly submitting code copied from a source whose license is
   incompatible with `AGPL-3.0-or-later`, and not from a decompiled or otherwise
   proprietary binary.

There is no copyright assignment. You keep the copyright in what you write. This
statement exists only so the project can keep distributing the whole work under
one license — without it, a repository with several contributors eventually
cannot answer the question "may this be released at all?".
