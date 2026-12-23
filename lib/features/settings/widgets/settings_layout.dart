// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import '../../common/app_tooltip.dart';
import '../../common/measure_size.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../phone/phone_layout.dart';

import '../../../theme/theme_context.dart';
import '../../../l10n/l10n.dart';

/// One pane of the settings screen: a title and a scrolling body.
///
/// Every pane goes through this so they share their measurements. Panes that
/// set their own padding drift apart from each other within a release or two.
class SettingsPane extends StatelessWidget {
  const SettingsPane({
    super.key,
    required this.title,
    this.description,
    this.floatingDescription = true,
    this.aside,
    this.pinAsideFrom,
    this.pinnedCard,
    required this.children,
  });

  final String title;
  final String? description;

  /// Whether the floating layouts show [description] under the title. The
  /// design leaves it out where the page speaks for itself (Account,
  /// Sessions, Security, Appearance).
  final bool floatingDescription;

  /// The floating layouts' second column: a preview of what the page
  /// changes, or what goes with it. Sits under the main column when the
  /// window is too narrow for both.
  final Widget? aside;

  /// The least height [aside] can shrink to. Where the pane has that, and the
  /// two sit side by side, [aside] stays in view while the main column scrolls
  /// past it. For a preview of something set far down the page.
  ///
  /// Null: [aside] scrolls along.
  final double? pinAsideFrom;

  /// What stands in for [aside] where the two columns do not fit: a card
  /// under the title that stays at the top while the page scrolls.
  final Widget? pinnedCard;

  final List<Widget> children;

  /// Wide enough for a device row, narrow enough that text does not run across
  /// a maximised window in one line.
  static const maxContentWidth = 660.0;

  /// The floating layouts' main column, and the aside next to it.
  static const floatingMainWidth = 632.0;
  static const floatingAsideWidth = 500.0;
  static const floatingColumnGap = 24.0;

  /// Whether a pane this wide shows [aside] next to the main column rather
  /// than under it.
  static bool fitsAside(double width) =>
      width >= floatingMainWidth + floatingColumnGap + 360 + 24;

  /// Below this height a pinned card would cover too much of the page, so it
  /// scrolls along instead.
  static const _minPinHeight = 420.0;

  /// The room a pinned aside or card keeps to the edges of the pane.
  static const _pinMargin = 12.0;

  /// The room a pinned card leaves for the Esc pill in the corner.
  static const _escWidth = 100.0;

  static const _headingGap = 22.0;

  @override
  Widget build(BuildContext context) {
    return _floating(context);
  }

