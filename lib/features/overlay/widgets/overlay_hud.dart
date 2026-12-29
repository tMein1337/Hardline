// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/util/initials.dart';
import '../overlay_layout.dart';
import '../overlay_wire.dart';
import '../../../l10n/l10n.dart';
import '../../common/bounded_image.dart';
import '../../common/emoji_text.dart';

/// How long a person takes to fade in and out.
///
/// The same 120ms the sidebar's speaking ring uses, deliberately: the two are
/// the same signal about the same person, and a HUD that reacted on a different
/// beat would read as a second, disagreeing indicator.
const _fade = Duration(milliseconds: 120);

const _ringWidth = 2.0;
const _avatarRadiusFraction = 0.28;
const _videoRadius = 12.0;
const _videoGap = 4.0;

/// The overlay's contents: who is in the call, and who is talking.
///
/// Draws nothing but the people. The window underneath it is transparent, so
/// everything not painted here is the game.
///
/// Runs in the overlay isolate, which has no Riverpod container, no Matrix
/// client and no theme — so this takes a plain snapshot and a set of ids, and
/// every colour arrives in [OverlaySnapshot.palette]. That is a constraint, not
/// a style: the two engines cannot share anything by reference.
class OverlayHud extends StatelessWidget {
  const OverlayHud({
    super.key,
    required this.snapshot,
    required this.speaking,
    this.held = const {},
    this.onDrag,
    this.onDragEnd,
    this.onEditDone,
    this.keyed = true,
  });

  final OverlaySnapshot snapshot;
  final Set<String> speaking;

  /// See [OverlaySpeaking.held].
  final Set<String> held;

  /// Called with a new fractional position while the roster is dragged.
  /// Null outside edit mode, which is also when the window is click-through
  /// and no gesture could arrive anyway.
  final void Function(double x, double y)? onDrag;
  final VoidCallback? onDragEnd;

  /// Leaves edit mode: the Done button on the backdrop. Null hides it.
  final VoidCallback? onEditDone;

  /// Whether the window under this is colour-keyed rather than transparent.
  ///
  /// Only on Windows, where the engine renders opaque — see `kDefaultChromaKey`
  /// in `overlay_app.dart`. Everywhere else the window has real alpha, so
  /// the edit backdrop can let the game show through while the HUD is placed
  /// over it.
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    final layout = snapshot.layout;
    final editing = snapshot.editing;

    // Something to aim at while laying the HUD out over an empty call. Without
    // it, arranging the overlay would mean asking somebody else to talk.
    final people = editing && snapshot.people.isEmpty
        ? _placeholders(withVideo: layout.showsVideo)
        : snapshot.people;

