// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/matrix/space_children.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/palettes.dart';
import '../../shell/selection_providers.dart';
import '../../spaces/space_summary.dart';
import '../../../l10n/l10n.dart';

enum ChatBackdrop {
  none,
  aurora,
  ember,
  dots,
  image;

  const ChatBackdrop();

  String get label => switch (this) {
    ChatBackdrop.none => l10n.none,
    ChatBackdrop.aurora => l10n.aurora,
    ChatBackdrop.ember => l10n.ember,
    ChatBackdrop.dots => l10n.dots,
    ChatBackdrop.image => l10n.image,
  };
}

/// What is drawn behind the messages in the floating layouts.
@immutable
class ChatBackground {
  const ChatBackground({
    this.kind = ChatBackdrop.aurora,
    this.imagePath,
    this.dim = 0.3,
  });

  final ChatBackdrop kind;

  /// A picture on this computer, for [ChatBackdrop.image]. Never uploaded and
  /// never put in a theme file.
  final String? imagePath;

  /// How much darker the background is drawn, 0–0.8.
  final double dim;

  static const maxDim = 0.8;

  ChatBackground copyWith({
    ChatBackdrop? kind,
    String? imagePath,
    double? dim,
  }) {
    final next = kind ?? this.kind;
    return ChatBackground(
      kind: next,
      // A path only goes with a picture that shows.
      imagePath: next == ChatBackdrop.image
          ? imagePath ?? this.imagePath
          : null,
      dim: dim ?? this.dim,
    );
  }

