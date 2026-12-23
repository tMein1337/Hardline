// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/platform/browser_menu.dart'
    if (dart.library.js_interop) '../../../core/platform/browser_menu_web.dart';
import '../../../l10n/l10n.dart';
import '../../common/context_card.dart';
import '../../shell/chat_window_scope.dart';
import '../composer_target.dart';
import '../timeline_provider.dart';
import 'message_actions.dart';
import 'reaction_picker.dart';

/// A tap recognizer that takes a right-click for itself as soon as the button
/// goes down.
///
/// Selectable text handles the right-click too (it moves the selection and
/// opens a toolbar of its own), and starts on that before the button is up.
/// Claiming the press at once keeps it out. Where several of these are nested,
/// the innermost wins: a link's menu comes before its message's.
///
/// In a browser it also keeps the browser's own menu from covering ours.
class RightClickRecognizer extends TapGestureRecognizer {
  RightClickRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (event.buttons == kSecondaryButton) {
      holdBrowserMenu();
      resolve(GestureDisposition.accepted);
    }
  }
}

/// Calls [onRightClick] for a right-click on [child], ahead of any selectable
/// text in it. Every other press goes through.
class RightClickRegion extends StatelessWidget {
  const RightClickRegion({
    super.key,
    required this.onRightClick,
    required this.child,
  });

  /// Gets the place of the click, in global coordinates.
  final ValueChanged<Offset> onRightClick;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    gestures: {
      RightClickRecognizer:
          GestureRecognizerFactoryWithHandlers<RightClickRecognizer>(
            () => RightClickRecognizer(debugOwner: this),
            (recognizer) =>
                recognizer.onSecondaryTapUp = (details) =>
                    onRightClick(details.globalPosition),
          ),
    },
    child: child,
  );
}

/// How the text of a message tells its [MessageMenuRegion] what is selected.
class MessageSelection {
  String? Function()? _read;

  /// The selected text, or null when nothing is.
  String? get text {
    final text = _read?.call();
    return text == null || text.isEmpty ? null : text;
  }

  void attach(String? Function() read) => _read = read;

  /// Only undoes its own [attach]: when one body replaces another, the new
  /// one attaches before the old one is disposed.
  void detach(String? Function() read) {
    if (_read == read) _read = null;
  }

  static MessageSelection? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SelectionScope>()?.selection;
}

class _SelectionScope extends InheritedWidget {
  const _SelectionScope({required this.selection, required super.child});

  final MessageSelection selection;

  @override
  bool updateShouldNotify(_SelectionScope old) => selection != old.selection;
}

/// Opens the message's menu at the mouse on a right-click anywhere on it.
///
/// [builder] is told whether the menu is open, so the message can stay
/// highlighted meanwhile.
class MessageMenuRegion extends StatefulWidget {
  const MessageMenuRegion({
    super.key,
    required this.original,
    required this.shown,
    required this.builder,
  });

  final Event original;
  final Event shown;
  final Widget Function(BuildContext context, bool open) builder;

  @override
  State<MessageMenuRegion> createState() => _MessageMenuRegionState();
}

class _MessageMenuRegionState extends State<MessageMenuRegion> {
  final _selection = MessageSelection();

  /// What was selected as the button went down. Text that is right-clicked
  /// beside loses its selection to that press.
  String? _selected;
  bool _open = false;

  Future<void> _show(Offset at) async {
    setState(() => _open = true);
    await showMessageMenu(
      context,
      at: at,
      original: widget.original,
      shown: widget.shown,
      selection: _selected,
    );
    if (mounted) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _selected = _selection.text,
    child: RightClickRegion(
      onRightClick: _show,
      child: _SelectionScope(
        selection: _selection,
        child: Builder(builder: (context) => widget.builder(context, _open)),
      ),
    ),
  );
}

/// Everything the hover bar and its "…" card offer for a message, by name, in
/// a card at [at]. [selection] is the text selected in the message, if any.
Future<void> showMessageMenu(
  BuildContext context, {
  required Offset at,
  required Event original,
  required Event shown,
  String? selection,
}) {
  // The message may scroll out of the list while the card is open, so what
  // the actions need is taken now or from the card itself.
  final host = Navigator.of(context, rootNavigator: true).context;
  final thread = ComposerScope.threadOf(context);
  final inChatWindow = ChatWindowScope.of(context);
  final container = ProviderScope.containerOf(context, listen: false);

  Future<void> react() async {
    final controller = container.read(
      timelineControllerProvider(original.roomId!),
    );
    final key = await showReactionPicker(
      host,
      // The picker opens below its anchor and in line with its right edge:
      // this puts its corner where the menu's was.
      anchor: Rect.fromLTWH(at.dx, at.dy - 8, 340, 4),
    );
    if (key != null) await controller.react(original, key);
  }

  return showContextCard<void>(
    context,
    at: at,
    width: 220,
    builder: (_) => Consumer(
      builder: (context, ref, _) => ContextMenuCard(
        key: const Key('message_menu'),
        actions: [
          if (selection != null) ...[
            CardAction(
              key: const Key('message_menu_copy_selection'),
              label: l10n.copySelection,
              icon: Icons.text_fields,
              onTap: () =>
                  unawaited(Clipboard.setData(ClipboardData(text: selection))),
            ),
            kContextDivider,
          ],
          if (original.status.isSent)
            CardAction(
              key: const Key('message_menu_react'),
              label: l10n.addReaction,
              icon: Icons.add_reaction_outlined,
              onTap: () => unawaited(react()),
            ),
          ...messageMenuActions(
            host,
            ref,
            original: original,
            shown: shown,
            thread: thread,
            threadOverWindow: inChatWindow,
          ),
        ],
      ),
    ),
  );
}
