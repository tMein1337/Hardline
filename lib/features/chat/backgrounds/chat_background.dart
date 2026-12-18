// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  }) => ChatBackground(
    kind: kind ?? this.kind,
    imagePath: imagePath ?? this.imagePath,
    dim: dim ?? this.dim,
  );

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
    final path = image is String && image.isNotEmpty ? image : null;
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
  });

  final ChatBackground global;

  /// By room or space id.
  final Map<String, ChatBackground> overrides;

  Map<String, Object?> toJson() => {
    'global': global.toJson(),
    'overrides': {
      for (final MapEntry(:key, :value) in overrides.entries)
        key: value.toJson(),
    },
  };

  static ChatBackgrounds fromJson(Object? json) {
    if (json is! Map) return const ChatBackgrounds();
    final overrides = json['overrides'];
    return ChatBackgrounds(
      global: ChatBackground.fromJson(json['global']),
      overrides: {
        if (overrides is Map)
          for (final MapEntry(:key, :value) in overrides.entries)
            if (key is String) key: ChatBackground.fromJson(value),
      },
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

class ChatBackgroundsController extends Notifier<ChatBackgrounds> {
  static const _key = 'chat_backgrounds_v1';

  @override
  ChatBackgrounds build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return const ChatBackgrounds();
    try {
      return ChatBackgrounds.fromJson(jsonDecode(raw));
    } catch (_) {
      return const ChatBackgrounds();
    }
  }

  void _save(ChatBackgrounds next) {
    state = next;
    unawaited(
      ref.read(prefsProvider).setString(_key, jsonEncode(next.toJson())),
    );
  }

  void setGlobal(ChatBackground background) =>
      _save(ChatBackgrounds(global: background, overrides: state.overrides));

  /// Gives [id], a room or a space, its own background; null goes back to
  /// the one it would otherwise have.
  void setFor(String id, ChatBackground? background) {
    final overrides = {...state.overrides};
    if (background == null) {
      overrides.remove(id);
    } else {
      overrides[id] = background;
    }
    _save(ChatBackgrounds(global: state.global, overrides: overrides));
  }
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
