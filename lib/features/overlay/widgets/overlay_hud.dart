// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/util/initials.dart';
import '../overlay_layout.dart';
import '../overlay_wire.dart';
import '../../../l10n/l10n.dart';
import '../../common/bounded_image.dart';

/// How long a person takes to fade in and out.
///
/// The same 120ms the sidebar's speaking ring uses, deliberately: the two are
/// the same signal about the same person, and a HUD that reacted on a different
/// beat would read as a second, disagreeing indicator.
const _fade = Duration(milliseconds: 120);

const _ringWidth = 2.0;
const _avatarRadiusFraction = 0.28;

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
    this.onDrag,
    this.onDragEnd,
    this.onEditDone,
    this.keyed = true,
  });

  final OverlaySnapshot snapshot;
  final Set<String> speaking;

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
        ? _placeholders
        : snapshot.people;

    return LayoutBuilder(
      builder: (context, constraints) {
        final roster = _Roster(
          people: people,
          speaking: editing ? {_placeholders.first.userId} : speaking,
          layout: layout,
          palette: snapshot.palette,
          editing: editing,
        );

        final hud = Stack(
          children: [
            if (editing) _EditVeil(palette: snapshot.palette, keyed: keyed),
            Positioned.fill(
              child: CustomMultiChildLayout(
                delegate: _HudLayout(
                  // Rounded to whole pixels. A rectangle only escapes
                  // antialiasing when its edges land on pixel boundaries —
                  // at x = 137.4 the compositor blends the leftmost column,
                  // and that blend is with the colour key.
                  left: (layout.x * constraints.maxWidth).roundToDouble(),
                  top: (layout.y * constraints.maxHeight).roundToDouble(),
                  inset: editing ? _editFrameInset : 0,
                ),
                children: [
                  LayoutId(
                    id: _HudSlot.roster,
                    child: editing
                        ? GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanUpdate: (details) {
                              // Fractions of the monitor, not pixels: a layout
                              // made at one resolution has to land in the same
                              // place when a game changes it.
                              final x =
                                  (layout.x +
                                          details.delta.dx /
                                              constraints.maxWidth)
                                      .clamp(0.0, 1.0);
                              final y =
                                  (layout.y +
                                          details.delta.dy /
                                              constraints.maxHeight)
                                      .clamp(0.0, 1.0);
                              onDrag?.call(x, y);
                            },
                            onPanEnd: (_) => onDragEnd?.call(),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.move,
                              child: _EditFrame(
                                palette: snapshot.palette,
                                child: roster,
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
  _HudLayout({required this.left, required this.top, required this.inset});

  final double left;
  final double top;
  final double inset;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(size);
    final roster = layoutChild(_HudSlot.roster, loose);
    final rosterOffset = Offset(left - inset, top - inset);
    positionChild(_HudSlot.roster, rosterOffset);

    if (!hasChild(_HudSlot.toolbar)) return;
    final toolbar = layoutChild(_HudSlot.toolbar, loose);
    final above = rosterOffset.dy - _toolbarGap - toolbar.height;
    final y = above >= 0
        ? above
        : (rosterOffset.dy + roster.height + _toolbarGap).clamp(
            0.0,
            (size.height - toolbar.height).clamp(0.0, double.infinity),
          );
    final x = rosterOffset.dx.clamp(
      0.0,
      (size.width - toolbar.width).clamp(0.0, double.infinity),
    );
    positionChild(_HudSlot.toolbar, Offset(x, y));
  }

  @override
  bool shouldRelayout(_HudLayout oldDelegate) =>
      left != oldDelegate.left ||
      top != oldDelegate.top ||
      inset != oldDelegate.inset;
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
    required this.layout,
    required this.palette,
    required this.editing,
  });

  final List<OverlayPerson> people;
  final Set<String> speaking;
  final OverlayLayout layout;
  final OverlayPalette palette;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final entries = [
      for (final person in people)
        _Person(
          key: ValueKey(person.userId),
          person: person,
          speaking: speaking.contains(person.userId),
          layout: layout,
          palette: palette,
          // In edit mode everybody stays visible whatever the idle opacity is
          // set to, or arranging a HUD that is invisible by design would mean
          // arranging nothing.
          forceVisible: editing,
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
    required this.layout,
    required this.palette,
    required this.forceVisible,
  });

  final OverlayPerson person;
  final bool speaking;
  final OverlayLayout layout;
  final OverlayPalette palette;
  final bool forceVisible;

  @override
  Widget build(BuildContext context) {
    final size = layout.avatarSize;
    final radius = size * _avatarRadiusFraction;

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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: _fade,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius + _ringWidth),
              border: Border.all(
                // The ring appears by gaining a colour, never by gaining a
                // size. Reserving the width is what stops every name on the
                // HUD shifting sideways when somebody draws breath.
                //
                // The quiet colour is the plate, not `Colors.transparent`.
                // Transparent means "show what is behind", and behind is the
                // key — every silent person wore a ring of it.
                color: speaking
                    ? Color(palette.speakingRing)
                    : Color(palette.plate),
                width: _ringWidth,
              ),
            ),
            child: _Avatar(
              person: person,
              size: size,
              radius: radius,
              palette: palette,
            ),
          ),
          if (layout.showNames) ...[
            const SizedBox(width: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                // A plate behind the name, because the background here is
                // whatever the game happens to be drawing and white text on
                // snow is not readable.
                color: Color(palette.plate),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  person.name,
                  style: TextStyle(
                    color: Color(palette.text),
                    fontSize: (size * 0.34).clamp(11.0, 20.0),
                    fontFamily: 'Segoe UI',
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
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
List<OverlayPerson> get _placeholders => [
  OverlayPerson(userId: '#1', name: l10n.speaking, avatar: null),
  OverlayPerson(userId: '#2', name: l10n.listening, avatar: null),
  OverlayPerson(userId: '#3', name: l10n.listening, avatar: null),
];
