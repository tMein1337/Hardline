// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../theme/theme_context.dart';
import '../common/hoverable.dart';
import '../common/mx_avatar.dart';
import '../phone/phone_layout.dart';
import '../phone/phone_sheet.dart';
import '../rooms/room_members.dart';
import '../settings/settings_screen.dart';
import '../settings/widgets/settings_dialog.dart';
import '../common/emoji_text.dart';

/// Shows a [PeoplePickerFrame]: a dialog, or a sheet on a phone.
Future<void> showPeoplePicker(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  if (isPhoneLayout(context)) {
    return showPhoneSheet<void>(
      context,
      tall: true,
      builder: (context) => FloatingSettingsTheme(child: builder(context)),
    );
  }
  return showDialog<void>(context: context, builder: builder);
}

/// Picking people from a list that a text field narrows: who is picked, and
/// what the keys do.
mixin PeoplePicking<W extends StatefulWidget> on State<W> {
  final query = TextEditingController();
  late final queryFocus = FocusNode(onKeyEvent: _onKey)
    ..addListener(_focusChanged);

  /// In the order they were picked, by user id.
  final picked = <String, KnownPerson>{};

  /// Whether what was picked is on its way and cannot change.
  bool get locked;

  /// Somebody was picked or taken out again, or the text changed.
  void onPicking() {}

  /// Enter with somebody picked and nothing typed.
  void onEnter();

  /// Whether to go on with what is picked. Not with a name still in the
  /// search field: that person would be left out without a word.
  bool get canGo => !locked && picked.isNotEmpty && query.text.trim().isEmpty;

  /// Whether closing now would lose something.
  bool get hasInput => picked.isNotEmpty || query.text.trim().isNotEmpty;

  @override
  void dispose() {
    query.dispose();
    queryFocus
      ..removeListener(_focusChanged)
      ..dispose();
    super.dispose();
  }

  void _focusChanged() => setState(() {});

  /// Backspace in the empty field takes the last person out again.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.backspace ||
        query.text.isNotEmpty ||
        picked.isEmpty ||
        locked) {
      return KeyEventResult.ignored;
    }
    setState(() => picked.remove(picked.keys.last));
    return KeyEventResult.handled;
  }

  void toggle(KnownPerson person) {
    if (locked) return;
    setState(() {
      if (picked.remove(person.userId) == null) {
        picked[person.userId] = person;
      }
      query.clear();
      onPicking();
    });
  }

  /// Enter in the search field: takes the only match, or goes on once
  /// somebody is picked and nothing is typed.
  ///
  /// [matches] is how many people the text fits, also those who cannot be
  /// picked: with one of two left, the other may still be the one meant.
  void submitQuery(List<KnownPerson> offered, {int? matches}) {
    final typed = query.text.trim();
    if (typed.isEmpty) {
      onEnter();
      return;
    }
    // Counting those already picked: the other of two matches is not who was
    // meant.
    final meant =
        offered.where((person) => person.userId == typed).firstOrNull ??
        ((matches ?? offered.length) == 1 ? offered.firstOrNull : null);
    if (meant != null && !picked.containsKey(meant.userId)) toggle(meant);
    queryFocus.requestFocus();
  }

  /// Who is picked, and the text field to find more people with. [name]
  /// starts the keys of what is in it.
  Widget peopleField(
    BuildContext context, {
    required String name,
    required String hint,
    required VoidCallback onSubmitted,
    required double maxHeight,
    double inputWidth = 150,
  }) => GestureDetector(
    onTap: queryFocus.requestFocus,
    child: InputDecorator(
      isFocused: queryFocus.hasFocus,
      decoration: settingsFieldDecoration(context),
      child: ConstrainedBox(
        // Many people scroll here instead of pushing the list away.
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          reverse: true,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final person in picked.values)
                _PickedChip(
                  key: Key('${name}_picked_${person.userId}'),
                  person: person,
                  onTap: () => toggle(person),
                ),
              SizedBox(
                width: inputWidth,
                child: TextField(
                  key: Key('${name}_query'),
                  controller: query,
                  focusNode: queryFocus,
                  autofocus: true,
                  enabled: !locked,
                  style: context.text.inputText,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    contentPadding: EdgeInsets.zero,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    hintText: hint,
                    hintStyle: context.text.inputText.copyWith(
                      color: context.colors.textMuted,
                    ),
                  ),
                  onChanged: (_) => setState(onPicking),
                  onSubmitted: (_) => onSubmitted(),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The layout around picking people: title, field, list and buttons, for the
/// window and for the phone.
class PeoplePickerFrame extends StatelessWidget {
  const PeoplePickerFrame({
    super.key,
    required this.title,
    required this.field,
    required this.list,
    required this.go,
    required this.onCancel,
    this.listHeight = 276,
    this.extra,
    this.typing = false,
    this.error,
  });

  final String title;

  /// Built for the most height it may take.
  final Widget Function(double maxHeight) field;
  final Widget list;
  final double listHeight;

  /// Below the list. On a small phone it makes room while [typing].
  final Widget? extra;
  final bool typing;
  final Widget? error;

  /// The button that goes on.
  final Widget go;

  /// Null while it cannot be left.
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    if (isPhoneLayout(context)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The keyboard leaves a small phone little more than the list
            // of people needs.
            final tight = constraints.maxHeight < context.text.sized(420);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                if (!tight) PhonePickerTitle(title),
                field(tight ? 62 : 96),
                Expanded(child: list),
                if (!(tight && typing)) ?extra,
                ?error,
                go,
              ],
            );
          },
        ),
      );
    }
    return SettingsDialog(
      width: 440,
      title: title,
      scrolls: false,
      actions: [
        TextButton(onPressed: onCancel, child: Text(l10n.cancel)),
        go,
      ],
      children: [
        field(96),
        Flexible(
          child: SizedBox(height: listHeight, child: list),
        ),
        ?extra,
        ?error,
      ],
    );
  }
}

