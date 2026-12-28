// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../common/context_card.dart';
import '../../common/hoverable.dart';
import '../../common/mxc_image.dart';
import '../emoji_data.dart';
import '../emoji_shortcodes.dart';
import '../../../l10n/l10n.dart';
import '../../phone/phone_layout.dart';
import '../../common/emoji_text.dart';

/// A sticker from an image pack, ready to send.
@immutable
class StickerChoice {
  const StickerChoice({
    required this.shortcode,
    required this.image,
    required this.pack,
  });

  final String shortcode;
  final ImagePackImageContent image;
  final String pack;

  String get label => image.body ?? shortcode;
}

/// The skin tone the picker puts on people and hands, 0 for none.
class SkinTone extends Notifier<int> {
  static const _key = 'emoji_skin_tone_v1';

  @override
  int build() => (ref.watch(prefsProvider).getInt(_key) ?? 0).clamp(
    0,
    skinToneModifiers.length,
  );

  void next() {
    state = (state + 1) % (skinToneModifiers.length + 1);
    unawaited(ref.read(prefsProvider).setInt(_key, state));
  }
}

final skinToneProvider = NotifierProvider<SkinTone, int>(SkinTone.new);

/// The sticker packs this room offers: the account's own, the rooms the
/// account has enabled packs from, and the room's (and its spaces') packs.
List<({String name, List<StickerChoice> stickers})> stickerPacks(Room room) {
  final packs = room.getImagePacks(ImagePackUsage.sticker);
  return [
    for (final MapEntry(key: slug, value: pack) in packs.entries)
      if (pack.images.isNotEmpty)
        (
          name: pack.pack.displayName ?? slug,
          stickers: [
            for (final MapEntry(key: code, value: image) in pack.images.entries)
              StickerChoice(
                shortcode: code,
                image: image,
                pack: pack.pack.displayName ?? slug,
              ),
          ],
        ),
  ];
}

/// Opens the emoji and sticker picker above [anchor], right-aligned with it.
///
/// Emoji go into the box through [onEmoji] and the picker stays open, so
/// several can be picked in a row; a sticker is sent at once and closes it.
Future<void> showEmojiPicker(
  BuildContext anchor, {
  required String roomId,
  required ValueChanged<String> onEmoji,
  required ValueChanged<StickerChoice> onSticker,
}) {
  const width = 372.0;
  final box = anchor.findRenderObject() as RenderBox?;
  final topRight = box?.localToGlobal(Offset(box.size.width, 0));
  return showContextCard<void>(
    anchor,
    above: true,
    width: width,
    at: topRight == null ? null : Offset(topRight.dx - width, topRight.dy),
    builder: (context) => EmojiPicker(
      roomId: roomId,
      onEmoji: onEmoji,
      onSticker: (sticker) {
        Navigator.of(context).pop();
        onSticker(sticker);
      },
    ),
  );
}

enum _Kind { emoji, stickers }

class EmojiPicker extends ConsumerStatefulWidget {
  const EmojiPicker({
    super.key,
    required String this.roomId,
    required this.onEmoji,
    required ValueChanged<StickerChoice> this.onSticker,
  });

  /// The same card for reacting to a message. The quick reactions take the
  /// place of the sticker switch, because a sticker can't be a reaction, and
  /// text the search doesn't know can be sent as it stands: the spec allows
  /// any text as a reaction, and other clients send words.
  const EmojiPicker.reaction({super.key, required ValueChanged<String> onReact})
    : roomId = null,
      onEmoji = onReact,
      onSticker = null;

  /// The room whose stickers are on offer; null when picking a reaction.
  final String? roomId;
  final ValueChanged<String> onEmoji;

  /// Null when picking a reaction.
  final ValueChanged<StickerChoice>? onSticker;

  bool get _reacting => onSticker == null;