  bool showsImage(String path) =>
      kind == ChatBackdrop.image && imagePath == path;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (imagePath != null) 'image': imagePath,
    'dim': dim,
  };

  static ChatBackground fromJson(Object? json) {
    if (json is! Map) return const ChatBackground();
    final kind = ChatBackdrop.values.asNameMap()[json['kind']];
    final image = json['image'];
    final dim = json['dim'];
    final path =
        kind == ChatBackdrop.image && image is String && image.isNotEmpty
        ? image
        : null;
    return ChatBackground(
      kind: kind == ChatBackdrop.image && path == null
          ? ChatBackdrop.none
          : kind ?? ChatBackdrop.aurora,
      imagePath: path,
      dim: dim is num ? dim.toDouble().clamp(0.0, maxDim) : 0.3,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatBackground &&
      other.kind == kind &&
      other.imagePath == imagePath &&
      other.dim == dim;

  @override
  int get hashCode => Object.hash(kind, imagePath, dim);
}

/// The background everywhere, and the rooms and spaces with their own.
@immutable
class ChatBackgrounds {
  const ChatBackgrounds({
    this.global = const ChatBackground(),
    this.overrides = const {},
    this.images = const [],
  });

  final ChatBackground global;

  /// By room or space id.
  final Map<String, ChatBackground> overrides;

  /// The pictures on this computer to choose from, everywhere and for every
  /// room, the one added last first. Paths, like [ChatBackground.imagePath].
  final List<String> images;

  ChatBackgrounds copyWith({
    ChatBackground? global,
    Map<String, ChatBackground>? overrides,
    List<String>? images,
  }) => ChatBackgrounds(
    global: global ?? this.global,
    overrides: overrides ?? this.overrides,
    images: images ?? this.images,
  );

  Map<String, Object?> toJson() => {
    'global': global.toJson(),
    'overrides': {
      for (final MapEntry(:key, :value) in overrides.entries)
        key: value.toJson(),
    },
    'images': images,
  };

  static ChatBackgrounds fromJson(Object? json) {
    if (json is! Map) return const ChatBackgrounds();
    final rawOverrides = json['overrides'];
    final global = ChatBackground.fromJson(json['global']);
    final overrides = {
      if (rawOverrides is Map)
        for (final MapEntry(:key, :value) in rawOverrides.entries)
          if (key is String) key: ChatBackground.fromJson(value),
    };
    final images = json['images'];
    return ChatBackgrounds(
      global: global,
      overrides: overrides,
      images: {
        if (images is List)
          for (final path in images)
            if (path is String && path.isNotEmpty) path,
        // Settings from before there was a list have the pictures only where
        // they are used.
        ?global.imagePath,
        for (final background in overrides.values) ?background.imagePath,
      }.toList(),
    );
  }

  /// The room's own, else the space it is shown in, else any space it is in,
  /// else the global one.
  ChatBackground resolve(String roomId, {Iterable<String> spaces = const []}) {
    if (overrides[roomId] case final own?) return own;
    for (final space in spaces) {
      if (overrides[space] case final shared?) return shared;
    }
    return global;
  }
}

/// A picture taken off the list, with what it takes to put it back.
class RemovedImage {
  RemovedImage._(this.path);

  final String path;
  int _index = 0;

  /// The background everywhere before and after, if it showed the picture.
  (ChatBackground, ChatBackground)? _global;

  /// The rooms and spaces that showed it.
  final _overrides = <String, ChatBackground>{};

  /// Takes the picture out of [current] and notes where it was. Runs on what
  /// this window shows and again on what is on disk, where another window may
  /// have given it to more rooms.
  ChatBackgrounds _removeFrom(ChatBackgrounds current) {
    final index = current.images.indexOf(path);
    if (index >= 0) _index = index;
    var global = current.global;
    if (global.showsImage(path)) {
      final before = global;
      global = before.copyWith(kind: const ChatBackground().kind);
      _global = (before, global);
    }
    final kept = <String, ChatBackground>{};
    for (final MapEntry(:key, :value) in current.overrides.entries) {
      (value.showsImage(path) ? _overrides : kept)[key] = value;
    }
    return ChatBackgrounds(
      global: global,
      overrides: kept,
      images: [
        for (final image in current.images)
          if (image != path) image,
      ],
    );
  }

  ChatBackgrounds _putBackInto(ChatBackgrounds current) {
    final images = [...current.images];
    if (!images.contains(path)) {
      images.insert(_index.clamp(0, images.length), path);
    }
    final global = _global;
    return ChatBackgrounds(
      global: global != null && current.global == global.$2
          ? global.$1
          : current.global,
      overrides: {..._overrides, ...current.overrides},
      images: images,
    );
  }
}

class ChatBackgroundsController extends Notifier<ChatBackgrounds> {
  static const _key = 'chat_backgrounds_v1';

  /// Changes shown already but not yet written, oldest first.
  final _pending = <ChatBackgrounds Function(ChatBackgrounds)>[];
  bool _writing = false;

  @override
  ChatBackgrounds build() => _read(ref.watch(prefsProvider));

  static ChatBackgrounds _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null) return const ChatBackgrounds();
    try {
      return ChatBackgrounds.fromJson(jsonDecode(raw));
    } catch (_) {
      return const ChatBackgrounds();
    }
  }

  /// Shows [change] at once and writes it to the setting as it is on disk:
  /// another Hardline window may have added pictures since this one read it,
  /// and writing this window's copy back would lose them.
  void _change(ChatBackgrounds Function(ChatBackgrounds current) change) {
    state = change(state);
    _pending.add(change);
    if (!_writing) unawaited(_write(ref.read(prefsProvider)));
  }

  Future<void> _write(SharedPreferences prefs) async {
    _writing = true;
    try {
      while (_pending.isNotEmpty) {
        try {
          await prefs.reload();
        } catch (_) {
          // What this window knows is better than not saving at all.
        }
        var next = _read(prefs);
        final count = _pending.length;
        for (final change in _pending) {
          next = change(next);
        }
        if (ref.mounted) state = next;
        if (!await prefs.setString(_key, jsonEncode(next.toJson()))) {
          throw StateError('the preferences were not written');
        }
        _pending.removeRange(0, count);
      }
    } catch (error) {
      // They stay in line and go along with the next change.
      debugPrint('Could not save the chat backgrounds: $error');
    } finally {
      _writing = false;
    }
  }

  void setGlobal(ChatBackground background) =>
      _change((current) => current.copyWith(global: background));

  /// Gives [id], a room or a space, its own background; null goes back to
  /// the one it would otherwise have.
  void setFor(String id, ChatBackground? background) => _change((current) {
    final overrides = {...current.overrides};
    if (background == null) {
      overrides.remove(id);
    } else {
      overrides[id] = background;
    }
    return current.copyWith(overrides: overrides);
  });

  /// Offers the picture at [path] from now on, everywhere.
  void addImage(String path) => _change(
    (current) => current.images.contains(path)
        ? current
        : current.copyWith(images: [path, ...current.images]),
  );

  /// Takes the picture at [path] off the list; the file stays where it is.
  /// What showed it goes back to its default. For [restoreImage], gives what
  /// changed, or null if the picture was not on the list.
  RemovedImage? removeImage(String path) {
    if (!state.images.contains(path)) return null;
    final removed = RemovedImage._(path);
    _change(removed._removeFrom);
    return removed;
  }

  /// Takes a [removeImage] back, except where another background has been
  /// chosen since.
  void restoreImage(RemovedImage removed) => _change(removed._putBackInto);
}

