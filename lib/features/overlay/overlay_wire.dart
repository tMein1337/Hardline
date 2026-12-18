// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the app sends the overlay, and what the overlay sends back.
///
/// The two live in the same process but in **different Dart isolates**, one per
/// Flutter engine, so nothing can be shared by reference — not the call
/// controller, not the theme, not an avatar already decoded. Everything the HUD
/// draws has to arrive as bytes.
///
/// That is also why there are two kinds of message rather than one. A full
/// snapshot carries avatar images, which are kilobytes; who is speaking changes
/// several times a second. Sending the images at speech rate would be sending a
/// few hundred kilobytes a second between two isolates to redraw a ring.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'overlay_layout.dart';

/// One video feed the overlay draws, as a texture of its own engine.
///
/// The app creates the renderer and keeps it; the overlay is only told which
/// texture to draw and how large the frames are. See `overlay_video.dart`.
@immutable
class OverlayVideo {
  const OverlayVideo({
    required this.textureId,
    this.width = 0,
    this.height = 0,
    this.rotation = 0,
    this.screen = false,
    this.mirror = false,
  });

  factory OverlayVideo.fromJson(Map<String, Object?> json) => OverlayVideo(
    textureId: json['texture'] is int ? json['texture']! as int : -1,
    width: json['width'] is int ? json['width']! as int : 0,
    height: json['height'] is int ? json['height']! as int : 0,
    rotation: json['rotation'] is int ? json['rotation']! as int : 0,
    screen: json['screen'] == true,
    mirror: json['mirror'] == true,
  );

  /// A stand-in, for laying the HUD out without a call.
  static const placeholder = OverlayVideo(textureId: -1, width: 16, height: 9);

  /// Negative for [placeholder].
  final int textureId;

  /// Of the frames, zero until the first one. The HUD assumes 16:9 until then.
  final int width;
  final int height;

  /// Degrees clockwise.
  final int rotation;

  /// A screen share rather than a camera.
  final bool screen;

  /// Drawn mirrored, as the call grid draws one's own camera.
  final bool mirror;

  bool get isPlaceholder => textureId < 0;

  /// Width over height as drawn, rotation included.
  double get aspectRatio {
    if (width <= 0 || height <= 0) return 16 / 9;
    final sideways = rotation == 90 || rotation == 270;
    return sideways ? height / width : width / height;
  }

  Map<String, Object?> toJson() => {
    'texture': textureId,
    'width': width,
    'height': height,
    'rotation': rotation,
    'screen': screen,
    'mirror': mirror,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OverlayVideo &&
          textureId == other.textureId &&
          width == other.width &&
          height == other.height &&
          rotation == other.rotation &&
          screen == other.screen &&
          mirror == other.mirror;

  @override
  int get hashCode =>
      Object.hash(textureId, width, height, rotation, screen, mirror);
}

/// One person as the overlay knows them.
///
/// No `mxc://` and no access token: the overlay isolate has no Matrix client
/// and could not resolve one. The app side fetches the thumbnail once and sends
/// the bytes.
@immutable
class OverlayPerson {
  const OverlayPerson({
    required this.userId,
    required this.name,
    required this.avatar,
    this.videos = const [],
    this.muted = false,
  });

  factory OverlayPerson.fromJson(Map<String, Object?> json) {
    final avatar = json['avatar'];
    final videos = json['videos'];
    return OverlayPerson(
      userId: json['userId'] is String ? json['userId']! as String : '',
      name: json['name'] is String ? json['name']! as String : '',
      avatar: avatar is String && avatar.isNotEmpty
          ? _decodeAvatar(avatar)
          : null,
      videos: [
        if (videos is List)
          for (final video in videos)
            if (video is Map) OverlayVideo.fromJson(video.cast()),
      ],
      muted: json['muted'] == true,
    );
  }

  final String userId;

  /// Already through `displaySafeName` on the app side. The overlay draws it
  /// as given, because the sanitiser belongs at the point a name is read out of
  /// the SDK, not at every `Text` that shows one.
  final String name;

  /// An encoded image — whatever the homeserver served for the thumbnail.
  /// Null falls back to initials, exactly as `MxAvatar` does.
  final Uint8List? avatar;

  /// Their cameras and screens, drawn in place of the avatar. Empty when
  /// they show none, or the layout shows no video.
  final List<OverlayVideo> videos;

  /// Whether every device they are in the call from has its microphone
  /// muted. Drawn as a dot on a video tile.
  final bool muted;

  OverlayPerson withVideos(List<OverlayVideo> videos) => OverlayPerson(
    userId: userId,
    name: name,
    avatar: avatar,
    videos: videos,
    muted: muted,
  );