  Widget _floating(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final description = floatingDescription ? this.description : null;
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = aside != null && fitsAside(constraints.maxWidth);
        final heading = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: floatingMainWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: text.title.copyWith(
                  fontSize: text.sized(26),
                  fontWeight: FontWeight.w700,
                  color: colors.textHeader,
                ),
              ),
              if (description case final line?) ...[
                const SizedBox(height: 4),
                Text(
                  line,
                  style: text.messageBody.copyWith(color: colors.textMuted),
                ),
              ],
            ],
          ),
        );
        if (side && pinAsideFrom != null) {
          return _pinned(context, heading, main, constraints.maxHeight);
        }
        if (!side) {
          if (pinnedCard case final card?) {
            return _pinnedCard(context, heading, main, card, constraints);
          }
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 24, 12, 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              const SizedBox(height: 22),
              if (side)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: floatingMainWidth, child: main),
                    const SizedBox(width: floatingColumnGap),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: floatingAsideWidth,
                        ),
                        child: aside,
                      ),
                    ),
                  ],
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: floatingMainWidth,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      main,
                      if (aside case final widget?) ...[
                        const SizedBox(height: 22),
                        widget,
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// Two columns: [aside] stays, [main] scrolls.
  Widget _pinned(
    BuildContext context,
    Widget heading,
    Widget main,
    double height,
  ) {
    final least = pinAsideFrom!;
    final room = height - _headingGap - _pinMargin;
    final pins = room >= least;
    // Where it can, it also fits under the title, before anything is scrolled.
    final underTitle = room - 24 - 40 * settingsTextScale(context);
    final aside = Padding(
      padding: const EdgeInsets.only(top: _headingGap, bottom: _pinMargin),
      child: Align(
        alignment: Alignment.topLeft,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: floatingAsideWidth,
            maxHeight: pins ? math.max(least, underTitle) : double.infinity,
          ),
          child: this.aside,
        ),
      ),
    );
    return _page(ReadingOrderTraversalPolicy(), [
      _headingSliver(heading),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverCrossAxisGroup(
          slivers: [
            SliverConstrainedCrossAxis(
              maxExtent: floatingMainWidth + floatingColumnGap,
              sliver: SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    0,
                    _headingGap,
                    floatingColumnGap,
                    48,
                  ),
                  child: main,
                ),
              ),
            ),
            _pinnedSliver(
              pins ? _AlwaysRevealed(child: aside) : aside,
              pins: pins,
            ),
          ],
        ),
      ),
    ]);
  }

  /// One column: [card] stays at the top, [main] scrolls under it.
  Widget _pinnedCard(
    BuildContext context,
    Widget heading,
    Widget main,
    Widget card,
    BoxConstraints constraints,
  ) {
    final room =
        constraints.maxWidth - 24 - (isPhoneLayout(context) ? 0 : _escWidth);
    Widget column(Widget child, double width) => Align(
      alignment: Alignment.topLeft,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: child,
      ),
    );
    // By position alone, Tab would skip the card once fields have scrolled off
    // above it.
    Widget inOrder(double order, Widget child) => FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: FocusTraversalGroup(child: child),
    );
    return _page(OrderedTraversalPolicy(), [
      _headingSliver(heading, gap: _headingGap - _pinMargin),
      _PinnedCardSliver(
        paneHeight: constraints.maxHeight,
        child: Padding(
          padding: const EdgeInsets.all(_pinMargin),
          child: inOrder(1, column(card, math.min(room, floatingMainWidth))),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          12,
          _headingGap - _pinMargin,
          12,
          48,
        ),
        sliver: SliverToBoxAdapter(
          child: inOrder(2, column(main, floatingMainWidth)),
        ),
      ),
    ]);
  }

  /// The same widgets for both forms, so the page keeps its place when the
  /// window is resized from one to the other.
  static Widget _page(FocusTraversalPolicy policy, List<Widget> slivers) =>
      FocusTraversalGroup(
        policy: policy,
        child: _FocusInView(child: CustomScrollView(slivers: slivers)),
      );

  static Widget _headingSliver(Widget heading, {double gap = 0}) =>
      SliverPadding(
        padding: EdgeInsets.fromLTRB(12, 24, 12, gap),
        sliver: SliverToBoxAdapter(
          child: Align(alignment: Alignment.topLeft, child: heading),
        ),
      );

  static Widget _pinnedSliver(Widget child, {required bool pins}) => pins
      ? PinnedHeaderSliver(child: child)
      : SliverToBoxAdapter(child: child);
}

/// Scrolls to whatever in [child] gets the focus.
///
/// Tab only ever scrolls in its own direction. From something pinned, or round
/// the end of the page, the next field can be the other way.
class _FocusInView extends StatefulWidget {
  const _FocusInView({required this.child});

  final Widget child;

  @override
  State<_FocusInView> createState() => _FocusInViewState();
}

class _FocusInViewState extends State<_FocusInView> {
  /// The last one focused in here. It gets the focus back when a dialog closes
  /// or the window is active again, and the page may have been scrolled since.
  FocusNode? _last;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    final context = node?.context;
    if (node is FocusScopeNode || context == null || !context.mounted) return;
    if (context.findAncestorStateOfType<_FocusInViewState>() != this) return;
    if (node == _last) return;
    _last = node;
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      Scrollable.ensureVisible(context, alignmentPolicy: policy);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Pins [child] while it leaves at least half of the pane to the page.
class _PinnedCardSliver extends StatefulWidget {
  const _PinnedCardSliver({required this.paneHeight, required this.child});

  final double paneHeight;
  final Widget child;