final chatBackgroundsProvider =
    NotifierProvider<ChatBackgroundsController, ChatBackgrounds>(
      ChatBackgroundsController.new,
    );

/// The background for [roomId] as it is open now.
final roomChatBackgroundProvider = Provider.family<ChatBackground, String>((
  ref,
  roomId,
) {
  final all = ref.watch(chatBackgroundsProvider);
  final selected = ref.watch(selectedSpaceIdProvider);
  final client = ref.watch(clientProvider);
  final parent = spaceIdOfRoom(client, roomId);
  return all.resolve(
    roomId,
    spaces: [
      if (selected != kHomeSpaceId && selected != kOtherRoomsId) selected,
      ?parent,
    ],
  );
});

/// Paints [background] edge to edge, dimmed.
class ChatBackdropView extends StatelessWidget {
  const ChatBackdropView({
    super.key,
    required this.background,
    required this.base,
  });

  final ChatBackground background;

  /// The theme's timeline colour, used for "None".
  final Color base;

  static Gradient _radial(Alignment center, Color color, double radius) =>
      RadialGradient(
        center: center,
        radius: radius,
        colors: [color, color.withValues(alpha: 0)],
      );

  @override
  Widget build(BuildContext context) {
    final layers = <Widget>[];
    switch (background.kind) {
      case ChatBackdrop.none:
        return ColoredBox(color: base);
      case ChatBackdrop.aurora:
        layers.addAll([
          const ColoredBox(color: ChatBackdropColors.auroraBase),
          _glow(
            const Alignment(-0.56, -0.44),
            ChatBackdropColors.auroraViolet,
            0.85,
          ),
          _glow(
            const Alignment(0.56, 0.44),
            ChatBackdropColors.auroraTeal,
            0.95,
          ),
          _glow(
            const Alignment(0.2, -0.7),
            ChatBackdropColors.auroraOrange,
            0.7,
          ),
        ]);
      case ChatBackdrop.ember:
        layers.addAll([
          const ColoredBox(color: ChatBackdropColors.emberBase),
          _glow(
            const Alignment(0.44, -0.56),
            ChatBackdropColors.emberOrange,
            0.88,
          ),
          _glow(const Alignment(-0.64, 0.76), ChatBackdropColors.emberPlum, 1),
        ]);
      case ChatBackdrop.dots:
        layers.addAll([
          const ColoredBox(color: ChatBackdropColors.dotsBase),
          const CustomPaint(painter: _DotsPainter()),
        ]);
      case ChatBackdrop.image:
        final path = background.imagePath;
        layers.addAll([
          ColoredBox(color: base),
          // Image.file has nothing to read in a browser (an imported
          // setting can still name a desktop path there).
          if (path != null && !kIsWeb)
            Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
        ]);
    }
    if (background.dim > 0) {
      layers.add(
        ColoredBox(
          color: ChatBackdropColors.dim.withValues(alpha: background.dim),
        ),
      );
    }
    return Stack(fit: StackFit.expand, children: layers);
  }

  Widget _glow(Alignment at, Color color, double radius) => DecoratedBox(
    decoration: BoxDecoration(gradient: _radial(at, color, radius)),
  );
}

class _DotsPainter extends CustomPainter {
  const _DotsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ChatBackdropColors.dot;
    const step = 18.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter oldDelegate) => false;
}
