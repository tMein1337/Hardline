// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The name of a route that a clicked notification must not close: what was
/// typed or shown there would be lost.
const kKeepOpenRoute = 'keep-open';

/// Put anywhere on a page, marks it as holding something that is lost when it
/// closes, while [unsaved]. Shows nothing.
class UnsavedInput extends StatelessWidget {
  const UnsavedInput({super.key, required this.unsaved});

  final bool unsaved;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Around a search field that does not show the usual icon in it: what was
/// typed there is nothing to keep.
class SearchInput extends StatelessWidget {
  const SearchInput({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The routes over the chats, for a clicked notification that has to get back
/// to them. Tells its listeners when one has closed.
class PushRoutes extends NavigatorObserver with ChangeNotifier {
  final _open = <Route<Object?>>[];

  void _close(Route<Object?>? route) {
    if (_open.remove(route)) notifyListeners();
  }

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) =>
      _open.add(route);

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) =>
      _close(route);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) =>
      _close(route);

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    if (newRoute != null) _open.add(newRoute);
    _close(oldRoute);
  }

  /// Whether one of them must stay: marked as such, a dialog that only its
  /// own buttons close or with something typed in it, or a page with
  /// something unsaved.
  bool get mustStay => _open.any(
    (route) =>
        !route.isFirst &&
        (route.settings.name == kKeepOpenRoute ||
            route is PopupRoute && !route.barrierDismissible ||
            route is ModalRoute && _hasInput(route)),
  );

  bool _hasInput(ModalRoute<Object?> route) {
    var found = false;
    void visit(Element element) {
      switch (element.widget) {
        case UnsavedInput(unsaved: true):
          found = true;
        case SearchInput() ||
            TextField(
              decoration: InputDecoration(prefixIcon: Icon(icon: Icons.search)),
            ):
          return;
        // A page may hold text that is saved already, a dialog's is not.
        case EditableText(readOnly: false, :final controller)
            when route is PopupRoute && controller.text.isNotEmpty:
          found = true;
        default:
      }
      if (!found) element.visitChildElements(visit);
    }

    route.subtreeContext?.visitChildElements(visit);
    return found;
  }

  void backToChats() => navigator?.popUntil((route) => route.isFirst);
}

final pushRoutesProvider = Provider<PushRoutes>((ref) {
  final routes = PushRoutes();
  ref.onDispose(routes.dispose);
  return routes;
});