    return LayoutBuilder(
      builder: (context, constraints) {
        final roster = _Roster(
          people: people,
          speaking: editing ? {_placeholders().first.userId} : speaking,
          held: editing ? const {} : held,
          layout: layout,
          palette: snapshot.palette,
          editing: editing,
          keyed: keyed,
        );

        final hud = Stack(
          children: [
            if (editing) _EditVeil(palette: snapshot.palette, keyed: keyed),
            Positioned.fill(
              child: CustomMultiChildLayout(
                delegate: _HudLayout(
                  x: layout.x,
                  y: layout.y,
                  inset: editing ? _editFrameInset : 0,
                ),
                children: [
                  LayoutId(
                    id: _HudSlot.roster,
                    child: editing
                        ? Builder(
                            builder: (context) => GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanUpdate: (details) {
                                // Fractions of the monitor, not pixels: a
                                // layout made at one resolution has to land in
                                // the same place when a game changes it.
                                //
                                // From where the roster is drawn, and only as
                                // far as it can be drawn: past the edge the
                                // stored fraction would grow while the roster
                                // stood still, and dragging back would do
                                // nothing for as long.
                                final framed =
                                    (context.findRenderObject() as RenderBox?)
                                        ?.size ??
                                    Size.zero;
                                double move(
                                  double fraction,
                                  double delta,
                                  double room,
                                  double framedExtent,
                                ) {
                                  final size =
                                      framedExtent - 2 * _editFrameInset;
                                  final last = room <= size
                                      ? 0.0
                                      : (room - size) / room;
                                  return (fraction.clamp(0.0, last) +
                                          delta / room)
                                      .clamp(0.0, last);
                                }

                                onDrag?.call(
                                  move(
                                    layout.x,
                                    details.delta.dx,
                                    constraints.maxWidth,
                                    framed.width,
                                  ),
                                  move(
                                    layout.y,
                                    details.delta.dy,
                                    constraints.maxHeight,
                                    framed.height,
                                  ),
                                );
                              },
                              onPanEnd: (_) => onDragEnd?.call(),
                              child: MouseRegion(
                                cursor: SystemMouseCursors.move,
                                child: _EditFrame(
                                  palette: snapshot.palette,
                                  child: roster,
                                ),
                              ),
                            ),
                          )
                        : roster,
                  ),
                  if (editing)
                    LayoutId(
                      id: _HudSlot.toolbar,
                      child: _EditToolbar(
                        palette: snapshot.palette,
                        onDone: onEditDone,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
        final done = onEditDone;
        if (!editing || done == null) return hud;
        // Escape does what Done does, where the window gets the keyboard
        // while it is being arranged: Windows, macOS and Wayland (the layer
        // surface asks for it on demand). Not on X11, where the overlay is an
        // override-redirect popup that never takes focus; the chord leaves
        // edit mode there, as global chords work on X11. Nothing on screen
        // promises Escape, so it is an extra way out, not the only one.
        return CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): done},
          child: Focus(autofocus: true, child: hud),
        );
      },
    );
  }
}

/// Padding between the roster and the dashed frame around it in edit mode.
///
/// The frame grows outwards by this much, so the people themselves stay
/// exactly where they will be once editing ends.
const _editFrameInset = 10.0;

/// Gap between the frame and the hint with its Done button.
const _toolbarGap = 8.0;

enum _HudSlot { roster, toolbar }

/// Places the roster at its layout position and, in edit mode, the hint with
/// its Done button right above it — or right below when the roster sits too
/// close to the top of the monitor.
///
/// Next to the roster rather than in a fixed spot, so the button somebody has
/// to press next is where they are already looking, and follows along while
/// they drag.
class _HudLayout extends MultiChildLayoutDelegate {
  _HudLayout({required this.x, required this.y, required this.inset});

  /// The roster's position as fractions of the monitor.
  final double x;
  final double y;
  final double inset;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(size);
    final roster = layoutChild(_HudSlot.roster, loose);
    // Rounded to whole pixels. A rectangle only escapes antialiasing when its
    // edges land on pixel boundaries — at x = 137.4 the compositor blends the
    // leftmost column, and that blend is with the colour key.
    //
    // And never past the edge. A layout is placed for whatever the roster was
    // at the time; video makes it several times larger, and a roster placed
    // in the bottom-right corner for avatars would hang off the monitor.
    double place(double fraction, double room, double extent) {
      // Floored, so rounding cannot push the far edge past the monitor.
      final latest = (room - (extent - 2 * inset)).floorToDouble();
      if (latest <= 0) return 0;
      return (fraction * room).roundToDouble().clamp(0.0, latest);
    }

    final rosterOffset = Offset(
      place(x, size.width, roster.width) - inset,
      place(y, size.height, roster.height) - inset,
    );
    positionChild(_HudSlot.roster, rosterOffset);

    if (!hasChild(_HudSlot.toolbar)) return;
    final toolbar = layoutChild(_HudSlot.toolbar, loose);
    final above = rosterOffset.dy - _toolbarGap - toolbar.height;
    final toolbarY = above >= 0
        ? above
        : (rosterOffset.dy + roster.height + _toolbarGap).clamp(
            0.0,
            (size.height - toolbar.height).clamp(0.0, double.infinity),
          );
    final toolbarX = rosterOffset.dx.clamp(
      0.0,
      (size.width - toolbar.width).clamp(0.0, double.infinity),
    );
    positionChild(_HudSlot.toolbar, Offset(toolbarX, toolbarY));
  }

  @override
  bool shouldRelayout(_HudLayout oldDelegate) =>
      x != oldDelegate.x || y != oldDelegate.y || inset != oldDelegate.inset;
}

/// A wash over the game while the HUD is being arranged.
///
/// Edit mode has already taken the foreground and cost the game its
/// fullscreen; saying so is better than leaving somebody to wonder whether the
/// overlay is stuck.
class _EditVeil extends StatelessWidget {
  const _EditVeil({required this.palette, required this.keyed});

