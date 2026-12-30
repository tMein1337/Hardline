// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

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
    this.dim,
  });

  final ChatBackdrop kind;

  /// A picture on this computer, for [ChatBackdrop.image]. Never uploaded and
  /// never put in a theme file.
  final String? imagePath;

  /// How far the background is faded, 0–0.8: to black, or to the timeline
  /// colour in a light theme. Null until the slider is moved, see [shownDim].
  final double? dim;

  static const maxDim = 0.8;

  /// Where the slider starts, and where it starts for a picture that does not
  /// go with the theme: text on it could not be read otherwise.
  static const standardDim = 0.3;
  static const mismatchedDim = 0.7;

  /// The dim it is drawn with over [base], the theme's timeline colour.
  /// [imageBrightness] is the picture's, from [imageBrightnessProvider].
  double shownDim(Color base, {double? imageBrightness}) {
    if (dim case final dim?) return dim;
    if (kind != ChatBackdrop.image || imageBrightness == null) {
      return standardDim;
    }
    return isLightBackdrop(base) == imageBrightness >= 0.5
        ? standardDim
        : mismatchedDim;
  }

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

  bool _showsSameAs(ChatBackground other) =>
      kind == other.kind && imagePath == other.imagePath;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (imagePath != null) 'image': imagePath,
    // Versions before 1.0.0-beta.9 always saved a dim, so theirs only counts
    // as chosen when it is another than the standard one.
    'dim': dim ?? standardDim,
    if (dim == standardDim) 'dimChosen': true,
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
      dim: dim is num && (dim != standardDim || json['dimChosen'] == true)
          ? dim.toDouble().clamp(0.0, maxDim)
          : null,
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

  /// The background everywhere, if it showed the picture and none has been
  /// chosen since.
  ChatBackground? _global;

  /// The rooms and spaces that showed it and have not been given another
  /// background since.
  Map<String, ChatBackground> _overrides = {};

  /// Notes what goes when the picture is taken out of [from]. Where it has
  /// gone already, what was noted before still holds.
  void _takeFrom(ChatBackgrounds from) {
    final index = from.images.indexOf(path);
    if (index < 0) return;
    _index = index;
    _global = from.global.showsImage(path) ? from.global : null;
    _overrides = {
      for (final MapEntry(:key, :value) in from.overrides.entries)
        if (value.showsImage(path)) key: value,
    };
  }
}

class ChatBackgroundsController extends Notifier<ChatBackgrounds> {
  static const _key = 'chat_backgrounds_v1';

  /// Those removed since the start, to be told of new choices.
  final _removals = <RemovedImage>[];

  Future<void>? _refreshing;

  /// The changes made while [_refreshing], to go on top of what it reads. They
  /// run once more for that, so all a change does is inside it.
  final _meanwhile = <ChatBackgrounds Function(ChatBackgrounds)>[];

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

