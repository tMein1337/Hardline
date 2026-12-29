// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'verification_dialog.dart';

/// What the shield between the two sides says.
enum _VerifyMark { wait, ok, warn, err }

enum _VerifyKind { neutral, danger, primary, success }

/// One of the two buttons along the bottom of the card.
class _VerifyAction {
  const _VerifyAction._(
    this.label,
    this.onPressed,
    this.kind, {
    this.key,
    this.enabledBy,
  });

  factory _VerifyAction.neutral(
    String label,
    VoidCallback onPressed, {
    Key? key,
  }) => _VerifyAction._(label, onPressed, _VerifyKind.neutral, key: key);

  factory _VerifyAction.danger(
    String label,
    VoidCallback onPressed, {
    Key? key,
  }) => _VerifyAction._(label, onPressed, _VerifyKind.danger, key: key);

  /// [enabledBy] greys the button out until the field holds a whole key.
  factory _VerifyAction.primary(
    String label,
    VoidCallback onPressed, {
    Key? key,
    TextEditingController? enabledBy,
  }) => _VerifyAction._(
    label,
    onPressed,
    _VerifyKind.primary,
    key: key,
    enabledBy: enabledBy,
  );

  factory _VerifyAction.success(
    String label,
    VoidCallback onPressed, {
    Key? key,
  }) => _VerifyAction._(label, onPressed, _VerifyKind.success, key: key);

  final String label;
  final VoidCallback onPressed;
  final _VerifyKind kind;
  final Key? key;
  final TextEditingController? enabledBy;
}

/// The verification as a card in the middle of the window.
class _VerificationCard extends StatelessWidget {
  const _VerificationCard({
    required this.own,
    required this.peer,
    required this.peerLine,
    required this.mark,
    required this.step,
    required this.title,
    required this.body,
    required this.left,
    required this.right,
  });

  final bool own;
  final String peer;
  final String peerLine;
  final _VerifyMark mark;
  final int step;
  final String title;
  final Widget body;
  final _VerifyAction? left;
  final _VerifyAction? right;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;
    final text = context.text;