  final OverlayPalette palette;
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      // Opaque on Windows. Colour keying is a hard cut — a translucent layer
      // over the key stops *being* the key and turns the whole monitor into a
      // tinted sheet rather than a wash over the game. Edit mode has the
      // foreground anyway, so a solid backdrop costs nothing there.
      //
      // Where the window has real alpha there is no key to stop being, and a
      // light wash is what lets somebody place the HUD against the game under
      // it.
      child: ColoredBox(
        color: keyed ? Color(palette.plate) : const Color(0x59000000),
      ),
    );
  }
}

/// The dashed frame around the roster while it is being moved.
class _EditFrame extends StatelessWidget {
  const _EditFrame({required this.palette, required this.child});

  final OverlayPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedFramePainter(color: Color(palette.text).withAlpha(0xCC)),
      child: Padding(
        padding: const EdgeInsets.all(_editFrameInset),
        child: child,
      ),
    );
  }
}

class _DashedFramePainter extends CustomPainter {
  _DashedFramePainter({required this.color});

  final Color color;

  static const _stroke = 2.0;
  static const _radius = 14.0;
  static const _dash = 6.0;
  static const _gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(_stroke / 2),
      const Radius.circular(_radius),
    );
    // A slight darkening inside, so the frame reads as an area to grab and
    // not just an outline.
    canvas.drawRRect(rect, Paint()..color = const Color(0x33000000));

    final dashes = Path();
    for (final metric in (Path()..addRRect(rect)).computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += _dash + _gap) {
        dashes.addPath(metric.extractPath(d, d + _dash), Offset.zero);
      }
    }
    canvas.drawPath(
      dashes,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke,
    );
  }

  @override
  bool shouldRepaint(_DashedFramePainter oldDelegate) =>
      color != oldDelegate.color;
}

/// The hint and the Done button next to the roster in edit mode.
class _EditToolbar extends StatelessWidget {
  const _EditToolbar({required this.palette, required this.onDone});

  final OverlayPalette palette;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: Color(palette.plate).withAlpha(0xE6),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              l10n.dragPlaceOverlayPress,
              style: TextStyle(
                color: Color(palette.text),
                fontSize: 12,
                fontFamily: 'Segoe UI',
              ),
            ),
          ),
        ),
        if (onDone != null) ...[
          const SizedBox(width: 8),
          TextButton(
            key: const Key('overlay_edit_done'),
            onPressed: onDone,
            style: TextButton.styleFrom(
              foregroundColor: Color(palette.onAccent),
              backgroundColor: Color(palette.accent),
              minimumSize: const Size(0, 26),
              fixedSize: const Size.fromHeight(26),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFamily: 'Segoe UI',
              ),
            ),
            child: Text(l10n.done),
          ),
        ],
      ],
    );
  }
}

class _Roster extends StatelessWidget {
  const _Roster({
    required this.people,
    required this.speaking,
    required this.held,
    required this.layout,
    required this.palette,
    required this.editing,
    required this.keyed,
  });