  Map<String, Object?> toJson() => {
    'userId': userId,
    'name': name,
    if (avatar != null) 'avatar': base64Encode(avatar!),
    if (videos.isNotEmpty)
      'videos': [for (final video in videos) video.toJson()],
    if (muted) 'muted': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OverlayPerson &&
          userId == other.userId &&
          name == other.name &&
          _sameBytes(avatar, other.avatar) &&
          listEquals(videos, other.videos) &&
          muted == other.muted;

  @override
  int get hashCode =>
      Object.hash(userId, name, avatar?.length, Object.hashAll(videos), muted);
}

/// The colours the HUD needs, resolved from the user's theme by the app.
///
/// Sent rather than looked up, so the overlay matches a custom theme without
/// the overlay isolate having to load the theme system, the preferences and the
/// palette files a second time.
@immutable
class OverlayPalette {
  const OverlayPalette({
    required this.speakingRing,
    required this.text,
    required this.plate,
    this.accent = 0xFFFF7A18,
    this.onAccent = 0xFF141414,
    this.quietRing = 0xFF8A8A92,
    this.danger = 0xFFFF3B30,
  });

  factory OverlayPalette.fromJson(Map<String, Object?> json) => OverlayPalette(
    speakingRing: json['ring'] is int ? json['ring']! as int : 0xFFFF7A18,
    text: json['text'] is int ? json['text']! as int : 0xFFFFFFFF,
    plate: json['plate'] is int ? json['plate']! as int : 0xFF08080A,
    accent: json['accent'] is int ? json['accent']! as int : 0xFFFF7A18,
    onAccent: json['onAccent'] is int ? json['onAccent']! as int : 0xFF141414,
    quietRing: json['quiet'] is int ? json['quiet']! as int : 0xFF8A8A92,
    danger: json['danger'] is int ? json['danger']! as int : 0xFFFF3B30,
  );

  /// The colour the runner turns into a hole through to whatever is behind.
  ///
  /// **Derived from [plate] rather than fixed**, and that is the whole point.
  ///
  /// The key used to be pure magenta, on the traditional reasoning that a
  /// chroma key should be the colour least likely to appear in the content.
  /// That is right for video and wrong here, because of antialiasing: a curved
  /// or fractionally-positioned edge blends into the key, so every rounded
  /// corner in the HUD wore a thin magenta line. Chasing pixel alignment does
  /// not fix it either — text is fractionally wide, and on a display at 125%
  /// a whole logical pixel is not a whole device pixel.
  ///
  /// So instead of making the fringe rare, make it invisible: key on a colour
  /// one step from the plate. Edges then blend plate-to-almost-plate, which
  /// cannot be seen, in a light palette as well as a dark one — the day
  /// palette's plate is white, so any fixed key would have fringed *dark*
  /// there.
  ///
  /// The cost is the opposite risk, and it is small: a pixel in somebody's
  /// avatar exactly equal to this becomes a hole. One pixel, showing the game,
  /// in a colour a shade from the surrounding plate.
  int get chromaKey => plate ^ 0x00010101;

  /// ARGB, because that is what `Color` takes on the far side.
  final int speakingRing;
  final int text;

  /// What the name sits on, so it stays readable over a bright game.
  ///
  /// **Must be opaque**, like every other colour here. The overlay window is
  /// colour-keyed, so a colour carrying alpha blends towards the key rather
  /// than towards the game behind it. See [chromaKey].
  final int plate;

  /// The app's accent and the text that sits on it: the Done button in edit
  /// mode, which is the one primary action the overlay ever shows.
  final int accent;
  final int onAccent;

  /// The fine edge around a video tile while its person is quiet, so dark
  /// video stands apart from the game. Opaque, for the reason [plate] is.
  final int quietRing;

  /// The muted dot on a video tile.
  final int danger;

  Map<String, Object?> toJson() => {
    'ring': speakingRing,
    'text': text,
    'plate': plate,
    'accent': accent,
    'onAccent': onAccent,
    'quiet': quietRing,
    'danger': danger,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OverlayPalette &&
          speakingRing == other.speakingRing &&
          text == other.text &&
          plate == other.plate &&
          accent == other.accent &&
          onAccent == other.onAccent &&
          quietRing == other.quietRing &&
          danger == other.danger;

  @override
  int get hashCode => Object.hash(
    speakingRing,
    text,
    plate,
    accent,
    onAccent,
    quietRing,
    danger,
  );
}

/// Everything the HUD needs, minus who is talking at this instant.
@immutable
class OverlaySnapshot {
  const OverlaySnapshot({
    required this.people,
    required this.layout,
    required this.palette,
    required this.editing,
    this.language = 'en',
  });

