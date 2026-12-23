// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The name of a route that a clicked notification must not close: what was
/// typed or shown there would be lost.
const kKeepOpenRoute = 'keep-open';

/// Says for the fields in [child] whether they hold something that is lost
/// when their page or dialog closes. On a page, the only way to say so; in a
/// dialog, for fields where having been typed in does not tell: a search, or
/// what is saved while the dialog stays open.
class UnsavedInput extends StatelessWidget {
  const UnsavedInput({
    super.key,
    required this.unsaved,
    this.staysUnderChat = false,
    required this.child,
  });

  /// Asked only when a notification is clicked.
  final bool Function() unsaved;

  /// Whether it is lost only when the account is switched, not when a chat
  /// opens.
  final bool staysUnderChat;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The routes over the chats, for a clicked notification that has to get back
/// to them. Tells its listeners when one has closed.
class PushRoutes extends NavigatorObserver with ChangeNotifier {
  /// Each with what its fields held as it opened.
  final _open = <Route<Object?>, Map<TextEditingController, String>>{};

  void _add(Route<Object?> route) {
    final filledIn = _open[route] = {};
    if (route is! PopupRoute<Object?>) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visit(route, (widget) {
        if (widget case EditableText(:final controller)) {
          filledIn[controller] = controller.text;
        }
        return true;
      });
    });
  }

  void _close(Route<Object?>? route) {
    if (_open.remove(route) != null) notifyListeners();
  }

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) =>
      _add(route);

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) =>
      _close(route);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) =>
      _close(route);

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    if (newRoute != null) _add(newRoute);
    _close(oldRoute);
  }

  /// Whether a page lies over all of the chats.
  bool get coversChats => _open.keys.any(
    (route) => !route.isFirst && route is ModalRoute && route.opaque,
  );

  /// Whether one of them must stay: marked as such, a dialog that only its
  /// own buttons close or with something typed in it, or a page with
  /// something unsaved. For the page of the chats itself, too: opening
  /// another chat may take it away.
  ///
  /// [switching] is whether the click opens another account.
  bool mustStay({required bool switching}) => _open.keys.any(
    (route) =>
        !route.isFirst &&
            (route.settings.name == kKeepOpenRoute ||
                route is PopupRoute && !route.barrierDismissible) ||
        route is ModalRoute && _hasInput(route, switching: switching),
  );

  bool _hasInput(ModalRoute<Object?> route, {required bool switching}) {
    final filledIn = _open[route]!;
    var found = false;
    _visit(route, (widget) {
      // Those beside the one that was found come by as well.
      if (found) return false;
      switch (widget) {
        case UnsavedInput(:final unsaved, :final staysUnderChat):
          found = (switching || !staysUnderChat) && unsaved();
          return false;
        case TextField(
          decoration: InputDecoration(prefixIcon: Icon(icon: Icons.search)),
        ):
          return false;
        // Locked while what was typed is on its way.
        case TextField(enabled: false, controller: final controller?)
            when route is PopupRoute &&
                controller.text != (filledIn[controller] ?? ''):
          found = true;
        // A page may hold text that is saved already, a dialog's is not.
        case EditableText(readOnly: false, :final controller)
            when route is PopupRoute &&
                controller.text != (filledIn[controller] ?? ''):
          found = true;
        default:
      }
      return !found;
    });
    return found;
  }

  /// Shows [look] the widgets of [route], those below one only if it says so.
  void _visit(ModalRoute<Object?> route, bool Function(Widget widget) look) {
    void visit(Element element) {
      if (look(element.widget)) element.visitChildElements(visit);
    }

    route.subtreeContext?.visitChildElements(visit);
  }

  void backToChats() => navigator?.popUntil((route) => route.isFirst);
}

final pushRoutesProvider = Provider<PushRoutes>((ref) {
  final routes = PushRoutes();
  ref.onDispose(routes.dispose);
  return routes;
});
