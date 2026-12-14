// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/hoverable.dart';
import '../widgets/composer_card.dart';
import 'poll_draft.dart';
import '../../../l10n/l10n.dart';

/// The poll being written, as a block in the composer card: the question,
/// one line per answer, and whether results show before the poll ends.
class PollBlock extends ConsumerStatefulWidget {
  const PollBlock({super.key, required this.roomId});

  final String roomId;

  @override
  ConsumerState<PollBlock> createState() => _PollBlockState();
}

class _PollBlockState extends ConsumerState<PollBlock> {
  late final TextEditingController _question;
  final _options = <TextEditingController>[];
  final _questionFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    final draft =
        ref.read(roomPollDraftProvider(widget.roomId)) ?? const PollDraft();
    _question = TextEditingController(text: draft.question);
    for (final option in draft.options) {
      _options.add(TextEditingController(text: option));
    }
    // A fresh poll is a request to type its question.
    if (draft.question.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _questionFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _question.dispose();
    for (final option in _options) {
      option.dispose();
    }
    _questionFocus.dispose();
    super.dispose();
  }

  PollDraft get _draft =>
      ref.read(roomPollDraftProvider(widget.roomId)) ?? const PollDraft();

  void _store({bool? disclosed}) {
    ref
        .read(pollDraftsProvider.notifier)
        .set(
          widget.roomId,
          _draft.copyWith(
            question: _question.text,
            options: [for (final option in _options) option.text],
            disclosed: disclosed,
          ),
        );
  }

  void _addOption() {
    if (_options.length >= PollDraft.maxOptions) return;
    setState(() => _options.add(TextEditingController()));
    _store();
  }

  void _removeOption(int index) {
    if (_options.length <= 2) return;
    setState(() => _options.removeAt(index).dispose());
    _store();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final draft = ref.watch(roomPollDraftProvider(widget.roomId));
    if (draft == null) return const SizedBox.shrink();
    final small = context.text.timestamp;

    return ComposerBlock(
      key: const Key('composer_poll'),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart_rounded, size: 16, color: colors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.poll,
                  style: context.text.messageBody.copyWith(
                    color: colors.textHeader,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Hoverable(
                key: const Key('composer_poll_kind'),
                onTap: () => _store(disclosed: !draft.disclosed),
                builder: (context, hovered) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: ShapeDecoration(
                    color: hovered ? colors.listItemHover : null,
                    shape: context.shapes.rounded(6),
                  ),
                  child: Text(
                    draft.disclosed
                        ? l10n.resultsVisibleWhileVoting
                        : l10n.resultsAfterPollEnds,
                    style: small.copyWith(
                      color: hovered ? colors.textHeader : colors.textMuted,
                    ),
                  ),
                ),
              ),
              ComposerIconButton(
                key: const Key('composer_poll_remove'),
                icon: Icons.close,
                size: 14,
                tooltip: l10n.removePoll,
                onPressed: () =>
                    ref.read(pollDraftsProvider.notifier).clear(widget.roomId),
              ),
            ],
          ),
          _PollField(
            key: const Key('composer_poll_question'),
            controller: _question,
            focusNode: _questionFocus,
            hint: l10n.askQuestion,
            onChanged: (_) => _store(),
          ),
          for (final (index, option) in _options.indexed)
            Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.textMuted, width: 1.5),
                  ),
                ),
                Expanded(
                  child: _PollField(
                    key: Key('composer_poll_option_$index'),
                    controller: option,
                    hint: l10n.optionIndexNumber(index + 1),
                    outlined: true,
                    onChanged: (_) => _store(),
                    onSubmitted: index == _options.length - 1
                        ? (_) => _addOption()
                        : null,
                  ),
                ),
                if (_options.length > 2)
                  ComposerIconButton(
                    icon: Icons.close,
                    size: 12,
                    tooltip: l10n.removeOption,
                    onPressed: () => _removeOption(index),
                  ),
              ],
            ),
          if (_options.length < PollDraft.maxOptions)
            Align(
              alignment: Alignment.centerLeft,
              child: Hoverable(
                key: const Key('composer_poll_add_option'),
                onTap: _addOption,
                builder: (context, hovered) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: ShapeDecoration(
                    color: hovered ? colors.listItemHover : null,
                    shape: context.shapes.rounded(6),
                  ),
                  child: Text(
                    l10n.addOption,
                    style: small.copyWith(
                      color: hovered ? colors.textHeader : colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PollField extends StatelessWidget {
  const _PollField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.focusNode,
    this.outlined = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final bool outlined;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shape = context.shapes.rounded(
      8,
      outlined ? BorderSide(color: colors.divider) : BorderSide.none,
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: outlined ? null : colors.inputBackground,
        shape: shape,
      ),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: context.text.inputText,
        cursorColor: colors.textHeader,
        maxLength: 340,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: context.text.inputText.copyWith(color: colors.textFaint),
          counterText: '',
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
        ),
      ),
    );
  }
}