  @override
  State<_PinnedCardSliver> createState() => _PinnedCardSliverState();
}

class _PinnedCardSliverState extends State<_PinnedCardSliver> {
  /// Zero until laid out once. The same pinned or not, so measuring settles.
  double _height = 0;

  @override
  Widget build(BuildContext context) => SettingsPane._pinnedSliver(
    MeasureSize(
      onChange: (size) {
        if (mounted) setState(() => _height = size.height);
      },
      child: widget.child,
    ),
    pins:
        widget.paneHeight >= SettingsPane._minPinHeight &&
        _height <= widget.paneHeight / 2,
  );
}

/// How much larger than designed text is drawn here.
double settingsTextScale(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(context.text.sized(100)) / 100;

/// Keeps the page still when focus moves into [child], which is pinned and so
/// in view already.
///
/// Inside a [SliverCrossAxisGroup] the page's viewport cannot tell, and would
/// scroll to where the child sits when nothing is pinned.
class _AlwaysRevealed extends SingleChildRenderObjectWidget {
  const _AlwaysRevealed({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAlwaysRevealed(Scrollable.of(context).position);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAlwaysRevealed renderObject,
  ) => renderObject.position = Scrollable.of(context).position;
}

class _RenderAlwaysRevealed extends RenderProxyBox
    implements RenderAbstractViewport {
  _RenderAlwaysRevealed(this.position);

  ScrollPosition position;

  @override
  RevealedOffset getOffsetToReveal(
    RenderObject target,
    double alignment, {
    Rect? rect,
    Axis? axis,
  }) => RevealedOffset(
    offset: position.pixels,
    rect: MatrixUtils.transformRect(
      target.getTransformTo(this),
      rect ?? target.paintBounds,
    ),
  );

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {}
}

/// Small caps label above a run of related settings.
class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: context.text.fieldLabel.copyWith(
          fontSize: context.text.sized(12),
          fontWeight: FontWeight.w600,
          letterSpacing: 0.72,
          color: context.colors.textMuted,
        ),
      ),
    );
  }
}

/// A raised block grouping controls that belong together.
///
/// A `Material` rather than a `Container`, so the card *is* the nearest
/// material ancestor for whatever sits in it. With a plain coloured container,
/// a `ListTile` or `InkWell` inside paints its background and ink on some
/// material further up — behind the card's own opaque background, where none of
/// it can be seen. Flutter asserts about exactly this, and the app only got
/// away with it because splashes are globally disabled.
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    // The floating design has no boxes around a section: the rows sit on the
    // page under their label, and only a row being hovered gets a fill.
    return Material(
      type: MaterialType.transparency,
      child: Padding(padding: const EdgeInsets.only(bottom: 14), child: child),
    );
  }
}

/// A boxed card in a pane's second column (the design's "Encryption",
/// "Preview" and the like).
class SettingsAsideCard extends StatelessWidget {
  const SettingsAsideCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: ShapeDecoration(
        color: colors.textHeader.withValues(alpha: 0.04),
        shape: context.shapes.rounded(
          16,
          BorderSide(color: colors.textHeader.withValues(alpha: 0.06)),
        ),
      ),
      child: child,
    );
  }
}

/// A labelled row with a control on the right.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    this.details,
    this.hint,
    this.trailing,
    this.leading,
  });

  final String title;
  final String? subtitle;

  /// The long explanation, folded behind a "More" under [subtitle]. See
  /// [SettingsDetails].
  final String? details;

  /// Explanation shown on hover instead of under the title. See [SettingsHint].
  final String? hint;

  final Widget? trailing;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final row = _row(context);
    return hint == null ? row : SettingsHint(message: hint!, child: row);
  }

  Widget _row(BuildContext context) {
    final trailing = this.trailing;
    // On a phone a control wider than a switch goes under its title, where
    // it has the whole width instead of what the title leaves over.
    final stacked =
        trailing != null &&
        trailing is! Switch &&
        trailing is! CompactSwitch &&
        isPhoneLayout(context);
    final text = _text(context);
    if (stacked) {
      return Row(
        children: [
          if (leading case final widget?) ...[
            widget,
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                text,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: trailing),
              ],
            ),
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (leading case final widget?) ...[widget, const SizedBox(width: 12)],
        Expanded(child: text),
        if (trailing case final widget?) ...[const SizedBox(width: 16), widget],
      ],
    );
  }

  Widget _text(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: context.text.messageBody.copyWith(
            color: context.colors.textHeader,
          ),
        ),
        if (subtitle case final text?) ...[
          const SizedBox(height: 2),
          Text(
            text,
            style: context.text.timestamp.copyWith(
              fontSize: context.text.sized(12),
              color: context.colors.textMuted,
            ),
          ),
        ],
        if (details case final text?) SettingsDetails(text),
      ],
    );
  }
}

