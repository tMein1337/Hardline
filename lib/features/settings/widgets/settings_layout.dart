// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../common/app_tooltip.dart';
import 'package:flutter/material.dart';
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

  final List<Widget> children;

  /// Wide enough for a device row, narrow enough that text does not run across
  /// a maximised window in one line.
  static const maxContentWidth = 660.0;

  /// The floating layouts' main column, and the aside next to it.
  static const floatingMainWidth = 632.0;
  static const floatingAsideWidth = 500.0;
  static const floatingColumnGap = 24.0;

  @override
  Widget build(BuildContext context) {
    if (context.shapes.floating) return _floating(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(40, 60, 40, 80),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: context.text.title.copyWith(
                  fontSize: context.text.sized(20),
                ),
              ),
              if (description case final text?) ...[
                const SizedBox(height: 6),
                Text(text, style: context.text.subtitle),
              ],
              const SizedBox(height: 24),
              ...children,
            ],
          ),
        ),
      ),
    );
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
        final side =
            aside != null &&
            constraints.maxWidth >=
                floatingMainWidth + floatingColumnGap + 360 + 24;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 24, 12, 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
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
                        style: text.messageBody.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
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
}

/// Small caps label above a run of related settings.
class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    if (context.shapes.floating) {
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text.toUpperCase(), style: context.text.fieldLabel),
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
    final colors = context.colors;
    // The floating design has no boxes around a section: the rows sit on the
    // page under their label, and only a row being hovered gets a fill.
    if (context.shapes.floating) {
      return Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: child,
        ),
      );
    }
    return Material(
      color: colors.elevatedSurface,
      // `shape` draws the fill and the outline together, so the border does not
      // need a second box of its own.
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(context.metrics.rowRadius * 2),
        side: BorderSide(color: colors.divider),
      ),
      child: Padding(
        padding: padding ?? const EdgeInsets.all(16),
        child: child,
      ),
    );
  }
}

/// A boxed card in the floating layouts' second column (the design's
/// "Encryption", "Preview" and the like); a plain [SettingsCard] in legacy.
class SettingsAsideCard extends StatelessWidget {
  const SettingsAsideCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    if (!context.shapes.floating) {
      return SettingsCard(padding: padding, child: child);
    }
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
          style: context.shapes.floating
              ? context.text.messageBody.copyWith(
                  color: context.colors.textHeader,
                )
              : context.text.username,
        ),
        if (subtitle case final text?) ...[
          const SizedBox(height: 2),
          Text(
            text,
            style: context.shapes.floating
                ? context.text.timestamp.copyWith(
                    fontSize: context.text.sized(12),
                    color: context.colors.textMuted,
                  )
                : context.text.subtitle,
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
    if (context.shapes.floating) {
      return SettingsToggleRow(
        value: value,
        title: title,
        subtitle: subtitle,
        details: details,
        hint: hint,
        onChanged: onChanged,
      );
    }
    final tile = SwitchListTile(
      contentPadding: contentPadding,
      value: value,
      title: Text(title, style: context.text.messageBody),
      subtitle: subtitle == null && details == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (subtitle case final line?)
                  Text(line, style: context.text.timestamp),
                if (details case final text?) SettingsDetails(text),
              ],
            ),
      onChanged: onChanged,
    );

    return hint == null ? tile : SettingsHint(message: hint!, child: tile);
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

  /// In the floating layouts, a coloured dot before each label (a status).
  final Color? Function(T)? dotOf;

  Widget _segments(BuildContext context) => LayoutBuilder(
    // In a row that gives no width (where the legacy chips simply wrapped),
    // each segment takes its label's width.
    builder: (context, constraints) =>
        _segmentsFor(context, compact || !constraints.hasBoundedWidth),
  );

  Widget _segmentsFor(BuildContext context, bool compact) {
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
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.inputBackgroundAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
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
    final colors = context.colors;
    if (context.shapes.floating) return _segments(context);
    final radius = BorderRadius.circular(context.metrics.rowRadius);

    return Wrap(
      spacing: 8,
      children: [
        for (final value in values)
          Material(
            color: value == selected ? colors.accent : colors.floatingSurface,
            borderRadius: radius,
            child: InkWell(
              onTap: () => onChanged(value),
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Text(
                  labelOf(value),
                  style: context.text.buttonLabel.copyWith(
                    color: value == selected
                        ? colors.textOnAccent
                        : colors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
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
    final style = context.shapes.floating
        ? text.timestamp.copyWith(
            fontSize: text.sized(12),
            color: colors.textMuted,
          )
        : text.timestamp;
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
  Widget build(BuildContext context) => context.shapes.floating
      ? const SizedBox(height: 8)
      : Divider(height: 32, color: context.colors.divider);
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
    final colors = context.colors;
    if (context.shapes.floating) {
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _open = !_open),
            icon: AnimatedRotation(
              turns: _open ? 0.25 : 0,
              duration: const Duration(milliseconds: 160),
              child: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textMuted,
              ),
            ),
            label: Text(
              _open ? l10n.showLess : widget.label,
              style: context.text.subtitle.copyWith(color: colors.textMuted),
            ),
          ),
        ),
        if (_open) ...widget.children,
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
            CompactSwitch(value: value, onChanged: onChanged),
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

/// The design's switch: 38 by 22, accent when on.
class CompactSwitch extends StatelessWidget {
  const CompactSwitch({super.key, required this.value, this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return MouseRegion(
      cursor: onChanged == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          width: 38,
          height: 22,
          decoration: BoxDecoration(
            color: value
                ? colors.accent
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
                color: colors.textHeader,
                shape: BoxShape.circle,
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
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: widget.child,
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
      child: widget.builder(_hovered),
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
              ? kPhoneTouchTarget - 6
              : widget.compact
              ? 26
              : 28,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 10 : 8),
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
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.buttonLabel.copyWith(
                    fontSize: context.text.sized(widget.compact ? 12 : 12.5),
                    fontWeight: FontWeight.w600,
                    color: foreground,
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
