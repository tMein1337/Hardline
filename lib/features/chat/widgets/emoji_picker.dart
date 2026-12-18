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
import '../../../l10n/l10n.dart';
import '../../phone/phone_layout.dart';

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
    required this.roomId,
    required this.onEmoji,
    required this.onSticker,
  });

  final String roomId;
  final ValueChanged<String> onEmoji;
  final ValueChanged<StickerChoice> onSticker;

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

  void _hoverEmoji(String emoji) {
    final entry = emojiEntry(emoji);
    final label = entry == null ? null : emojiLabel(entry);
    setState(
      () => _hover = (
        preview: emoji,
        name: label?.name ?? emoji,
        detail: label?.shortcode ?? '',
        mxc: null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = ref.watch(skinToneProvider);
    final room = ref.read(clientProvider).getRoomById(widget.roomId);

    return ContextCardSurface(
      padding: const EdgeInsets.all(8),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
        },
        child: Column(
          key: const Key('emoji_picker'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            _Segments(
              selected: _kind,
              onPick: (kind) => setState(() {
                _kind = kind;
                _hover = null;
              }),
            ),
            _SearchField(
              controller: _search,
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
                  }
                }
              },
            ),
            if (_kind == _Kind.emoji)
              ..._emojiBody(context, tone)
            else
              ..._stickerBody(context, room),
            _Footer(
              hover: _hover,
              showTone: _kind == _Kind.emoji,
              tone: tone,
              onTone: () => ref.read(skinToneProvider.notifier).next(),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _emojiBody(BuildContext context, int tone) {
    final recent = _recent;
    final searching = _query.isNotEmpty;
    final List<String> list;
    final String section;
    if (searching) {
      list = searchEmoji(_query);
      section = l10n.resultsQuery(_query);
    } else if (_category < 0) {
      list = recent;
      section = l10n.recent;
    } else {
      list = [for (final e in emojiCategories[_category].emoji) e.emoji];
      section = emojiCategories[_category].name;
    }

    return [
      Row(
        children: [
          if (recent.isNotEmpty)
            Expanded(
              child: _CategoryButton(
                glyph: '🕘',
                name: l10n.recent,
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
      SizedBox(
        height: 192,
        child: list.isEmpty
            ? Center(
                child: Text(
                  l10n.noEmojiFound,
                  style: context.text.timestamp.copyWith(
                    color: context.colors.textMuted,
                  ),
                ),
              )
            : GridView.count(
                crossAxisCount: 9,
                padding: EdgeInsets.zero,
                children: [
                  for (final emoji in list)
                    _Cell(
                      key: Key('emoji_$emoji'),
                      onHover: () => _hoverEmoji(withSkinTone(emoji, tone)),
                      onTap: () => _pickEmoji(withSkinTone(emoji, tone)),
                      child: Text(
                        withSkinTone(emoji, tone),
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
      SizedBox(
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
                      onHover: () => setState(
                        () => _hover = (
                          preview: '',
                          name: sticker.label,
                          detail: l10n.sendsStickerPack(sticker.pack),
                          mxc: sticker.image.url.toString(),
                        ),
                      ),
                      onTap: () => widget.onSticker(sticker),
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
                        ? (context.shapes.floating
                              ? colors.cardSelected
                              : colors.listItemSelected)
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
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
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
    required this.selected,
    required this.onTap,
  });

  final String glyph;
  final String name;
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
          height: 28,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected
                ? (context.shapes.floating
                      ? colors.cardSelected
                      : colors.listItemSelected)
                : hovered
                ? colors.listItemHover
                : null,
            shape: context.shapes.rounded(6),
          ),
          child: Opacity(
            opacity: selected || hovered ? 1 : 0.6,
            child: Text(glyph, style: const TextStyle(fontSize: 15)),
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
    required this.child,
    required this.onTap,
    required this.onHover,
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback onHover;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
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
                  : Text(
                      hover.preview,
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
                        Text(
                          hover.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.timestamp.copyWith(
                            color: colors.textHeader,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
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
                    child: Text(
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