    return Dialog(
      key: const Key('verification_card'),
      backgroundColor: colors.cardSurface,
      shape: shapes.rounded(
        shapes.cardRadius + 8,
        BorderSide(color: colors.cardBorder),
      ),
      child: SizedBox(
        width: 520,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Sides(own: own, peer: peer, mark: mark),
              const SizedBox(height: 14),
              Text(
                title,
                key: const Key('verification_title'),
                textAlign: TextAlign.center,
                style: text.title.copyWith(
                  fontSize: text.sized(19),
                  fontWeight: FontWeight.w700,
                  color: colors.textHeader,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                peerLine.isEmpty
                    ? l10n.computer
                    : l10n.computerPeerLine(peerLine),
                textAlign: TextAlign.center,
                style: text.timestamp.copyWith(
                  fontSize: text.sized(12.5),
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 14),
              _StepPills(step: step, failed: mark == _VerifyMark.err),
              const SizedBox(height: 18),
              body,
              const SizedBox(height: 18),
              Row(
                children: [
                  if (left case final action?) _VerifyButton(action),
                  const Spacer(),
                  if (right case final action?) _VerifyButton(action),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// This computer, the shield, and the other side, joined by two lines.
class _Sides extends StatelessWidget {
  const _Sides({required this.own, required this.peer, required this.mark});

  final bool own;
  final String peer;
  final _VerifyMark mark;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shapes = context.shapes;

    Widget device(IconData icon, String tooltip) => Tooltip(
      message: tooltip,
      child: Container(
        width: 48,
        height: 48,
        decoration: ShapeDecoration(
          color: colors.textHeader.withValues(alpha: 0.08),
          shape: shapes.rounded(14),
        ),
        child: Icon(icon, size: 22, color: colors.textHeader),
      ),
    );

    final (Color fill, Color glyph, IconData icon) = switch (mark) {
      _VerifyMark.ok => (
        colors.success,
        _onFill(colors.success),
        Icons.verified_user_outlined,
      ),
      _VerifyMark.warn => (
        colors.warning,
        _onFill(colors.warning),
        Icons.gpp_maybe_outlined,
      ),
      _VerifyMark.err => (
        colors.danger,
        _onFill(colors.danger),
        Icons.gpp_bad_outlined,
      ),
      _VerifyMark.wait => (
        colors.textHeader.withValues(alpha: 0.1),
        colors.textPrimary,
        Icons.shield_outlined,
      ),
    };
    final ring = mark == _VerifyMark.wait
        ? colors.textHeader.withValues(alpha: 0.04)
        : fill.withValues(alpha: 0.18);
    final line = mark == _VerifyMark.wait
        ? colors.textHeader.withValues(alpha: 0.4)
        : fill;

    Widget join() => SizedBox(
      width: 64,
      height: 2,
      child: CustomPaint(
        painter: _LinePainter(color: line, dashed: mark == _VerifyMark.wait),
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        device(Icons.desktop_windows_outlined, l10n.session2),
        const SizedBox(width: 10),
        join(),
        const SizedBox(width: 10),
        Container(
          key: Key('verification_mark_${mark.name}'),
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fill,
            boxShadow: [BoxShadow(color: ring, spreadRadius: 6)],
          ),
          child: Icon(icon, size: 19, color: glyph),
        ),
        const SizedBox(width: 10),
        join(),
        const SizedBox(width: 10),
        if (own)
          device(Icons.laptop_outlined, peer)
        else
          Tooltip(
            message: peer,
            child: MxAvatar(name: _nameOf(peer), seed: peer, size: 48),
          ),
      ],
    );
  }

  /// `@lena:example.org` → `lena`, so the initials are the person's.
  static String _nameOf(String userId) {
    final colon = userId.indexOf(':');
    final local = userId.startsWith('@') && colon > 1
        ? userId.substring(1, colon)
        : userId;
    return local;
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = size.height
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    if (!dashed) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      return;
    }
    for (double x = 0; x < size.width; x += 11) {
      canvas.drawLine(
        Offset(x, y),
        Offset((x + 6).clamp(0, size.width), y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.color != color || old.dashed != dashed;
}

/// Readable text on a filled colour.
Color _onFill(Color fill) =>
    ThemeData.estimateBrightnessForColor(fill) == Brightness.light
    ? Colors.black
    : Colors.white;

/// Accept · Compare · Done, the current one in a pill.
class _StepPills extends StatelessWidget {
  const _StepPills({required this.step, required this.failed});

  final int step;
  final bool failed;

  static List<String> get _names => [l10n.accept, l10n.compare, l10n.done];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.text;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < _names.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Builder(
            builder: (context) {
              final past = i < step;
              final current = i == step;
              final error = failed && current;
              final dot = error
                  ? colors.danger
                  : past
                  ? colors.success
                  : current
                  ? colors.textHeader
                  : colors.textFaint;
              return Container(
                key: Key('verification_step_$i'),
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  color: current
                      ? (error
                            ? colors.danger.withValues(alpha: 0.16)
                            : colors.textHeader.withValues(alpha: 0.12))
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dot,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _names[i],
                      style: text.timestamp.copyWith(
                        fontSize: text.sized(11.5),
                        fontWeight: FontWeight.w600,
                        color: error
                            ? colors.danger
                            : current
                            ? colors.textHeader
                            : past
                            ? colors.textPrimary
                            : colors.textMuted,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _VerifyButton extends StatelessWidget {
  const _VerifyButton(this.action, {this.height = 38});

  final _VerifyAction action;
  final double height;

  @override
  Widget build(BuildContext context) {
    final field = action.enabledBy;
    if (field == null) return _build(context, enabled: true);
    return ListenableBuilder(
      listenable: field,
      builder: (context, _) => _build(
        context,
        enabled: field.text.replaceAll(RegExp(r'\s'), '').length >= 8,
      ),
    );
  }

  Widget _build(BuildContext context, {required bool enabled}) {
    final colors = context.colors;
    final text = context.text;
    final (Color fill, Color label) = switch (action.kind) {
      _VerifyKind.neutral => (
        colors.textHeader.withValues(alpha: 0.06),
        colors.textPrimary,
      ),
      _VerifyKind.danger => (
        colors.danger.withValues(alpha: 0.12),
        colors.danger,
      ),
      _VerifyKind.primary => (colors.textHeader, colors.cardSurface),
      _VerifyKind.success => (colors.success, _onFill(colors.success)),
    };
    final strong =
        action.kind == _VerifyKind.primary ||
        action.kind == _VerifyKind.success;

    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Hoverable(
        key: action.key,
        onTap: enabled ? action.onPressed : null,
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        builder: (context, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: height,
          padding: EdgeInsets.symmetric(
            horizontal: height < 38 ? 14 : (strong ? 18 : 16),
          ),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: hovered && enabled
                ? Color.lerp(fill, label, strong ? 0.08 : 0.1)
                : fill,
            shape: context.shapes.rounded(11),
          ),
          child: Text(
            action.label,
            style: text.buttonLabel.copyWith(
              fontSize: text.sized(height < 38 ? 13 : 13.5),
              fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
              color: label,
            ),
          ),
        ),
      ),
    );
  }
}

class _VerifyText extends StatelessWidget {
  const _VerifyText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.center,
    style: context.text.messageBody.copyWith(
      color: context.colors.textPrimary,
      height: 1.5,
    ),
  );
}

/// The incoming request: what to check, and the facts to check it against.
class _VerifyRequestFacts extends StatelessWidget {
  const _VerifyRequestFacts({required this.text, required this.facts});

  final String text;

  /// Label, value, and whether the value is an id (set in monospace).
  final List<(String, String, bool)> facts;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.text.subtitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _VerifyText(text),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: ShapeDecoration(
              color: colors.textHeader.withValues(alpha: 0.05),
              shape: context.shapes.rounded(12),
            ),
            child: Column(
              children: [
                for (final (label, value, mono) in facts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 110,
                          child: Text(
                            label,
                            style: style.copyWith(color: colors.textMuted),
                          ),
                        ),
                        Expanded(
                          child: SelectableText(
                            value,
                            style: style.copyWith(
                              color: colors.textPrimary,
                              fontFamily: mono ? 'Consolas' : null,
                              fontFamilyFallback: mono
                                  ? const ['Courier New', 'monospace']
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _VerifyWaiting extends StatelessWidget {
  const _VerifyWaiting(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              text,
              style: context.text.messageBody.copyWith(color: colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// The code to compare, as emoji or as numbers.
class _VerifyCompare extends StatelessWidget {
  const _VerifyCompare({
    required this.text,
    required this.emoji,
    required this.emojis,
    required this.digits,
    required this.onShow,
  });

  final String text;
  final bool emoji;
  final List<KeyVerificationEmoji> emojis;
  final List<String> digits;

  /// Null when the other side agreed to only one of the two.
  final ValueChanged<bool>? onShow;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.text;

    Widget segment(bool isEmoji, String label) {
      final on = emoji == isEmoji;
      return Hoverable(
        key: Key('verification_show_${isEmoji ? 'emoji' : 'numbers'}'),
        onTap: () => onShow!(isEmoji),
        builder: (context, hovered) => Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: on
                ? colors.textHeader.withValues(alpha: 0.14)
                : hovered
                ? colors.textHeader.withValues(alpha: 0.06)
                : null,
            shape: context.shapes.rounded(8),
          ),
          child: Text(
            label,
            style: style.buttonLabel.copyWith(
              fontSize: style.sized(12.5),
              fontWeight: FontWeight.w600,
              color: on || hovered ? colors.textHeader : colors.textMuted,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _VerifyText(text),
        if (onShow != null) ...[
          const SizedBox(height: 14),
          Center(
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: ShapeDecoration(
                color: colors.textHeader.withValues(alpha: 0.05),
                shape: context.shapes.rounded(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  segment(true, l10n.emoji),
                  segment(false, l10n.numbers),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        if (emoji)
          Row(
            children: [
              for (var i = 0; i < emojis.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
                    decoration: ShapeDecoration(
                      color: colors.textHeader.withValues(alpha: 0.04),
                      shape: context.shapes.rounded(12),
                    ),
                    child: Column(
                      children: [
                        EmojiText(
                          emojis[i].emoji,
                          symbolsToo: true,
                          style: TextStyle(fontSize: style.sized(32)),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          emojis[i].name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: style.timestamp.copyWith(
                            fontSize: style.sized(11.5),
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          )
        else ...[
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 8,
            children: [
              for (final group in digits)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: ShapeDecoration(
                    color: colors.textHeader.withValues(alpha: 0.05),
                    shape: context.shapes.rounded(12),
                  ),
                  child: SelectableText(
                    group,
                    style: TextStyle(
                      fontFamily: 'Consolas',
                      fontFamilyFallback: const ['Courier New', 'monospace'],
                      fontSize: style.sized(28),
                      fontWeight: FontWeight.w600,
                      letterSpacing: 2,
                      color: colors.textHeader,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            // A client that groups the same digits differently must not read
            // as a mismatch.
            l10n.someAppsShowThese,
            textAlign: TextAlign.center,
            style: style.timestamp.copyWith(color: colors.textMuted),
          ),
        ],
      ],
    );
  }
}

/// The recovery key, typed in place: one box per character, so the whole
/// key shows. A passphrase, for accounts that set one, goes in a plain
/// field instead.
class _VerifyRecoveryKey extends StatefulWidget {
  const _VerifyRecoveryKey({required this.controller, required this.onSubmit});

  final TextEditingController controller;
  final VoidCallback onSubmit;

  @override
  State<_VerifyRecoveryKey> createState() => _VerifyRecoveryKeyState();
}

class _VerifyRecoveryKeyState extends State<_VerifyRecoveryKey> {
  bool _passphrase = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _VerifyText(l10n.recoveryKeyLetsComputer),
        const SizedBox(height: 14),
        if (_passphrase)
          Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: ShapeDecoration(
              color: colors.inputBackground,
              shape: context.shapes.rounded(
                11,
                BorderSide(color: colors.inputBorder),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.password, size: 16, color: colors.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('verification_passphrase'),
                    controller: widget.controller,
                    autofocus: true,
                    obscureText: true,
                    onSubmitted: (_) => widget.onSubmit(),
                    style: TextStyle(
                      fontSize: context.text.sized(13.5),
                      color: colors.textHeader,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText: l10n.passphrase,
                      hintStyle: TextStyle(color: colors.textFaint),
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          RecoveryKeyField(
            key: const Key('verification_recovery_key'),
            controller: widget.controller,
            onSubmit: widget.onSubmit,
          ),
        const SizedBox(height: 10),
        Center(
          child: Hoverable(
            key: const Key('verification_key_kind'),
            onTap: () => setState(() {
              widget.controller.clear();
              _passphrase = !_passphrase;
            }),
            builder: (context, hovered) => Text(
              _passphrase
                  ? l10n.useRecoveryKeyInstead
                  : l10n.usePassphraseInstead,
              style: context.text.timestamp.copyWith(
                color: hovered ? colors.textHeader : colors.textMuted,
                decoration: hovered ? TextDecoration.underline : null,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The card's buttons, for the request card in the corner.
class VerificationButton extends StatelessWidget {
  const VerificationButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.danger = false,
    this.neutral = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback onPressed;

  /// Red and quiet; otherwise the strong primary button.
  final bool danger;

  /// Quiet and grey, like "Show" on the notice.
  final bool neutral;

  /// 32 px high, for the request card.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return _VerifyButton(
      danger
          ? _VerifyAction.danger(label, onPressed)
          : neutral
          ? _VerifyAction.neutral(label, onPressed)
          : _VerifyAction.primary(label, onPressed),
      height: compact ? 32 : 38,
    );
  }
}