/// A label with a control beside it, the label in a column of its own
/// [labelWidth] wide. On a phone the label goes above the control instead,
/// which then has the whole width.
class SettingsLabeledRow extends StatelessWidget {
  const SettingsLabeledRow({
    super.key,
    required this.label,
    required this.labelWidth,
    required this.child,
    this.style,
  });

  final String label;
  final double labelWidth;
  final Widget child;

  /// The label's style; the message body's by default.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, style: style ?? context.text.messageBody);
    if (isPhoneLayout(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [text, child],
      );
    }
    return Row(
      children: [
        SizedBox(width: labelWidth, child: text),
        Expanded(child: child),
      ],
    );
  }
}

/// A switch with a label, and the one place a settings toggle should be built.
///
/// Before this existed every toggle was a raw `SwitchListTile` written out at
/// the call site, and they had drifted: some named an active colour, some let
/// Material pick one, and the padding differed pane to pane. The switch colour
/// now comes from `switchTheme` in `theme_builder.dart`, so nothing here names
/// it either.
///
/// [subtitle] and [hint] are the same choice [SettingsRow] offers, and the rule
/// is the one in [SettingsHint]: a warning about what the switch will do stays
/// on the page as a [subtitle]; a description of what it is for goes behind a
/// [hint]. Passing both is allowed but usually means the text wants splitting.
class SettingsSwitchTile extends StatelessWidget {
  const SettingsSwitchTile({
    super.key,
    required this.value,
    required this.title,
    required this.onChanged,
    this.subtitle,
    this.details,
    this.hint,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 8),
  });

  final bool value;
  final String title;

  /// Shown under the title, on the page. For text that has to be read *before*
  /// the switch is touched.
  final String? subtitle;

  /// The long explanation, folded behind a "More" under [subtitle].
  final String? details;

  /// Shown on hover. For text that explains rather than warns.
  final String? hint;

  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    return SettingsToggleRow(
      value: value,
      title: title,
      subtitle: subtitle,
      details: details,
      hint: hint,
      onChanged: onChanged,
    );
  }
}