  final List<OverlayPerson> people;
  final Set<String> speaking;
  final Set<String> held;
  final OverlayLayout layout;
  final OverlayPalette palette;
  final bool editing;
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    // With video on the HUD the window stays up (see `OverlayController`), so
    // every quiet entry fades by itself, avatars too. Not at an idle opacity
    // of zero, where the window fades after all: faded to nothing on the
    // colour-keyed window an entry would be a block of plate.
    final fadeEach =
        layout.idleOpacity > 0 &&
        people.any((person) => person.videos.isNotEmpty);
    final entries = [
      for (final person in people)
        _Person(
          key: ValueKey(person.userId),
          person: person,
          speaking: speaking.contains(person.userId),
          held: held.contains(person.userId),
          fadeEach: fadeEach,
          layout: layout,
          palette: palette,
          // In edit mode everybody stays visible whatever the idle opacity is
          // set to, or arranging a HUD that is invisible by design would mean
          // arranging nothing.
          forceVisible: editing,
          keyed: keyed,
        ),
    ];

    return layout.horizontal
        ? Row(mainAxisSize: MainAxisSize.min, children: entries)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: entries,
          );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    super.key,
    required this.person,
    required this.speaking,
    required this.held,
    required this.fadeEach,
    required this.layout,
    required this.palette,
    required this.forceVisible,
    required this.keyed,
  });

  final OverlayPerson person;
  final bool speaking;

  /// Stopped talking within the linger: still bright, no ring.
  final bool held;

  /// Whether this entry fades by itself while quiet, rather than with the
  /// window. Its name never does.
  final bool fadeEach;
  final OverlayLayout layout;
  final OverlayPalette palette;
  final bool forceVisible;
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    final size = layout.avatarSize;
    final videos = person.videos;
    final radius = videos.isEmpty ? size * _avatarRadiusFraction : _videoRadius;
    // Relative to the talking opacity, which the window is held at: a quiet
    // entry ends up at the idle opacity that was set, not at the product.
    final brightness = !fadeEach || speaking || held || forceVisible
        ? 1.0
        : layout.activeOpacity <= 0
        ? 0.0
        : (layout.idleOpacity / layout.activeOpacity).clamp(0.0, 1.0);

    final ring = AnimatedContainer(
      duration: _fade,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius + _ringWidth),
        border: Border.all(
          // The ring appears by gaining a colour, never by gaining a size.
          // Reserving the width is what stops every name on the HUD shifting
          // sideways when somebody draws breath.
          //
          // Quiet, an avatar's ring is the plate, not `Colors.transparent`:
          // transparent means "show what is behind", and behind is the key —
          // every silent person wore a ring of it. A video's is a fine light
          // edge instead, so dark video stands apart from the game.
          color: speaking
              ? Color(palette.speakingRing)
              : Color(videos.isEmpty ? palette.plate : palette.quietRing),
          width: _ringWidth,
        ),
      ),
      child: videos.isEmpty
          ? _Faded(
              brightness: brightness,
              keyed: keyed,
              palette: palette,
              child: _Avatar(
                person: person,
                size: size,
                radius: radius,
                palette: palette,
              ),
            )
          : _Videos(
              videos: videos,
              width: layout.videoWidth,
              radius: radius,
              muted: person.muted,
              palette: palette,
              // A quiet tile fades, its name does not; the window itself
              // stays up while video is on the HUD (`OverlayController`).
              brightness: brightness,
              keyed: keyed,
            ),
    );

    final name = DecoratedBox(
      decoration: BoxDecoration(
        // A plate behind the name, because the background here is whatever
        // the game happens to be drawing and white text on snow is not
        // readable.
        //
        // Under a video it is the design concept's name pill: radius 6,
        // 12.5 px semibold. Opaque, unlike the concept's 60 % black, because
        // anything half-transparent here blends towards the colour key.
        color: Color(palette.plate),
        borderRadius: BorderRadius.circular(videos.isEmpty ? 4 : 6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: EmojiText(
          person.name,
          style: TextStyle(
            color: Color(palette.text),
            fontSize: videos.isEmpty ? (size * 0.34).clamp(11.0, 20.0) : 12.5,
            fontWeight: videos.isEmpty ? null : FontWeight.w600,
            fontFamily: 'Segoe UI',
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(4),
      // Solid, always. The fade lives on the window now.
      //
      // This was an `AnimatedOpacity` down to `layout.idleOpacity`, and it
      // cannot stay one: the window is colour-keyed (see `kChromaKey`), so a
      // half-transparent avatar blends towards magenta rather than towards the
      // game — a quiet roster would have appeared as pink ghosts on an opaque
      // patch. `OverlayController` applies `idleOpacity` to the whole window
      // instead, after nobody has spoken for `prefs.linger`.
      //
      // What that costs, and it is the only thing it costs: one person talking
      // brings the whole roster to full rather than just them. The speaking
      // ring below is what still says which of them it is.
      // Rounded again, and the fringe is no longer a reason not to be.
      //
      // These were briefly squared into one solid rectangle, because a curved
      // edge antialiases into the colour key and every corner wore a thin
      // magenta line. Squaring was the wrong fix: it could not survive
      // fractional text widths or a display at 125%, where a whole logical
      // pixel is not a whole device pixel, and it made the HUD a slab.
      //
      // The key is derived from the plate now — see `OverlayPalette.chromaKey`
      // — so an edge blends plate-to-almost-plate and cannot be seen. Shape is
      // free again.
      child: videos.isEmpty
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ring,
                if (layout.showNames) ...[const SizedBox(width: 6), name],
              ],
            )
          // Under a video, never over it: a name laid on the picture is a
          // name on whatever the camera sees.
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ring,
                if (layout.showNames) ...[const SizedBox(height: 4), name],
              ],
            ),
    );
  }
}

