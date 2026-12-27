// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/theme_context.dart';
import '../../hotkeys/hotkey.dart';
import '../../hotkeys/hotkey_action.dart';
import '../../hotkeys/hotkey_binder.dart' show conflictingAction;
import '../../hotkeys/hotkey_keys.dart';
import '../../hotkeys/hotkeys_state.dart';
import '../../overlay/overlay_channel.dart';
import '../../../l10n/l10n.dart';

/// What is wrong with [action]'s current binding, if anything.
///
/// Lives beside the row rather than in either pane because both ask it of the
/// same store now. It used to be private to the voice pane, which is why a
/// chord the overlay could not get said nothing at all — the overlay's two were
/// bound somewhere else and had no idea they could be refused.
///
/// [rejected] is `HotkeyBinder.rejected`'s current value. Taken as a set so
/// the caller has to listen to the notifier to have one: a refusal arrives
/// after the rebuild that the binding itself causes.
String? hotkeyProblem(
  HotkeysState bindings,
  Set<HotkeyAction> rejected,
  HotkeyAction action,
) {
  // Our own clash before Windows' refusal, because it is the same event seen
  // from closer up. Two actions on one chord makes Windows refuse whichever
  // registers second, and "another program is holding it" would then send
  // somebody looking through their tray for a culprit that is this app.
  final hotkey = bindings[action];
  final clash = hotkey == null
      ? null
      : conflictingAction(bindings, action, hotkey);
  if (clash != null) {
    return l10n.alsoBoundLabelOnly(clash.label);
  }

  // Known without asking, and the call's buttons are only asked for in a call.
  if (hotkey != null &&
      isMouseHotkey(hotkey) &&
      !OverlayChannel.hasGlobalHotkeys) {
    return l10n.globalChordsUnavailable;
  }

  if (rejected.contains(action)) {
    // Nothing was refused on Wayland: nothing was asked, because there is no
    // way to ask. Saying another program holds the chord would be wrong.
    if (!OverlayChannel.hasGlobalHotkeys) return l10n.globalChordsUnavailable;
    return Platform.isWindows
        ? l10n.windowsRefusedChordAnother
        : l10n.systemRefusedChordAnother;
  }
  return null;
}

/// A field that binds the next chord pressed into it.
///
/// Shared by the overlay pane and the voice pane, which bind different
/// actions but ask exactly the same question — and would otherwise each need
/// their own copy of the rules about which chords Windows will accept.
class HotkeyRow extends StatefulWidget {
  const HotkeyRow({
    super.key,
    required this.label,
    required this.hotkey,
    required this.onChanged,
    this.hint,
    this.inline,
    this.problem,
    this.inApp = false,
    this.keyOf,
    this.buttonOf,
    this.labelOf = hotkeyLabel,
    this.prompt,
  });

  /// Reads a single key as the whole binding, instead of building a chord.
  ///
  /// For push to talk, which binds one key and takes nothing away from other
  /// programs — so a bare letter or a lone Shift is fine there, and the chord
  /// rules below do not apply. Null for anything it cannot bind.
  final Hotkey? Function(LogicalKeyboardKey key)? keyOf;

  /// Reads a mouse button as the whole binding, while capturing, or null for
  /// one it cannot bind. Without this a button is the end of a chord, like a
  /// key, with whatever modifiers are held.
  final Hotkey? Function(int buttons)? buttonOf;

  /// How the binding is spelled on the button.
  final String Function(Hotkey hotkey) labelOf;

  /// What the button says while waiting. Defaults to asking for a chord.
  final String? prompt;

  /// A chord Hardline reads itself rather than one registered with Windows:
  /// the arrow keys and the slash may be part of it too.
  final bool inApp;

  /// A few grey words left of the chord. Floating layouts only.
  final String? inline;

  final String label;

  /// What the chord does. Shown when there is nothing wrong with it.
  final String? hint;

  /// What is wrong with the binding as it stands; see [hotkeyProblem].
  ///
  /// Separate from [hint] so it can be drawn as a warning. Passed through the
  /// same field it was indistinguishable from the description it replaced, and
  /// a chord that will never fire is not a thing to say in the small grey type
  /// the pane uses for asides.
  final String? problem;

  final Hotkey hotkey;
  final ValueChanged<Hotkey> onChanged;

  @override
  State<HotkeyRow> createState() => HotkeyRowState();
}

class HotkeyRowState extends State<HotkeyRow> {
  final _focus = FocusNode();
  bool _capturing = false;
  String? _refused;