  factory OverlaySnapshot.fromJson(Map<String, Object?> json) {
    final rawPeople = json['people'];
    final people = <OverlayPerson>[];
    if (rawPeople is List) {
      for (final entry in rawPeople) {
        if (entry is Map) {
          people.add(OverlayPerson.fromJson(entry.cast<String, Object?>()));
        }
      }
    }

    final rawLayout = json['layout'];
    final rawPalette = json['palette'];

    return OverlaySnapshot(
      people: people,
      layout: rawLayout is Map
          ? OverlayLayout.fromJson(rawLayout.cast<String, Object?>())
          : OverlayLayout(id: 'default', name: 'Default'),
      palette: rawPalette is Map
          ? OverlayPalette.fromJson(rawPalette.cast<String, Object?>())
          : const OverlayPalette(
              speakingRing: 0xFFFF7A18,
              text: 0xFFFFFFFF,
              plate: 0xFF08080A,
            ),
      editing: json['editing'] is bool ? json['editing']! as bool : false,
      language: json['language'] is String ? json['language']! as String : 'en',
    );
  }

  final List<OverlayPerson> people;
  final OverlayLayout layout;
  final OverlayPalette palette;

  /// Edit mode: the HUD accepts the mouse, draws its own chrome, and shows
  /// stand-ins when the call is empty so there is something to drag.
  final bool editing;

  /// The app's language (`AppLocalizations.localeName`, e.g. `de`). The
  /// overlay is a second engine with globals of its own, so the few words it
  /// draws (the edit hint, the stand-ins) only come out in the app's language
  /// if it is told which one that is.
  final String language;

  Map<String, Object?> toJson() => {
    'kind': 'snapshot',
    'people': [for (final person in people) person.toJson()],
    'layout': layout.toJson(),
    'palette': palette.toJson(),
    'editing': editing,
    'language': language,
  };

  /// [serial] numbers this particular *sending* of the snapshot, so the far
  /// side can say which one it has put on screen — see [OverlayDrawn].
  ///
  /// On the envelope rather than a field, deliberately. Two snapshots with the
  /// same contents are the same snapshot, which is what lets the controller
  /// skip sending one that has not changed; a serial inside the value would
  /// make every one of them different from the last.
  String encode({int serial = 0}) =>
      jsonEncode({...toJson(), 'serial': serial});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OverlaySnapshot &&
          listEquals(people, other.people) &&
          layout == other.layout &&
          palette == other.palette &&
          editing == other.editing &&
          language == other.language;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(people), layout, palette, editing, language);
}

/// The hot path: who is audible, and nothing else.
@immutable
class OverlaySpeaking {
  const OverlaySpeaking(this.userIds, {this.held = const {}});

  factory OverlaySpeaking.fromJson(Map<String, Object?> json) {
    Set<String> ids(Object? raw) => {
      if (raw is List)
        for (final id in raw)
          if (id is String) id,
    };
    return OverlaySpeaking(ids(json['ids']), held: ids(json['held']));
  }

  /// Talking at this instant: the speaking ring.
  final Set<String> userIds;

  /// Stopped talking less than the linger ago, and not in [userIds]. Counted
  /// as talking for how bright a video tile is, so a tile does not dim at
  /// every breath; the same hold the window's fade has.
  final Set<String> held;

  String encode() => jsonEncode({
    'kind': 'speaking',
    'ids': userIds.toList(),
    'held': held.toList(),
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OverlaySpeaking &&
          setEquals(userIds, other.userIds) &&
          setEquals(held, other.held);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(userIds),
    Object.hashAllUnordered(held),
  );
}

/// What the overlay sends back: a layout the user dragged into place.
@immutable
class OverlayEdit {
  const OverlayEdit(this.layout);

  factory OverlayEdit.fromJson(Map<String, Object?> json) {
    final raw = json['layout'];
    return OverlayEdit(
      OverlayLayout.fromJson(
        raw is Map ? raw.cast<String, Object?>() : const {},
      ),
    );
  }

  final OverlayLayout layout;

  String encode() => jsonEncode({'kind': 'edit', 'layout': layout.toJson()});
}

/// What the overlay sends back: the Done button in edit mode was pressed.
///
/// The way out of edit mode where there is no chord to press again — Wayland
/// has none — and the obvious one everywhere else.
@immutable
class OverlayEditDone {
  const OverlayEditDone();

  String encode() => jsonEncode({'kind': 'editDone'});
}

/// How opaque the HUD is, 0..255, for a window that cannot fade itself.
///
/// Sent by the Linux runner, not by the app: GTK cannot change a whole
/// window's opacity on Wayland, so `setOpacity` arrives here and the HUD fades
/// its own pixels instead. Windows and macOS fade the window and never send it.
@immutable
class OverlayOpacity {
  const OverlayOpacity(this.alpha, {this.fade = 0});

