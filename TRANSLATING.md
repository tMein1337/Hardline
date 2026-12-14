# Translating Hardline

Hardline's text lives in plain JSON files, one per language, in
[`lib/l10n/`](lib/l10n/). They use Flutter's ARB format. Every language that
has a file there is built into the app; there is nothing to download
separately.

- `app_en.arb` is English and the source of truth. Every new string goes in
  here first.
- `app_de.arb` is German.
- `generated/` is produced from these files. Do not edit it by hand.

Users pick a language in **Settings › System › Language**. "Same as the
system" follows the operating system and falls back to English.

## Adding a language

1. Copy `lib/l10n/app_en.arb` to `lib/l10n/app_<code>.arb`, where `<code>` is
   the language code: `fr`, `es`, `pt_BR`, `zh_Hant` and so on.
2. Change `"@@locale": "en"` to your code.
3. Delete every line that starts with `"@` (the `@key` blocks). They describe
   the English strings and are only read from the English file.
4. Translate the values. Leave the keys alone.
5. Set `languageName` to the language's name in that language, for example
   `"Français"`. That is how it appears in the language picker.
6. Regenerate the Dart code and check it:

   ```sh
   flutter gen-l10n
   flutter analyze
   flutter test test/l10n
   ```

7. Commit the `.arb` file together with the changed files in
   `lib/l10n/generated/`, and open a pull request.

You do not have to translate everything at once. A key that is missing from
your file shows the English text instead. `flutter gen-l10n` prints how many
are still missing.

## Placeholders, plurals and selects

Some strings have parts in curly braces. Keep those exactly as they are:

- `{name}`, `{count}` and similar are filled in by the app. Move them to
  wherever they belong in your sentence, but do not rename or translate them.
- `{count, plural, =1{1 room} other{{count} rooms}}` picks a form by number.
  Translate the text inside the inner braces, keep `count, plural,` and the
  labels `=0`, `=1`, `other`. You can add the forms your language needs
  (`zero`, `one`, `two`, `few`, `many`), as defined by the
  [CLDR plural rules](https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html).
- `{kind, select, space{space} other{room}}` picks a form by kind. Translate
  the text inside, keep `kind, select,` and the labels (`space`, `other`).
  This is where grammatical gender goes: in German, for example, the article
  changes with the noun.

The `@key` entries in `app_en.arb` say what each placeholder holds, and some
have a `description` for translators.

## Words to keep

- **Hardline**, **Matrix** and the names of other apps stay as they are.
- Terms from the Matrix protocol such as "homeserver", "space" or "state
  event": use whatever word other Matrix clients use in your language. If they
  keep the English word, keep it too.
- Keyboard keys follow the names printed on keyboards in your language
  (German uses "Strg" for Ctrl, for example).

## Fixing a translation

Edit the value in your language's `.arb` file, run `flutter gen-l10n`, and
open a pull request with both the `.arb` file and `lib/l10n/generated/`.

## For developers: adding a string

Add the key to `app_en.arb` (keys are sorted alphabetically), with an `@key`
block if it has placeholders, then use it as `l10n.yourKey` after importing
`lib/l10n/l10n.dart`. Run `flutter gen-l10n`. If you can, add the German
text to `app_de.arb` too; the tests check that German is complete.