  @override
  void dispose() {
    _setCapturing(false);
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() {
        _setCapturing(false);
        _refused = null;
      });
      _focus.unfocus();
      // There is no unbind button: as the page's description says, Esc
      // clears the chord.
      if (widget.hotkey.isBound) {
        widget.onChanged(const Hotkey.none());
      }
      return KeyEventResult.handled;
    }

    if (widget.keyOf case final read?) {
      final hotkey = read(event.logicalKey);
      if (hotkey == null) {
        setState(() => _refused = l10n.pttKeyCannotBind);
      } else {
        _bind(hotkey);
      }
      return KeyEventResult.handled;
    }

    final key = widget.inApp
        ? appVirtualKeyFor(event.logicalKey)
        : virtualKeyFor(event.logicalKey);
    // Modifiers arrive as key presses of their own while the chord is being
    // built. Ignoring them is what lets somebody hold Ctrl+Shift and then reach
    // for the letter.
    if (key == null) return KeyEventResult.handled;

    final hotkey = Hotkey(modifiers: _heldModifiers, key: key);

    if (!isBindable(hotkey)) {
      setState(() => _refused = l10n.letterDigitOwnWould);
      return KeyEventResult.handled;
    }

    _bind(hotkey);
    return KeyEventResult.handled;
  }

  int get _heldModifiers {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    return widget.inApp ? appModifiersFrom(pressed) : modifiersFrom(pressed);
  }

  /// Whether the Windows or Command key is held without counting as Ctrl.
  bool get _metaIgnored {
    if (widget.inApp && !kIsWeb && Platform.isMacOS) return false;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    return pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight);
  }

  void _setCapturing(bool capturing) {
    if (capturing == _capturing) return;
    _capturing = capturing;
    final router = GestureBinding.instance.pointerRouter;
    if (capturing) {
      HotkeyCapture.begin(this);
      router.addGlobalRoute(_onPointer);
    } else {
      router.removeGlobalRoute(_onPointer);
      HotkeyCapture.end(this);
    }
  }

  void _bind(Hotkey hotkey) {
    setState(() {
      _setCapturing(false);
      _refused = null;
    });
    _focus.unfocus();
    widget.onChanged(hotkey);
  }

  /// A mouse button pressed while the field is waiting, wherever the pointer
  /// is: the field may have shrunk away from under it to fit the prompt.
  void _onPointer(PointerEvent event) {
    if (event is! PointerDownEvent || event.kind != PointerDeviceKind.mouse) {
      return;
    }
    final read = widget.buttonOf;
    final hotkey = read != null
        ? read(event.buttons)
        : mouseHotkeyFor(event.buttons, _heldModifiers);
    if (hotkey == null) return;
    // No chord holds the Windows or Command key. Left out, this would bind
    // the bare button, which is not what was pressed.
    if (read == null && _metaIgnored) {
      setState(() => _refused = l10n.hotkeyOnlyModifiers);
      return;
    }
    _bind(hotkey);
  }

  void _startCapture() {
    setState(() {
      _setCapturing(true);
      _refused = null;
    });
    _focus.requestFocus();
  }

  Widget _floating(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final bound = widget.hotkey.isBound;
    final warning = _refused ?? widget.problem;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, row) => Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    style: text.messageBody.copyWith(color: colors.textHeader),
                  ),
                ),
                if (widget.inline case final words?) ...[
                  // A third and the field's half: both fit in a narrow row.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: row.maxWidth / 3),
                    child: Text(
                      words,
                      style: text.timestamp.copyWith(
                        fontSize: text.sized(12),
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Focus(
                  focusNode: _focus,
                  onKeyEvent: _onKey,
                  onFocusChange: (focused) {
                    if (!focused && _capturing) {
                      setState(() => _setCapturing(false));
                    }
                  },
                  child: ConstrainedBox(
                    // Wide enough for the whole chord: cut short, mouse
                    // buttons 4 and 5 read the same.
                    constraints: BoxConstraints(
                      minWidth: 120,
                      maxWidth: (row.maxWidth / 2).clamp(120, 280),
                      minHeight: 30,
                      maxHeight: 30,
                    ),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        minimumSize: const Size(120, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        side: BorderSide(
                          color: _capturing
                              ? colors.accent
                              : warning != null
                              ? colors.warning
                              : colors.textHeader.withValues(alpha: 0.14),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                      onPressed: _startCapture,
                      child: Text(
                        _capturing
                            ? widget.prompt ?? l10n.pressChord
                            : widget
                                  .labelOf(widget.hotkey)
                                  .replaceAll(' + ', '+'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.timestamp.copyWith(
                          fontSize: text.sized(12.5),
                          fontWeight: bound ? FontWeight.w600 : FontWeight.w400,
                          color: _capturing
                              ? colors.accent
                              : bound
                              ? colors.textHeader
                              : colors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                warning,
                style: text.timestamp.copyWith(color: colors.warning),
              ),
            )
          else if (widget.hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                widget.hint!,
                style: text.timestamp.copyWith(color: colors.textMuted),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _floating(context);
  }
}