/// A small run of mutually exclusive options.
///
/// Hand-rolled rather than `SegmentedButton` because the theme extension styles
/// the app's own widgets, not Material's — a stock segmented button arrives
/// with its own colour scheme and does not follow the palette.
class SettingsChoice<T> extends StatelessWidget {
  const SettingsChoice({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.accent = false,
    this.compact = false,
    this.wrap = true,
    this.dotOf,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  /// In the floating layouts, the chosen segment is filled with the accent
  /// rather than a neutral highlight: for the few choices that shape the
  /// whole app (layout, card background, link previews).
  final bool accent;

  /// In the floating layouts, each segment as wide as its label instead of
  /// the whole row shared out: for a choice that sits beside a title.
  final bool compact;

  /// Whether labels that do not fit side by side go on further lines on a
  /// phone. Off where the choice stands above something that needs the
  /// height more; long labels are cut off there.
  final bool wrap;

  /// In the floating layouts, a coloured dot before each label (a status).
  final Color? Function(T)? dotOf;

  Widget _segments(BuildContext context) => LayoutBuilder(
    // In a row that gives no width, each segment takes its label's width.
    builder: (context, constraints) {
      final bounded = constraints.hasBoundedWidth;
      final columns = wrap && bounded && isPhoneLayout(context)
          ? _columnsFor(context, constraints.maxWidth - _padding * 2)
          : values.length;
      return _segmentsFor(context, compact || !bounded, columns);
    },
  );

  static const _padding = 3.0;

  /// How many segments fit side by side with their whole label. On a phone
  /// the rest goes on further lines instead of being cut off.
  int _columnsFor(BuildContext context, double width) {
    var widest = 0.0;
    for (final value in values) {
      final label = TextPainter(
        text: TextSpan(
          text: labelOf(value),
          style: DefaultTextStyle.of(
            context,
          ).style.merge(_Segment.labelStyle(context, compact: compact)),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final needed =
          label.width +
          _Segment.sidePadding(compact: compact) * 2 +
          (dotOf?.call(value) == null ? 0 : _Segment.dotWidth);
      label.dispose();
      if (needed > widest) widest = needed;
    }
    final fitting = (width / widest.ceil()).floor().clamp(1, values.length);
    if (fitting == values.length) return fitting;
    // Even lines where there is a choice: 2 and 2 rather than 3 and 1.
    final lines = (values.length / fitting).ceil();
    return (values.length / lines).ceil();
  }

  Widget _segmentsFor(BuildContext context, bool compact, int columns) {
    final colors = context.colors;
    Widget segment(T value) => _Segment(
      key: ValueKey('segment_$value'),
      label: labelOf(value),
      selected: value == selected,
      accent: accent,
      compact: compact,
      dot: dotOf?.call(value),
      onTap: () => onChanged(value),
    );
    return Container(
      padding: const EdgeInsets.all(_padding),
      decoration: BoxDecoration(
        color: colors.inputBackgroundAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: columns < values.length
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var start = 0; start < values.length; start += columns)
                  Row(
                    children: [
                      // One left over takes the whole line.
                      if (start == values.length - 1)
                        Expanded(child: segment(values[start]))
                      else
                        for (var i = start; i < start + columns; i++)
                          Expanded(
                            child: i < values.length
                                ? segment(values[i])
                                : const SizedBox.shrink(),
                          ),
                    ],
                  ),
              ],
            )
          : Row(
              mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
              children: [
                for (final value in values)
                  compact ? segment(value) : Expanded(child: segment(value)),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _segments(context);
  }
}

/// Puts an explanation behind a hover rather than under the control.
///
/// Settings panes accumulate prose: every switch grows a paragraph saying what
/// it does and why, and a screen of those is harder to read than a screen of
/// labels. A hint moves the paragraph to a tooltip, where somebody who wants it
/// can find it and somebody scanning for a switch is not made to read past it.
///
/// **Not everything belongs here.** A warning about what a control will do is
/// read *before* the click or not at all; a live readout of a value is the
/// point of the row rather than an aside about it; and a security claim hidden
/// behind a hover is a security claim nobody sees. Those stay on the page. The
/// test is roughly: would somebody who never hovers be worse off than annoyed?
class SettingsHint extends StatelessWidget {
  const SettingsHint({super.key, required this.message, required this.child});

  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AppTooltip(
      // A rich message rather than a plain one, only so the text can be given
      // a width. `Tooltip` otherwise wraps at the window edge, and these run
      // long enough to become a single unreadable band across a maximised
      // window. Delay and styling still come from the theme, which is what
      // keeps the tooltip-delay setting in charge of all of them.
      richMessage: WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Text(message, style: Theme.of(context).tooltipTheme.textStyle),
        ),
      ),
      child: child,
    );
  }
}

/// A long explanation folded behind a small "More", for the text that used to
/// sit on the page in full.
///
/// Where somebody lands, the page should say as little as it can: one short
/// sentence per option, and the reasoning one click away for whoever wants
/// it. Unlike a [SettingsHint] it is found without hovering and can be read
/// at leisure, so it also suits warnings that are worth knowing but not
/// needed before every click. A warning that *is* needed before the click
/// belongs in the short sentence itself.
class SettingsDetails extends StatefulWidget {
  const SettingsDetails(this.text, {super.key, this.label});

  final String text;

  /// The link's text while closed; "More" by default.
  final String? label;

  @override
  State<SettingsDetails> createState() => _SettingsDetailsState();
}

class _SettingsDetailsState extends State<SettingsDetails> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final style = text.timestamp.copyWith(
      fontSize: text.sized(12),
      color: colors.textMuted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_open)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(widget.text, style: style.copyWith(height: 1.45)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: _HoverText(
            onTap: () => setState(() => _open = !_open),
            // Hovering brightens the link rather than dimming it, so it never
            // loses contrast against the row's own hover fill.
            builder: (hovered) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                _open ? l10n.showLess : widget.label ?? l10n.more,
                style: style.copyWith(
                  color: hovered ? colors.textHeader : colors.textLink,
                  decoration: hovered ? TextDecoration.underline : null,
                  decorationColor: colors.textHeader,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Separator inside a [SettingsCard].
class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(height: 8);
}

/// A "More" row that folds away the settings few people change.
///
/// Used by the floating layouts, where each section shows only what most
/// people need and the rest one click away.
class SettingsMore extends StatefulWidget {
  const SettingsMore({super.key, required this.label, required this.children});

  /// What is behind it, e.g. "More: fading, placement".
  final String label;
  final List<Widget> children;

  @override
  State<SettingsMore> createState() => _SettingsMoreState();
}

class _SettingsMoreState extends State<SettingsMore> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsMoreHeader(
          open: _open,
          label: widget.label,
          onTap: () => setState(() => _open = !_open),
        ),
        if (_open) ...[const SizedBox(height: 8), ...widget.children],
      ],
    );
  }
}