  factory OverlayOpacity.fromJson(Map<String, Object?> json) => OverlayOpacity(
    json['alpha'] is int ? json['alpha']! as int : 255,
    fade: json['fade'] is int ? json['fade']! as int : 0,
  );

  final int alpha;

  /// Which fade to zero this is, echoed back in [OverlayFaded]. The runner
  /// numbers the fade that a hide starts, so a late answer to an earlier
  /// idle fade cannot end the hide before the empty frame is drawn.
  final int fade;

  String encode() =>
      jsonEncode({'kind': 'opacity', 'alpha': alpha, 'fade': fade});
}

/// The overlay isolate saying it has drawn itself invisible.
///
/// The answer to an [OverlayOpacity] of zero, once the frame is finished. The
/// Linux runner waits for it before it unmaps the window on `hide`, so that
/// what the window holds when it is mapped again for the next call is an
/// empty frame, not the last call's roster. It cannot simply keep the window
/// unmapped until the next call has drawn: GTK stops the engine's frames
/// while the window is unmapped, so that call would never draw.
@immutable
class OverlayFaded {
  const OverlayFaded([this.fade = 0]);

  factory OverlayFaded.fromJson(Map<String, Object?> json) =>
      OverlayFaded(json['fade'] is int ? json['fade']! as int : 0);

  /// The [OverlayOpacity.fade] this answers.
  final int fade;

  /// Field order matters: linux/runner/overlay_bridge.cc reads it back with a
  /// fixed pattern.
  String encode() => jsonEncode({'kind': 'faded', 'fade': fade});
}

/// The overlay isolate saying it is listening.
///
/// Sent once, the moment its handler is installed. **Anything pushed before
/// this may never have arrived**, and that is not a theoretical concern — it
/// is what made the overlay stay empty for the whole of the first call after
/// launch. The engine is created by the first `show`, the snapshot rides in
/// with it, and the speaking update follows a moment later; a platform channel
/// with nobody listening yet keeps exactly one message, so the second pushed
/// the first one out. Every later call found the engine already up.
///
/// So the app does not assume. On this it sends the whole state again.
@immutable
class OverlayReady {
  const OverlayReady();

  String encode() => jsonEncode({'kind': 'ready'});
}

/// The overlay isolate saying a snapshot has reached the screen.
///
/// [serial] is the one the snapshot was sent with. The app holds the window
/// invisible until the snapshot it showed the window *for* has been drawn —
/// otherwise what appears first is whatever the engine last painted: nothing
/// at all while it boots, or the roster of the previous call.
@immutable
class OverlayDrawn {
  const OverlayDrawn(this.serial);

  factory OverlayDrawn.fromJson(Map<String, Object?> json) =>
      OverlayDrawn(json['serial'] is int ? json['serial']! as int : 0);

  final int serial;

  String encode() => jsonEncode({'kind': 'drawn', 'serial': serial});
}

/// Which sending of a snapshot [payload] was, or 0 if it does not say.
///
/// Separate from [decodeOverlayMessage] because the serial is on the envelope
/// rather than in the value — see [OverlaySnapshot.encode].
int overlaySerialOf(String? payload) {
  if (payload == null || payload.isEmpty) return 0;
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return 0;
    final serial = decoded['serial'];
    return serial is int ? serial : 0;
  } catch (_) {
    return 0;
  }
}

/// Reads whichever kind of message arrived, or null if it was not one of ours.
///
/// Total: a malformed payload is dropped, never thrown. The channel is not a
/// trust boundary — both ends are this app — but a version skew during a hot
/// reload should leave a stale HUD rather than a crashed engine.
Object? decodeOverlayMessage(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return null;
    final json = decoded.cast<String, Object?>();
    return switch (json['kind']) {
      'snapshot' => OverlaySnapshot.fromJson(json),
      'speaking' => OverlaySpeaking.fromJson(json),
      'edit' => OverlayEdit.fromJson(json),
      'editDone' => const OverlayEditDone(),
      'opacity' => OverlayOpacity.fromJson(json),
      'faded' => OverlayFaded.fromJson(json),
      'ready' => const OverlayReady(),
      'drawn' => OverlayDrawn.fromJson(json),
      _ => null,
    };
  } catch (_) {
    return null;
  }
}

Uint8List? _decodeAvatar(String encoded) {
  try {
    return base64Decode(encoded);
  } catch (_) {
    return null;
  }
}

bool _sameBytes(Uint8List? a, Uint8List? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