/// The heading of a picker's sheet on a phone.
class PhonePickerTitle extends StatelessWidget {
  const PhonePickerTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Text(
    title,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: context.text.title.copyWith(
      fontSize: context.text.sized(18),
      fontWeight: FontWeight.w700,
      color: context.colors.textHeader,
    ),
  );
}

/// The button of a picker that goes on, with a spinner while [busy].
class PickerGoButton extends StatelessWidget {
  const PickerGoButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: isPhoneLayout(context)
        ? FilledButton.styleFrom(minimumSize: const Size.fromHeight(48))
        : null,
    child: busy
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label),
  );
}

class _PickedChip extends StatelessWidget {
  const _PickedChip({super.key, required this.person, required this.onTap});

  final KnownPerson person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: l10n.removePersonName(person.name),
      excludeSemantics: true,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => Container(
          height: 28,
          padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
          decoration: ShapeDecoration(
            color: colors.textHeader.withValues(alpha: hovered ? 0.2 : 0.12),
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              MxAvatar(
                name: person.name,
                seed: person.userId,
                mxcUri: person.avatarMxc,
                size: 20,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: EmojiText(
                  person.name,
                  style: context.text.messageBody.copyWith(
                    fontSize: context.text.sized(13),
                    fontWeight: FontWeight.w500,
                    color: colors.textHeader,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(Icons.close, size: 13, color: colors.textHeader),
            ],
          ),
        ),
      ),
    );
  }
}

/// Somebody who can be picked, or has been.
class PersonPickRow extends StatelessWidget {
  const PersonPickRow({
    super.key,
    required this.person,
    required this.picked,
    required this.onTap,
  });

  final KnownPerson person;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: picked,
      child: Hoverable(
        onTap: onTap,
        focusable: true,
        builder: (context, hovered) => Container(
          height: (isPhoneLayout(context) ? 14 : 8) + context.text.sized(38),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: ShapeDecoration(
            color: hovered ? colors.listItemHover : null,
            shape: context.shapes.row(),
          ),
          child: Row(
            spacing: 12,
            children: [
              MxAvatar(
                name: person.name,
                seed: person.userId,
                mxcUri: person.avatarMxc,
                size: 32,
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EmojiText(
                      person.name,
                      style: context.text.messageBody.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.textHeader,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    // Two people can share a name.
                    if (person.userId != person.name)
                      Text(
                        person.userId,
                        style: context.text.timestamp.copyWith(
                          color: colors.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: picked ? colors.textHeader : null,
                  border: Border.all(
                    color: picked ? colors.textHeader : colors.textMuted,
                    width: 1.5,
                  ),
                ),
                child: picked
                    ? Icon(Icons.check, size: 14, color: colors.floatingSurface)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