/// Fades [child] to [brightness] while its person is quiet: translucent where
/// the window has real alpha, towards the plate where it is colour-keyed.
class _Faded extends StatelessWidget {
  const _Faded({
    required this.brightness,
    required this.keyed,
    required this.palette,
    required this.child,
  });

  final double brightness;
  final bool keyed;
  final OverlayPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: brightness.clamp(0.0, 1.0)),
    duration: _fade,
    child: child,
    builder: (context, value, child) => !keyed
        ? Opacity(opacity: value, child: child)
        : value >= 1
        ? child!
        : ColorFiltered(
            colorFilter: chromaSafeFilter(
              palette.chromaKey,
              brightness: value,
              towards: palette.plate,
            ),
            child: child,
          ),
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.person,
    required this.size,
    required this.radius,
    required this.palette,
  });

  final OverlayPerson person;
  final double size;
  final double radius;
  final OverlayPalette palette;

  @override
  Widget build(BuildContext context) {
    final bytes = person.avatar;

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        // An opaque backing, because an avatar is an arbitrary image somebody
        // chose and a PNG with an alpha channel is entirely ordinary. Without
        // it the transparent parts show whatever is behind — the colour key,
        // if the plate did not already cover it — and a cut-out avatar would
        // arrive as a magenta silhouette.
        child: ColoredBox(
          color: Color(palette.plate),
          child: bytes == null
              ? _Initials(person: person, size: size, palette: palette)
              : Image(
                  image: BoundedImage(MemoryImage(bytes)),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  // Bytes the homeserver served and we could not decode.
                  // Initials are what `MxAvatar` falls back to for the same
                  // reason.
                  errorBuilder: (_, _, _) =>
                      _Initials(person: person, size: size, palette: palette),
                ),
        ),
      ),
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials({
    required this.person,
    required this.size,
    required this.palette,
  });

  final OverlayPerson person;
  final double size;
  final OverlayPalette palette;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Color(palette.plate),
      child: Center(
        child: Text(
          initialsOf(person.name),
          style: TextStyle(
            color: Color(palette.text),
            fontSize: size * 0.4,
            fontFamily: 'Segoe UI',
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Stand-ins for laying the HUD out over a call that is empty or quiet.
///
/// With [withVideo] the first one shows a camera, so the tile's size can be
/// judged too.
List<OverlayPerson> _placeholders({bool withVideo = false}) => [
  OverlayPerson(
    userId: '#1',
    name: l10n.speaking,
    avatar: null,
    videos: withVideo ? const [OverlayVideo.placeholder] : const [],
  ),
  OverlayPerson(userId: '#2', name: l10n.listening, avatar: null),
  OverlayPerson(userId: '#3', name: l10n.listening, avatar: null),
];

/// A person's cameras and screens, side by side, in place of their avatar.
class _Videos extends StatelessWidget {
  const _Videos({
    required this.videos,
    required this.width,
    required this.radius,
    required this.muted,
    required this.palette,
    required this.brightness,
    required this.keyed,
  });

  final List<OverlayVideo> videos;
  final double width;
  final double radius;

  /// Shown once, on the first tile, which is their camera if they have one.
  final bool muted;
  final OverlayPalette palette;

  /// How much of the picture shows, 0 to 1.
  final double brightness;

  /// See [OverlayHud.keyed].
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < videos.length; i++) ...[
          if (i > 0)
            ColoredBox(
              color: Color(palette.plate),
              child: SizedBox(
                width: _videoGap,
                height: width / videos[i].aspectRatio,
              ),
            ),
          _VideoTile(
            key: ValueKey(videos[i].textureId),
            video: videos[i],
            width: width,
            radius: radius,
            muted: muted && i == 0,
            palette: palette,
            brightness: brightness,
            keyed: keyed,
          ),
        ],
      ],
    );
  }
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({
    super.key,
    required this.video,
    required this.width,
    required this.radius,
    required this.muted,
    required this.palette,
    required this.brightness,
    required this.keyed,
  });

  final OverlayVideo video;
  final double width;
  final double radius;
  final bool muted;
  final OverlayPalette palette;
  final double brightness;
  final bool keyed;

  @override
  Widget build(BuildContext context) {
    final height = (width / video.aspectRatio).roundToDouble();
    Widget picture = video.isPlaceholder
        ? Center(
            child: Icon(
              Icons.videocam_outlined,
              color: Color(palette.text),
              size: (height * 0.3).clamp(16.0, 48.0),
            ),
          )
        : Texture(
            textureId: video.textureId,
            filterQuality: FilterQuality.medium,
          );
    // Not rotated here: the native renderers hand over pixels that are
    // upright already. The rotation only shapes the tile (`aspectRatio`), as
    // in flutter_webrtc's own RTCVideoView.
    if (video.mirror) picture = Transform.flip(flipX: true, child: picture);

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width.roundToDouble(),
        height: height,
        // The plate behind the picture, for the frames before the first one
        // and the bars of a video that does not fill the tile. Inside the
        // fade where the window has real alpha, so a quiet tile is
        // translucent as a whole.
        child: ColoredBox(
          color: keyed ? Color(palette.plate) : const Color(0x00000000),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (video.isPlaceholder)
                keyed
                    ? picture
                    : ColoredBox(color: Color(palette.plate), child: picture)
              else
                TweenAnimationBuilder<double>(
                  tween: Tween(end: brightness.clamp(0.0, 1.0)),
                  duration: _fade,
                  child: picture,
                  // With real alpha (Linux, macOS) the tile itself turns
                  // translucent, as the design has it. Colour-keyed (Windows)
                  // nothing may be: the picture fades towards the plate
                  // instead, and keeps off the key.
                  builder: (context, value, picture) => !keyed
                      ? Opacity(
                          key: const Key('overlay_video_picture'),
                          opacity: value,
                          child: ColoredBox(
                            color: Color(palette.plate),
                            child: picture,
                          ),
                        )
                      : ColorFiltered(
                          key: const Key('overlay_video_picture'),
                          colorFilter: chromaSafeFilter(
                            palette.chromaKey,
                            brightness: value,
                            towards: palette.plate,
                          ),
                          child: picture!,
                        ),
                ),
              if (video.screen)
                Positioned(
                  top: 6,
                  right: 6,
                  child: DecoratedBox(
                    key: const Key('overlay_screen_badge'),
                    decoration: BoxDecoration(
                      // Opaque, like everything the HUD paints.
                      color: Color(palette.plate),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      child: Text(
                        l10n.screenBadge,
                        style: TextStyle(
                          color: Color(palette.text),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'Segoe UI',
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ),
                ),
              if (muted)
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: Container(
                    key: const Key('overlay_muted_dot'),
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: Color(palette.danger),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps every pixel of a video off the colour key.
///
/// The overlay window turns one exact colour into a hole (see
/// `OverlayPalette.chromaKey`). An avatar rarely hits it; a video of a dark
/// room does, in scattered pixels that flicker from frame to frame. So one
/// channel is squeezed into the range that excludes the key's value there,
/// with a margin of two for rounding.
///
/// The channel is the key's most extreme one, nearest 0 or 255, because the
/// squeeze costs as many levels as the key's value is away from that end.
/// For the shipped palettes the key is near black or white and that is a few
/// levels of one channel; a custom mid-tone surface costs more, but always
/// the least of the three.
///
/// A [brightness] below 1 first fades the picture towards the colour
/// [towards] (the plate), in the same matrix, so the squeeze still has the
/// last word and the faded picture cannot land on the key either.
ColorFilter chromaSafeFilter(
  int chromaKey, {
  double brightness = 1,
  int towards = 0,
}) => ColorFilter.matrix(
  chromaSafeMatrix(chromaKey, brightness: brightness, towards: towards),
);

/// The matrix behind [chromaSafeFilter].
@visibleForTesting
List<double> chromaSafeMatrix(
  int chromaKey, {
  double brightness = 1,
  int towards = 0,
}) {
  final (:channel, :scale, :offset) = chromaSafeChannel(chromaKey);
  final a = brightness.clamp(0.0, 1.0);
  final target = [
    (towards >> 16) & 0xFF,
    (towards >> 8) & 0xFF,
    towards & 0xFF,
  ];
  final matrix = <double>[];
  for (var row = 0; row < 3; row++) {
    // value * a + target * (1 - a), then the squeeze on its channel.
    final s = row == channel ? scale : 1.0;
    final o = row == channel ? offset : 0.0;
    for (var col = 0; col < 4; col++) {
      matrix.add(col == row ? a * s : 0);
    }
    matrix.add(target[row] * (1 - a) * s + o);
  }
  matrix.addAll([0, 0, 0, 1, 0]);
  return matrix;
}

/// Which channel [chromaSafeFilter] squeezes (0 red, 1 green, 2 blue), and
/// how: `value * scale + offset`.
@visibleForTesting
({int channel, double scale, double offset}) chromaSafeChannel(int chromaKey) {
  final values = [
    (chromaKey >> 16) & 0xFF,
    (chromaKey >> 8) & 0xFF,
    chromaKey & 0xFF,
  ];
  int cost(int value) => value < 128 ? value : 255 - value;
  var channel = 0;
  for (var i = 1; i < 3; i++) {
    if (cost(values[i]) < cost(values[channel])) channel = i;
  }
  final key = values[channel];
  if (key < 128) {
    // Into [key + 2, 255].
    final offset = key + 2.0;
    return (channel: channel, scale: (255 - offset) / 255, offset: offset);
  }
  // Into [0, key - 2].
  return (channel: channel, scale: (key - 2.0) / 255, offset: 0);
}