  /// Takes over what another Hardline window has saved since this one read the
  /// setting. Every change writes the whole setting, so this runs when the
  /// choices open and when this window comes back to the front; otherwise a
  /// picture added over there would be lost.
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() {
    _refreshing = null;
    _meanwhile.clear();
  });

  Future<void> _refresh() async {
    const key = 'flutter.$_key';
    final before = state;
    try {
      final stored = await SharedPreferencesStorePlatform.instance
          .getAllWithParameters(
            GetAllParameters(
              filter: PreferencesFilter(prefix: key, allowList: {key}),
            ),
          );
      final raw = stored[key];
      if (!ref.mounted) return;
      // Gone when a settings file imported over there had none.
      final read = raw is String
          ? ChatBackgrounds.fromJson(jsonDecode(raw))
          : const ChatBackgrounds();
      if (jsonEncode(read.toJson()) == jsonEncode(before.toJson())) return;
      _forgetChosenElsewhere(before, read);
      state = _meanwhile.fold(read, (all, change) => change(all));
      // Those were saved on top of the older setting. Otherwise nothing is
      // written: the other window may be saving something newer.
      if (_meanwhile.isNotEmpty) _save();
    } catch (error) {
      debugPrint('Could not refresh the chat backgrounds: $error');
    }
  }

  /// What another window has chosen since a picture was removed here is newer
  /// than the removal, and Undo leaves it alone, also one already under way.
  void _forgetChosenElsewhere(ChatBackgrounds before, ChatBackgrounds read) {
    // Moving the dim alone is no new choice.
    final chosen = !read.global._showsSameAs(before.global);
    for (final removed in _removals) {
      if (chosen) removed._global = null;
      removed._overrides.removeWhere(
        (id, _) => read.overrides[id] != before.overrides[id],
      );
    }
  }

  void _change(ChatBackgrounds Function(ChatBackgrounds current) change) {
    state = change(state);
    if (_refreshing != null) _meanwhile.add(change);
    _save();
  }

  /// Puts what [refresh] took over into the preferences this window has
  /// loaded, for what reads or replaces the setting there.
  Future<void> store() async {
    await refresh();
    final known = ref.read(prefsProvider).getString(_key);
    final now = jsonEncode(state.toJson());
    if (now != (known ?? jsonEncode(const ChatBackgrounds().toJson()))) _save();
  }

  void _save() => unawaited(
    ref.read(prefsProvider).setString(_key, jsonEncode(state.toJson())),
  );

  /// Shows [kind] in the room or space [id], or everywhere without one. Like
  /// [setDim] it changes only what it says, on whatever a refresh reads. Only
  /// another picture starts with a dim of its own: what suited the one before
  /// can leave the text on this one unreadable.
  void choose(String? id, ChatBackdrop kind, {String? imagePath}) =>
      _change((current) {
        _forgetRemoved(id);
        final before = current.overrides[id] ?? current.global;
        final next = imagePath != null && !before.showsImage(imagePath)
            ? ChatBackground(kind: kind, imagePath: imagePath)
            : before.copyWith(kind: kind, imagePath: imagePath);
        return id == null
            ? current.copyWith(global: next)
            : current.copyWith(overrides: {...current.overrides, id: next});
      });

  /// Dims the background of [id], or the one everywhere. A room or space
  /// without its own has none to dim.
  void setDim(String? id, double dim) => _change(
    (current) => id == null
        ? current.copyWith(global: current.global.copyWith(dim: dim))
        : current.copyWith(
            overrides: {
              for (final MapEntry(:key, :value) in current.overrides.entries)
                key: key == id ? value.copyWith(dim: dim) : value,
            },
          ),
  );

  /// Gives the room or space [id] back the background it would have without
  /// its own.
  void reset(String id) => _change((current) {
    _forgetRemoved(id);
    return current.copyWith(overrides: {...current.overrides}..remove(id));
  });

  /// A background chosen since a picture was removed stays on Undo.
  void _forgetRemoved(String? id) {
    for (final removed in _removals) {
      if (id == null) {
        removed._global = null;
      } else {
        removed._overrides.remove(id);
      }
    }
  }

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
    _change((current) {
      removed._takeFrom(current);
      return ChatBackgrounds(
        global: current.global.showsImage(path)
            ? current.global.copyWith(kind: const ChatBackground().kind)
            : current.global,
        overrides: {
          for (final MapEntry(:key, :value) in current.overrides.entries)
            if (!value.showsImage(path)) key: value,
        },
        images: [
          for (final image in current.images)
            if (image != path) image,
        ],
      );
    });
    _removals.add(removed);
    return removed;
  }

  /// Takes a [removeImage] back, except where another background has been
  /// chosen since.
  void restoreImage(RemovedImage removed) {
    _change(
      (current) => ChatBackgrounds(
        global:
            removed._global?.copyWith(dim: current.global.dim) ??
            current.global,
        overrides: {...removed._overrides, ...current.overrides},
        images: current.images.contains(removed.path)
            ? current.images
            : ([...current.images]..insert(
                removed._index.clamp(0, current.images.length),
                removed.path,
              )),
      ),
    );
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

/// Whether a background over [base], the theme's timeline colour, is a light
/// one: text on it is then dark. The line is where black text starts to stand
/// out more than white, so a theme in the middle tones counts by its text too.
bool isLightBackdrop(Color base) => base.computeLuminance() > 0.18;

/// How bright the picture at a path is on average, 0–1. Null when it cannot
/// be read, which is tried again the next time the picture is shown.
final imageBrightnessProvider = FutureProvider.autoDispose
    .family<double?, String>((ref, path) async {
      // Nothing to read in a browser, as in ChatBackdropView.
      if (kIsWeb) return null;
      try {
        final buffer = await ui.ImmutableBuffer.fromFilePath(path);
        // Averaged over a few pixels is close enough.
        final codec = await ui.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: (_, _) =>
              const ui.TargetImageSize(width: 32, height: 32),
        );
        final image = (await codec.getNextFrame()).image;
        codec.dispose();
        final data = await image.toByteData();
        image.dispose();
        if (data == null) return null;
        if (ref.mounted) ref.keepAlive();
        return averageBrightness(data);
      } catch (error) {
        debugPrint('Could not read how bright a background is: $error');
        return null;
      }
    });