  @override
  ConsumerState<EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends ConsumerState<EmojiPicker> {
  final _search = TextEditingController();
  _Kind _kind = _Kind.emoji;
  String _query = '';

  /// The category on show; -1 is "Recent".
  int _category = -1;

  /// What the pointer is over, for the line at the bottom.
  ({String preview, String name, String detail, String? mxc})? _hover;

  @override
  void initState() {
    super.initState();
    if (_recent.isEmpty) _category = 0;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _recent {
    final counts = ref.read(clientProvider).recentEmojis;
    final sorted = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return sorted.take(27).toList();
  }

  /// The reaction offered when the search finds nothing — kept short, because
  /// a sentence as a reaction is a message in the wrong place.
  String? get _customReaction {
    final text = _search.text.trim();
    if (!widget._reacting || text.isEmpty || text.characters.length > 16) {
      return null;
    }
    return text;
  }

  void _pickEmoji(String emoji) {
    widget.onEmoji(emoji);
    final client = ref.read(clientProvider);
    // Shared with Element through the same account data. A failure only
    // costs the "Recent" order.
    unawaited(
      client.addRecentEmoji(emoji).catchError((Object error) {
        debugPrint('Could not record a recent emoji: $error');
      }),
    );
  }

  void _hoverEmoji(String emoji, int tone) {
    final entry = emojiEntry(emoji);
    setState(
      () => _hover = (
        preview: withSkinTone(emoji, tone),
        name: entry == null ? emoji : emojiLabel(entry),
        // What to type for it in the composer.
        detail: emojiShortcode(emoji) ?? '',
        mxc: null,
      ),
    );
  }

  /// Whether the reaction card is a sheet on a phone, where it is used with a
  /// finger.
  bool get _roomy => widget._reacting && isPhoneLayout(context);

  @override
  Widget build(BuildContext context) {
    final tone = ref.watch(skinToneProvider);
    final roomId = widget.roomId;
    final room = roomId == null
        ? null
        : ref.read(clientProvider).getRoomById(roomId);

    return ContextCardSurface(
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // On a small phone the keyboard leaves no room for more than the
          // search and what it finds. A screen that is low by itself, like a
          // phone on its side, scrolls the whole card instead.
          final low = _roomy && constraints.maxHeight < 300;
          final tight = low && MediaQuery.viewInsetsOf(context).bottom > 0;
          final card = CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(context).pop(),
            },
            child: Column(
              key: Key(widget._reacting ? 'reaction_picker' : 'emoji_picker'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                if (!tight)
                  if (widget._reacting)
                    _QuickReactions(
                      height: _roomy ? 46 : 34,
                      onHover: (emoji) => _hoverEmoji(emoji, 0),
                      onPick: _pickEmoji,
                    )
                  else
                    _Segments(
                      selected: _kind,
                      onPick: (kind) => setState(() {
                        _kind = kind;
                        _hover = null;
                      }),
                    ),
                _SearchField(
                  // Keeps the focus when the rows around it come and go.
                  key: const ValueKey('search'),
                  controller: _search,
                  height: _roomy ? kPhoneTouchTarget : null,
                  hint: _kind == _Kind.emoji
                      ? l10n.searchEmoji
                      : l10n.searchStickers,
                  onChanged: (value) => setState(() {
                    _query = value.trim().toLowerCase();
                    _hover = null;
                  }),
                  onSubmitted: () {
                    if (_kind == _Kind.emoji) {
                      final found = searchEmoji(_query);
                      if (found.isNotEmpty) {
                        _pickEmoji(withSkinTone(found.first, tone));
                      } else if (_customReaction case final custom?) {
                        widget.onEmoji(custom);
                      }
                    }
                  },
                ),
                if (_kind == _Kind.emoji)
                  ..._emojiBody(context, tone, tight: tight)
                else
                  ..._stickerBody(context, room),
                if (!tight)
                  _Footer(
                    hover: _hover,
                    showTone: _kind == _Kind.emoji,
                    tone: tone,
                    onTone: () => ref.read(skinToneProvider.notifier).next(),
                  ),
              ],
            ),
          );
          if (!_roomy) return card;
          // Always there, so the search keeps its focus as the keyboard comes
          // and goes.
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: low && !tight ? 360 : constraints.maxHeight,
              ),
              child: card,
            ),
          );
        },
      ),
    );
  }

  List<Widget> _emojiBody(
    BuildContext context,
    int tone, {
    required bool tight,
  }) {
    final recent = _recent;
    final searching = _query.isNotEmpty;
    final categoryHeight = _roomy ? kPhoneTouchTarget : 28.0;
    final custom = _customReaction;
    final List<String> list;
    final String section;
    if (searching) {
      list = searchEmoji(_query);
      section = l10n.resultsQuery(_query);
    } else if (_category < 0) {
      // They are stored as they were sent. Here the switch below decides the
      // tone, so the same hand in two tones is one entry.
      list = {
        for (final emoji in recent) emojiEntry(emoji)?.emoji ?? emoji,
      }.toList();
      section = l10n.recent;
    } else {
      list = [for (final e in emojiCategories[_category].emoji) e.emoji];
      section = emojiCategories[_category].name;
    }

    return [
      if (!tight)
        Row(
          children: [
            if (recent.isNotEmpty)
              Expanded(
                child: _CategoryButton(
                  glyph: '🕘',
                  name: l10n.recent,
                  height: categoryHeight,
                  selected: !searching && _category < 0,
                  onTap: () => setState(() {
                    _category = -1;
                    _search.clear();
                    _query = '';
                  }),
                ),
              ),
            for (final (index, category) in emojiCategories.indexed)
              Expanded(
                child: _CategoryButton(
                  glyph: category.emoji.first.emoji,
                  name: category.name,
                  height: categoryHeight,
                  selected: !searching && _category == index,
                  onTap: () => setState(() {
                    _category = index;
                    _search.clear();
                    _query = '';
                  }),
                ),
              ),
          ],
        ),
      _SectionLabel(section),
      _Body(
        // Stays the same one when the keyboard goes: a tap on a result closes
        // it, and the tap must still land.
        key: const ValueKey('body'),
        height: _roomy ? 264 : 192,
        child: list.isEmpty && custom != null
            ? Align(
                alignment: Alignment.topCenter,
                child: _CustomReaction(
                  text: custom,
                  height: _roomy ? kPhoneTouchTarget : 36,
                  onTap: () => widget.onEmoji(custom),
                ),
              )
            : list.isEmpty
            ? Center(
                child: Text(
                  l10n.noEmojiFound,
                  style: context.text.timestamp.copyWith(
                    color: context.colors.textMuted,
                  ),
                ),
              )
            : GridView.count(
                // Every section starts at its top.
                key: ValueKey(section),
                crossAxisCount: 9,
                padding: EdgeInsets.zero,
                children: [
                  for (final emoji in list)
                    _Cell(
                      key: Key('emoji_$emoji'),
                      label: withSkinTone(emoji, tone),
                      onHover: () => _hoverEmoji(emoji, tone),
                      onTap: () => _pickEmoji(withSkinTone(emoji, tone)),
                      child: EmojiText(
                        withSkinTone(emoji, tone),
                        symbolsToo: true,
                        style: const TextStyle(fontSize: 22),
                      ),
                    ),
                ],
              ),
      ),
    ];
  }

  List<Widget> _stickerBody(BuildContext context, Room? room) {
    final colors = context.colors;
    final packs = room == null ? const [] : stickerPacks(room);
    final stickers = [
      for (final pack in packs)
        for (final sticker in pack.stickers)
          if (_query.isEmpty ||
              sticker.shortcode.toLowerCase().contains(_query) ||
              sticker.label.toLowerCase().contains(_query))
            sticker,
    ];
    final section = packs.isEmpty
        ? l10n.stickers
        : packs.length == 1
        ? packs.single.name
        : l10n.packscountStickerPacks(packs.length);

    return [
      _SectionLabel(section),
      _Body(
        height: 230,
        child: stickers.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    packs.isEmpty
                        ? l10n.noStickerPacksHere
                        : l10n.noStickersFound,
                    textAlign: TextAlign.center,
                    style: context.text.timestamp.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ),
              )
            : GridView.count(
                crossAxisCount: 4,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                padding: EdgeInsets.zero,
                children: [
                  for (final sticker in stickers)
                    _Cell(
                      key: Key('sticker_${sticker.shortcode}'),
                      label: sticker.label,
                      onHover: () => setState(
                        () => _hover = (
                          preview: '',
                          name: sticker.label,
                          detail: l10n.sendsStickerPack(sticker.pack),
                          mxc: sticker.image.url.toString(),
                        ),
                      ),
                      onTap: () => widget.onSticker?.call(sticker),
                      child: MxcThumbnail(
                        mxc: sticker.image.url.toString(),
                        size: 72,
                      ),
                    ),
                ],
              ),
      ),
    ];
  }
}

