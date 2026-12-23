// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../notifications/notification_rules.dart';
import '../../notifications/push_routes.dart';
import '../../phone/phone_layout.dart';
import '../../../l10n/l10n.dart';

/// Settings › Notifications › Keywords: words that notify like a
/// mention, kept as push rules on the homeserver.
class KeywordSettings extends ConsumerStatefulWidget {
  const KeywordSettings({super.key});

  @override
  ConsumerState<KeywordSettings> createState() => _KeywordSettingsState();
}

class _KeywordSettingsState extends ConsumerState<KeywordSettings> {
  final _field = TextEditingController();
  final _focus = FocusNode();

  /// Keywords with a request on the way, so each shows it is being worked on
  /// and cannot be clicked twice.
  final Set<String> _working = {};
  bool _adding = false;
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_adding) return;
    final word = normalizeKeyword(_field.text);
    if (word == null) {
      _field.clear();
      return;
    }
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final added = await ref.read(notificationRulesProvider).addKeyword(word);
      if (!mounted) return;
      if (!added) {
        setState(() => _error = l10n.wordKeywordAlready(word));
      }
      _field.clear();
      _focus.requestFocus();
    } catch (error) {
      if (mounted) setState(() => _error = l10n.couldNotAddWord(word, error));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _change(String word, Future<void> Function() change) async {
    setState(() {
      _working.add(word);
      _error = null;
    });
    try {
      await change();
    } catch (error) {
      if (mounted) {
        setState(() => _error = l10n.couldNotChangeWord(word, error));
      }
    } finally {
      if (mounted) setState(() => _working.remove(word));
    }
  }

  @override
  Widget build(BuildContext context) {
    final keywords = ref.watch(notificationKeywordsProvider);
    final rules = ref.read(notificationRulesProvider);
    final colors = context.colors;
    final note = context.text.timestamp.copyWith(
      color: colors.textMuted,
      height: 1.5,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.messageContainingOneThese, style: note),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: UnsavedInput(
                    unsaved: () => _field.text.trim().isNotEmpty,
                    child: TextField(
                      key: const Key('keyword_field'),
                      controller: _field,
                      focusNode: _focus,
                      enabled: !_adding,
                      style: context.text.messageBody,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: l10n.addKeyword,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: (_) => _add(),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const Key('keyword_add'),
                onPressed: _adding ? null : _add,
                child: Text(l10n.add, style: TextStyle(color: colors.accent)),
              ),
            ],
          ),
          if (keywords.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final keyword in keywords)
                  _KeywordChip(
                    keyword: keyword,
                    working: _working.contains(keyword.word),
                    onToggle: () => _change(
                      keyword.word,
                      () => rules.setKeywordEnabled(
                        keyword.word,
                        !keyword.enabled,
                      ),
                    ),
                    onRemove: () => _change(
                      keyword.word,
                      () => rules.removeKeyword(keyword.word),
                    ),
                  ),
              ],
            ),
          ],
          if (_error case final message?) ...[
            const SizedBox(height: 6),
            Text(
              message,
              key: const Key('keyword_error'),
              style: context.text.timestamp.copyWith(color: colors.danger),
            ),
          ],
        ],
      ),
    );
  }
}

/// One keyword: click the word to pause or resume it, the cross to remove it.
class _KeywordChip extends StatelessWidget {
  const _KeywordChip({
    required this.keyword,
    required this.working,
    required this.onToggle,
    required this.onRemove,
  });

  final NotificationKeyword keyword;
  final bool working;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final paused = !keyword.enabled;
    final phone = isPhoneLayout(context);

    return Opacity(
      opacity: working ? 0.5 : 1,
      child: IgnorePointer(
        ignoring: working,
        child: Container(
          key: Key('keyword_${keyword.word}'),
          height: phone ? kPhoneTouchTarget + 2 : 28,
          padding: phone ? null : const EdgeInsets.only(left: 10, right: 4),
          decoration: ShapeDecoration(
            color: colors.inputBackgroundAlt,
            shape: shapes.rounded(
              phone ? 22 : 14,
              BorderSide(color: paused ? colors.divider : colors.cardBorder),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: AppTooltip(
                  message: paused
                      ? l10n.pausedClickNotifyAgain
                      : l10n.clickPauseWithoutRemoving,
                  child: Hoverable(
                    key: Key('keyword_toggle_${keyword.word}'),
                    onTap: onToggle,
                    builder: (context, hovered) => _target(
                      phone,
                      const EdgeInsets.only(left: 14, right: 4),
                      Text(
                        keyword.word,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.messageBody.copyWith(
                          fontSize: context.text.sized(13),
                          color: paused
                              ? colors.textFaint
                              : hovered
                              ? colors.textHeader
                              : colors.textPrimary,
                          decoration: paused
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (!phone) const SizedBox(width: 4),
              AppTooltip(
                message: l10n.remove,
                child: Hoverable(
                  key: Key('keyword_remove_${keyword.word}'),
                  onTap: onRemove,
                  builder: (context, hovered) => _target(
                    phone,
                    EdgeInsets.zero,
                    Icon(
                      Icons.close,
                      size: phone ? 18 : 14,
                      color: hovered ? colors.danger : colors.textFaint,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// On a phone, [child] fills the chip's height so a finger can hit it.
  static Widget _target(bool phone, EdgeInsets padding, Widget child) => phone
      ? Container(
          constraints: const BoxConstraints(
            minWidth: kPhoneTouchTarget,
            minHeight: kPhoneTouchTarget,
          ),
          padding: padding,
          // Only as wide as the word.
          child: Center(widthFactor: 1, child: child),
        )
      : child;
}