/// The average brightness of premultiplied RGBA pixels, leaving out what is
/// see-through. Null when all of it is.
@visibleForTesting
double? averageBrightness(ByteData pixels) {
  var light = 0.0;
  var covered = 0;
  for (var i = 0; i + 3 < pixels.lengthInBytes; i += 4) {
    light +=
        0.299 * pixels.getUint8(i) +
        0.587 * pixels.getUint8(i + 1) +
        0.114 * pixels.getUint8(i + 2);
    covered += pixels.getUint8(i + 3);
  }
  return covered == 0 ? null : light / covered;
}

/// Paints [background] edge to edge, dimmed.
class ChatBackdropView extends StatelessWidget {
  const ChatBackdropView({
    super.key,
    required this.background,
    required this.base,
  });

  final ChatBackground background;

  /// The theme's timeline colour: used for "None", and what decides whether
  /// the others are drawn dark or light.
  final Color base;

  static Gradient _radial(Alignment center, Color color, double radius) =>
      RadialGradient(
        center: center,
        radius: radius,
        colors: [color, color.withValues(alpha: 0)],
      );

  @override
  Widget build(BuildContext context) {
    final light = isLightBackdrop(base);
    // A theme's colour may be see-through; the window behind must not show.
    final base = this.base.withValues(alpha: 1);
    final layers = <Widget>[];
    switch (background.kind) {
      case ChatBackdrop.none:
        return ColoredBox(color: this.base);
      case ChatBackdrop.aurora:
        layers.addAll([
          ColoredBox(color: light ? base : ChatBackdropColors.auroraBase),
          _glow(
            const Alignment(-0.56, -0.44),
            light
                ? ChatBackdropColors.auroraVioletLight
                : ChatBackdropColors.auroraViolet,
            0.85,
          ),
          _glow(
            const Alignment(0.56, 0.44),
            light
                ? ChatBackdropColors.auroraTealLight
                : ChatBackdropColors.auroraTeal,
            0.95,
          ),
          _glow(
            const Alignment(0.2, -0.7),
            light
                ? ChatBackdropColors.auroraOrangeLight
                : ChatBackdropColors.auroraOrange,
            0.7,
          ),
        ]);
      case ChatBackdrop.ember:
        layers.addAll([
          ColoredBox(color: light ? base : ChatBackdropColors.emberBase),
          _glow(
            const Alignment(0.44, -0.56),
            light
                ? ChatBackdropColors.emberOrangeLight
                : ChatBackdropColors.emberOrange,
            0.88,
          ),
          _glow(
            const Alignment(-0.64, 0.76),
            light
                ? ChatBackdropColors.emberPlumLight
                : ChatBackdropColors.emberPlum,
            1,
          ),
        ]);
      case ChatBackdrop.dots:
        layers.addAll([
          ColoredBox(color: light ? base : ChatBackdropColors.dotsBase),
          CustomPaint(
            painter: _DotsPainter(
              light ? ChatBackdropColors.dotLight : ChatBackdropColors.dot,
            ),
          ),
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
    final path = background.imagePath;
    if (background.kind == ChatBackdrop.image &&
        background.dim == null &&
        path != null) {
      layers.add(
        Consumer(
          builder: (context, ref, _) {
            final brightness = ref.watch(imageBrightnessProvider(path));
            // Covered until it is known, or the picture would flash up
            // brighter or darker than it stays.
            if (brightness.isLoading) return ColoredBox(color: base);
            return _dim(
              light ? base : ChatBackdropColors.dim,
              background.shownDim(base, imageBrightness: brightness.value),
            );
          },
        ),
      );
    } else {
      layers.add(
        _dim(light ? base : ChatBackdropColors.dim, background.shownDim(base)),
      );
    }
    return Stack(fit: StackFit.expand, children: layers);
  }

  Widget _dim(Color color, double dim) =>
      ColoredBox(color: color.withValues(alpha: dim));

  Widget _glow(Alignment at, Color color, double radius) => DecoratedBox(
    decoration: BoxDecoration(gradient: _radial(at, color, radius)),
  );
}

class _DotsPainter extends CustomPainter {
  const _DotsPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 18.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter oldDelegate) => oldDelegate.color != color;
}