/// The scrolling part of the card: [height] tall, or less where the window
/// has no room for that.
class _Body extends StatelessWidget {
  const _Body({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => Flexible(
    child: SizedBox(height: height, child: child),
  );
}

/// The usual reactions, always one click away, in the tray the composer's
/// picker has its switch in.
///
/// Without a skin tone, so that they join the 👍 others have already given
/// instead of starting a second one.
class _QuickReactions extends StatelessWidget {
  const _QuickReactions({
    required this.height,
    required this.onHover,
    required this.onPick,
  });

  final double height;
  final ValueChanged<String> onHover;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: ShapeDecoration(
        color: context.colors.inputBackground,
        shape: context.shapes.row(),
      ),
      child: Row(
        children: [
          for (final emoji in quickReactions)
            Expanded(
              child: SizedBox(
                height: height,
                child: _Cell(
                  key: Key('quick_reaction_$emoji'),
                  label: emoji,
                  onHover: () => onHover(emoji),
                  onTap: () => onPick(emoji),
                  child: EmojiText(
                    emoji,
                    symbolsToo: true,
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Offers to react with what was typed into the search.
class _CustomReaction extends StatelessWidget {
  const _CustomReaction({
    required this.text,
    required this.height,
    required this.onTap,
  });

  final String text;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Hoverable(
      key: const Key('reaction_picker_custom'),
      onTap: onTap,
      builder: (context, hovered) => Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: ShapeDecoration(
          color: hovered ? colors.cardSelected : colors.listItemHover,
          shape: context.shapes.rounded(6),
        ),
        child: Row(
          spacing: 10,
          children: [
            Icon(
              Icons.add_reaction_outlined,
              size: 16,
              color: colors.textMuted,
            ),
            Expanded(
              child: EmojiText(
                l10n.reactCustom(text),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.inputText.copyWith(
                  color: colors.textHeader,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Segments extends StatelessWidget {
  const _Segments({required this.selected, required this.onPick});

  final _Kind selected;
  final ValueChanged<_Kind> onPick;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: ShapeDecoration(
        color: colors.inputBackground,
        shape: shapes.row(),
      ),
      child: Row(
        children: [
          for (final (kind, label) in [
            (_Kind.emoji, l10n.emoji),
            (_Kind.stickers, l10n.stickers),
          ])
            Expanded(
              child: Hoverable(
                key: Key('emoji_picker_${kind.name}'),
                onTap: () => onPick(kind),
                builder: (context, hovered) => AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 26,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: kind == selected
                        ? colors.cardSelected
                        : hovered
                        ? colors.listItemHover
                        : null,
                    shape: shapes.rounded(6),
                  ),
                  child: Text(
                    label,
                    style: context.text.timestamp.copyWith(
                      fontWeight: FontWeight.w600,
                      color: kind == selected || hovered
                          ? colors.textHeader
                          : colors.textMuted,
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

class _SearchField extends StatelessWidget {
  const _SearchField({
    super.key,
    required this.controller,
    this.height,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;

  /// Null for as tall as the text needs.
  final double? height;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: height,
      alignment: height == null ? null : Alignment.center,
      decoration: ShapeDecoration(
        color: colors.inputBackground,
        shape: context.shapes.row(),
      ),
      child: TextField(
        key: const Key('emoji_picker_search'),
        controller: controller,
        // On a phone the keyboard would come up over the emoji.
        autofocus: !isPhoneLayout(context),
        onChanged: onChanged,
        onSubmitted: (_) => onSubmitted(),
        style: context.text.inputText,
        cursorColor: colors.textHeader,
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: context.text.inputText.copyWith(color: colors.textFaint),
          prefixIcon: Icon(Icons.search, size: 16, color: colors.textMuted),
          prefixIconConstraints: const BoxConstraints(minWidth: 32),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
        ),
      ),
    );
  }
}

class _CategoryButton extends StatelessWidget {
  const _CategoryButton({
    required this.glyph,
    required this.name,
    required this.height,
    required this.selected,
    required this.onTap,
  });

  final String glyph;
  final String name;
  final double height;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: name,
      child: Hoverable(
        onTap: onTap,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: height,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected
                ? colors.cardSelected
                : hovered
                ? colors.listItemHover
                : null,
            shape: context.shapes.rounded(6),
          ),
          child: Opacity(
            opacity: selected || hovered ? 1 : 0.6,
            child: EmojiText(
              glyph,
              symbolsToo: true,
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
    child: Text(
      text.toUpperCase(),
      style: context.text.sectionHeader,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _Cell extends StatelessWidget {
  const _Cell({
    super.key,
    required this.label,
    required this.child,
    required this.onTap,
    required this.onHover,
  });

  /// What a screen reader says. For an emoji that is the emoji itself: the
  /// reader knows its name, in the user's language.
  final String label;
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback onHover;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      child: MouseRegion(
        onEnter: (_) => onHover(),
        child: Hoverable(
          onTap: onTap,
          builder: (context, hovered) => AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: hovered ? context.colors.listItemHover : null,
              shape: context.shapes.rounded(6),
            ),
            child: AnimatedScale(
              scale: hovered ? 1.12 : 1,
              duration: const Duration(milliseconds: 120),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.hover,
    required this.showTone,
    required this.tone,
    required this.onTone,
  });

  final ({String preview, String name, String detail, String? mxc})? hover;
  final bool showTone;
  final int tone;
  final VoidCallback onTone;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hover = this.hover;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 2, 0),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.divider)),
      ),
      child: SizedBox(
        height: 34,
        child: Row(
          children: [
            SizedBox(
              width: 32,
              child: hover == null
                  ? null
                  : hover.mxc != null
                  ? MxcThumbnail(mxc: hover.mxc!, size: 30)
                  : EmojiText(
                      hover.preview,
                      symbolsToo: true,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 24),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: hover == null
                  ? Text(
                      l10n.pointOneSeeName,
                      style: context.text.timestamp.copyWith(
                        color: colors.textMuted,
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        EmojiText(
                          hover.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.timestamp.copyWith(
                            color: colors.textHeader,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        EmojiText(
                          hover.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.timestamp.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
            ),
            if (showTone)
              Tooltip(
                message: l10n.skinTone,
                child: Hoverable(
                  key: const Key('emoji_picker_tone'),
                  onTap: onTone,
                  builder: (context, hovered) => Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: ShapeDecoration(
                      color: hovered ? colors.listItemHover : null,
                      shape: context.shapes.rounded(9),
                    ),
                    child: EmojiText(
                      withSkinTone('✋', tone),
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