/// The row that opens a floating [SettingsMore]; on its own for a page that
/// keeps the open state itself.
class SettingsMoreHeader extends StatelessWidget {
  const SettingsMoreHeader({
    super.key,
    required this.open,
    required this.label,
    required this.onTap,
    this.tapKey,
  });

  final bool open;
  final String label;
  final VoidCallback onTap;

  /// A key on the clickable part itself, for tests.
  final Key? tapKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Align(
      alignment: Alignment.centerLeft,
      child: _HoverText(
        key: tapKey,
        onTap: onTap,
        builder: (hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: const Duration(milliseconds: 160),
                child: Icon(
                  Icons.chevron_right,
                  size: 14,
                  color: hovered ? colors.textHeader : colors.textMuted,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  open ? l10n.showLess : label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.subtitle.copyWith(
                    fontSize: context.text.sized(13),
                    color: hovered ? colors.textHeader : colors.textMuted,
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

/// The floating layouts' switch row: the label on the left, a short note
/// beside the switch, a longer one under the label.
///
/// Short [hint]s (the design's grey text next to the switch) stay on the
/// page; anything longer than fits beside the switch goes behind a hover, as
/// [SettingsHint] says.
class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    super.key,
    required this.value,
    required this.title,
    required this.onChanged,
    this.subtitle,
    this.details,
    this.hint,
    this.inline,
  });

  final bool value;
  final String title;
  final String? subtitle;

  /// The long explanation, folded behind a "More" under [subtitle].
  final String? details;
  final String? hint;

  /// A few words right after the title, in grey ("newest first").
  final String? inline;
  final ValueChanged<bool>? onChanged;

  static const _inlineHintLimit = 48;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;
    final enabled = onChanged != null;
    final short = hint != null && hint!.length <= _inlineHintLimit;
    final row = _HoverRow(
      onTap: enabled ? () => onChanged!(!value) : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: title,
                      children: [
                        if (inline case final note?)
                          TextSpan(
                            text: '  $note',
                            style: text.timestamp.copyWith(
                              fontSize: text.sized(12.5),
                              color: colors.textMuted,
                            ),
                          ),
                      ],
                    ),
                    style: text.messageBody.copyWith(color: colors.textHeader),
                  ),
                  if (subtitle case final line?)
                    Text(
                      line,
                      style: text.timestamp.copyWith(
                        fontSize: text.sized(12),
                        color: colors.textMuted,
                      ),
                    ),
                  if (details case final more?) SettingsDetails(more),
                ],
              ),
            ),
            if (short) ...[
              const SizedBox(width: 14),
              Text(
                hint!,
                style: text.timestamp.copyWith(
                  fontSize: text.sized(12),
                  color: colors.textMuted,
                ),
              ),
            ],
            const SizedBox(width: 14),
            // The whole row is the target, so the switch needs no room.
            CompactSwitch(value: value, onChanged: onChanged, tight: true),
          ],
        ),
      ),
    );
    return Semantics(
      toggled: value,
      label: title,
      child: hint != null && !short
          ? SettingsHint(message: hint!, child: row)
          : row,
    );
  }
}

