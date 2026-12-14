// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'generated/app_localizations.dart';

export 'generated/app_localizations.dart';

/// The strings of the language the app is shown in.
///
/// A global rather than `AppLocalizations.of(context)` because a large share
/// of Hardline's text is made outside of `build`: in controllers, providers,
/// notifications and error mappers that have no `BuildContext`, and in
/// `initState`, where looking up an inherited widget is not allowed. One
/// accessor for all of them keeps every call site the same.
///
/// It starts as English, which is also what tests see unless they switch it.
/// [L10nScope] keeps it in step with the locale `MaterialApp` resolved.
AppLocalizations get l10n => _current;
AppLocalizations _current = lookupAppLocalizations(const Locale('en'));

/// Makes [l10n] answer in [locale]. For tests and for engines without a
/// `MaterialApp` of their own; the app itself goes through [L10nScope].
void setL10nLocale(Locale locale) => _current = lookupAppLocalizations(locale);

/// The languages Hardline ships, for `MaterialApp.supportedLocales`.
const kSupportedLocales = AppLocalizations.supportedLocales;

/// Everything `MaterialApp.localizationsDelegates` needs: Hardline's own
/// strings plus the Material, Cupertino and widgets ones for the same
/// languages (date pickers, text field menus, tooltips Flutter draws itself).
const kLocalizationsDelegates = AppLocalizations.localizationsDelegates;

/// Sits under `MaterialApp` (as its `builder`) and points [l10n] at the
/// language `MaterialApp` resolved.
///
/// When that language changes it rebuilds every element below it. Widgets
/// that read the global [l10n] do not depend on `Localizations`, so without
/// that they would keep showing the old language until something else
/// rebuilt them. State is kept: this is a rebuild, not a remount.
class L10nScope extends StatefulWidget {
  const L10nScope({super.key, required this.child});

  final Widget? child;

  @override
  State<L10nScope> createState() => _L10nScopeState();
}

class _L10nScopeState extends State<L10nScope> {
  String? _shown;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    _current = strings;
    if (_shown != null && _shown != strings.localeName) {
      void visit(Element element) {
        element.markNeedsBuild();
        element.visitChildren(visit);
      }

      (context as Element).visitChildren(visit);
    }
    _shown = strings.localeName;
    return widget.child ?? const SizedBox.shrink();
  }
}