/// The design's switch: 38 by 22, a light neutral track when on
/// ([AppPalette.switchOn]) and a dark one when off, so the state reads by
/// lightness and the accent stays for the page's main button.
class CompactSwitch extends StatelessWidget {
  const CompactSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.tight = false,
  });

  /// Whether the switch stays its drawn size on a phone, instead of taking
  /// the room a finger needs: for a row that is a target as a whole.
  final bool tight;

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final roomy = !tight && isPhoneLayout(context);
    return MouseRegion(
      cursor: onChanged == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Padding(
          padding: roomy
              ? const EdgeInsets.symmetric(
                  horizontal: (kPhoneTouchTarget - 38) / 2,
                  vertical: (kPhoneTouchTarget - 22) / 2,
                )
              : EdgeInsets.zero,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: 38,
            height: 22,
            decoration: BoxDecoration(
              color: value
                  ? colors.switchOn
                  : colors.textHeader.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(11),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 18,
                height: 18,
                margin: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: colors.switchThumb,
                  shape: BoxShape.circle,
                  // Light knob on a light track: the shadow is what keeps its
                  // edge visible when the switch is on.
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row that lights up under the pointer, reaching 8 px past the text on
/// either side so the fill does not hug the words.
class _HoverRow extends StatefulWidget {
  const _HoverRow({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -8,
              right: -8,
              top: 0,
              bottom: 0,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                decoration: BoxDecoration(
                  color: _hovered && widget.onTap != null
                      ? context.colors.textHeader.withValues(alpha: 0.07)
                      : context.colors.textHeader.withValues(alpha: 0),
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: isPhoneLayout(context) ? kPhoneTouchTarget : 0,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: widget.child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HoverText extends StatefulWidget {
  const _HoverText({super.key, required this.builder, required this.onTap});

  final Widget Function(bool hovered) builder;
  final VoidCallback onTap;

  @override
  State<_HoverText> createState() => _HoverTextState();
}

class _HoverTextState extends State<_HoverText> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: isPhoneLayout(context)
          ? SizedBox(
              height: kPhoneTouchTarget,
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                child: widget.builder(_hovered),
              ),
            )
          : widget.builder(_hovered),
    ),
  );
}

/// One option of the floating [SettingsChoice].
class _Segment extends StatefulWidget {
  const _Segment({
    super.key,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.compact = false,
    this.dot,
  });

  final String label;
  final bool selected;
  final bool accent;
  final bool compact;
  final Color? dot;
  final VoidCallback onTap;

  static double sidePadding({required bool compact}) => compact ? 10 : 8;

  /// The coloured dot and the gap after it.
  static const dotWidth = 14.0;

  static TextStyle labelStyle(BuildContext context, {required bool compact}) =>
      context.text.buttonLabel.copyWith(
        fontSize: context.text.sized(compact ? 12 : 12.5),
        fontWeight: FontWeight.w600,
      );

  @override
  State<_Segment> createState() => _SegmentState();
}

class _SegmentState extends State<_Segment> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selected = widget.selected;
    final fill = selected
        ? (widget.accent
              ? colors.accent
              : colors.textHeader.withValues(alpha: 0.12))
        : _hovered
        ? colors.textHeader.withValues(alpha: 0.06)
        : colors.textHeader.withValues(alpha: 0);
    final foreground = selected && widget.accent
        ? colors.textOnAccent
        : selected || _hovered
        ? colors.textHeader
        : colors.textPrimary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: isPhoneLayout(context)
              ? kPhoneTouchTarget
              : widget.compact
              ? 26
              : 28,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(
            horizontal: _Segment.sidePadding(compact: widget.compact),
          ),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.dot case final dot?) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: _Segment.dotWidth - 7),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _Segment.labelStyle(
                    context,
                    compact: widget.compact,
                  ).copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
