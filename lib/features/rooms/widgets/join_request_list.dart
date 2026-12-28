// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/time_format.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../common/app_tooltip.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../people/person_cards.dart';
import '../join_requests.dart';
import '../room_admin.dart';
import '../../common/emoji_text.dart';

/// Who is asking to join, each with the two answers.
///
/// On Home, which is about every room, only the first of each room shows
/// until the rest is asked for.
class JoinRequestList extends StatefulWidget {
  const JoinRequestList({super.key, required this.requests, this.spaceId});

  final List<JoinRequest> requests;

  /// The space this is the overview of: a request for it need not name it.
  final String? spaceId;

  @override
  State<JoinRequestList> createState() => _JoinRequestListState();
}

class _JoinRequestListState extends State<JoinRequestList> {
  /// The rooms whose requests all show.
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final byRoom = <String, List<JoinRequest>>{};
    for (final request in widget.requests) {
      byRoom.putIfAbsent(request.roomId, () => []).add(request);
    }
    final all = widget.spaceId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: roomId, value: requests) in byRoom.entries)
          if (all || _open.contains(roomId))
            for (final request in requests) _row(request)
          else ...[
            _row(requests.first),
            if (requests.length > 1)
              Hoverable(
                key: Key('join_requests_more_$roomId'),
                focusable: true,
                onTap: () => setState(() => _open.add(roomId)),
                builder: (context, hovered) => Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  child: EmojiText(
                    l10n.moreInRoom(
                      requests.length - 1,
                      requests.first.roomName,
                    ),
                    style: context.text.timestamp.copyWith(
                      color: hovered
                          ? context.colors.textHeader
                          : context.colors.textMuted,
                    ),
                  ),
                ),
              ),
          ],
      ],
    );
  }

  Widget _row(JoinRequest request) => _JoinRequestRow(
    key: ValueKey((request.roomId, request.knock.userId)),
    request: request,
    namesRoom: request.roomId != widget.spaceId,
  );
}

class _JoinRequestRow extends ConsumerStatefulWidget {
  const _JoinRequestRow({
    super.key,
    required this.request,
    required this.namesRoom,
  });

  final JoinRequest request;
  final bool namesRoom;

  @override
  ConsumerState<_JoinRequestRow> createState() => _JoinRequestRowState();
}

class _JoinRequestRowState extends ConsumerState<_JoinRequestRow> {
  bool _busy = false;
  String? _error;

  @override
  void didUpdateWidget(_JoinRequestRow old) {
    super.didUpdateWidget(old);
    // Answered, and asking again before the row was gone.
    if (widget.request.knock.askedAt != old.request.knock.askedAt) {
      _busy = false;
      _error = null;
    }
  }

  Future<void> _answer({required bool letIn}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final admin = ref.read(roomAdminProvider);
    final JoinRequest(:roomId, :knock) = widget.request;
    try {
      await (letIn
          ? admin.admit(roomId, knock.userId)
          : admin.kick(roomId, knock.userId));
      // The sync that brings the answer back takes this row away.
    } catch (error) {
      if (!mounted) return;
      final text = error.toString();
      setState(() {
        _busy = false;
        _error = text.contains('M_FORBIDDEN')
            ? l10n.homeserverRefusedMayNot
            : text;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final knock = widget.request.knock;
    final person = PersonRef(
      userId: knock.userId,
      displayName: knock.name,
      avatarMxc: knock.avatarMxc,
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Anybody can call themselves anything; the id is who it is. It shows
        // in the row as well, but may be cut short there.
        AppTooltip(
          message: knock.userId,
          child: Text.rich(
            _title(context),
            maxLines: widget.namesRoom ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Text.rich(
          TextSpan(
            children: [
              // On Home the title names the room, so the id goes here, before
              // what the person wrote: nothing they write can push it out.
              if (widget.namesRoom)
                TextSpan(
                  text: '${knock.userId}  ',
                  style: TextStyle(color: colors.textMuted),
                ),
              ...emojiSpans(switch (knock.reason) {
                final reason? => l10n.quotedText(reason),
                null => l10n.askedWhen(formatRelativeTime(knock.askedAt)),
              }),
            ],
          ),
          style: context.text.timestamp.copyWith(color: colors.textPrimary),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (_error case final error?)
          Text(
            error,
            style: context.text.timestamp.copyWith(color: colors.danger),
          ),
      ],
    );
    final buttons = JoinRequestButtons(
      userId: knock.userId,
      onLetIn: _busy ? null : () => _answer(letIn: true),
      onDecline: _busy ? null : () => _answer(letIn: false),
      canDecline: widget.request.canDecline,
      strong: true,
    );

    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 440;
        return Hoverable(
          key: Key('join_request_${knock.userId}'),
          onTap: () => showProfileCard(context, person),
          onSecondaryTap: () => showPersonMenu(context, person),
          builder: (context, hovered) => Container(
            margin: const EdgeInsets.symmetric(horizontal: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: ShapeDecoration(
              color: hovered ? colors.listItemHover : null,
              shape: context.shapes.row(),
            ),
            child: Row(
              crossAxisAlignment: narrow
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                MxAvatar(
                  name: knock.name,
                  seed: knock.userId,
                  mxcUri: knock.avatarMxc,
                  size: 36,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: narrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [text, buttons],
                        )
                      : text,
                ),
                if (!narrow) ...[const SizedBox(width: 12), buttons],
              ],
            ),
          ),
        );
      },
    );
  }

  /// The name stands out from what is said about them.
  TextSpan _title(BuildContext context) {
    final JoinRequest(:knock, :roomName) = widget.request;
    final colors = context.colors;
    final name = emojiSpans(
      knock.name,
      style: context.text.username.copyWith(color: colors.textHeader),
    );
    if (!widget.namesRoom) {
      return TextSpan(
        children: [
          ...name,
          TextSpan(
            text: '  ${knock.userId}',
            style: context.text.timestamp.copyWith(color: colors.textMuted),
          ),
        ],
      );
    }
    const marker = '\u0000';
    final parts = l10n.wantsJoinRoom(marker, roomName).split(marker);
    return TextSpan(
      style: context.text.username.copyWith(
        fontWeight: FontWeight.w400,
        color: colors.textPrimary,
      ),
      children: [
        ...emojiSpans(parts.first),
        ...name,
        ...emojiSpans(parts.skip(1).join()),
      ],
    );
  }
}

/// "Decline" and "Let in", for a request to join.
class JoinRequestButtons extends StatefulWidget {
  const JoinRequestButtons({
    super.key,
    required this.userId,
    required this.onLetIn,
    required this.onDecline,
    this.canLetIn = true,
    this.canDecline = true,
    this.strong = false,
  });

  final String userId;

  /// Null while one is under way.
  final VoidCallback? onLetIn;
  final VoidCallback? onDecline;
  final bool canLetIn;
  final bool canDecline;

  /// Whether "Let in" is in the accent, as the one thing to do in a card.
  final bool strong;

  /// How long the buttons have to be still before they take a click.
  @visibleForTesting
  static Duration pause = const Duration(milliseconds: 400);

  @override
  State<JoinRequestButtons> createState() => _JoinRequestButtonsState();
}

class _JoinRequestButtonsState extends State<JoinRequestButtons> {
  /// Where these were in the last frame, and for how long.
  Offset? _place;
  final _still = Stopwatch();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_watchPlace);
  }

  void _watchPlace(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      final place = box.localToGlobal(Offset.zero);
      if (place != _place) {
        _place = place;
        _still
          ..reset()
          ..start();
      }
    }
    WidgetsBinding.instance.addPostFrameCallback(_watchPlace);
  }

  /// A click just after the buttons got here was meant for what was here
  /// before, and one is enough to let somebody in.
  VoidCallback? _guarded(VoidCallback? action) => action == null
      ? null
      : () {
          if (_still.elapsed >= JoinRequestButtons.pause) action();
        };

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    ButtonStyle style(Color background, Color foreground) =>
        FilledButton.styleFrom(
          minimumSize: const Size(0, 30),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          backgroundColor: background,
          foregroundColor: foreground,
          textStyle: context.text.username.copyWith(
            fontSize: context.text.sized(12.5),
            fontWeight: FontWeight.w600,
          ),
        );
    // A disabled button lets a second click through to the row behind it.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (widget.canDecline)
            FilledButton(
              key: Key('join_request_decline_${widget.userId}'),
              onPressed: _guarded(widget.onDecline),
              style: style(
                colors.textHeader.withValues(alpha: 0.08),
                colors.textPrimary,
              ),
              child: Text(l10n.decline),
            ),
          if (widget.canLetIn)
            FilledButton(
              key: Key('join_request_admit_${widget.userId}'),
              onPressed: _guarded(widget.onLetIn),
              style: widget.strong
                  ? style(colors.accent, colors.textOnAccent)
                  : style(
                      colors.textHeader.withValues(alpha: 0.2),
                      colors.textHeader,
                    ),
              child: Text(l10n.let),
            ),
        ],
      ),
    );
  }
}

/// The mark on the picture of a space somebody is asking to join.
///
/// Light, and in the lower corner: the red number of unread messages has the
/// upper one.
class JoinRequestMark extends ConsumerWidget {
  const JoinRequestMark({
    super.key,
    required this.spaceId,
    required this.surface,
  });

  final String spaceId;

  /// What is behind the picture, for the ring that sets the mark apart.
  final Color surface;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(spaceRequestCountProvider(spaceId)) == 0) {
      return const SizedBox.shrink();
    }
    final colors = context.colors;
    return Container(
      key: Key('join_request_mark_$spaceId'),
      width: 21,
      height: 21,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.textHeader,
        border: Border.all(color: surface, width: 2),
      ),
      child: Icon(Icons.person_add_alt_1, size: 11, color: surface),
    );
  }
}

/// The same for a row of the room list; a click goes to the requests.
class JoinRequestIcon extends ConsumerWidget {
  const JoinRequestIcon({super.key, required this.roomId, required this.onTap});

  final String roomId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(joinRequestCountProvider(roomId));
    if (count == 0) return const SizedBox.shrink();
    return Hoverable(
      key: Key('join_request_icon_$roomId'),
      onTap: onTap,
      builder: (context, hovered) => AppTooltip(
        message: l10n.requestsToJoinCount(count),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 2, 4),
          child: Icon(
            Icons.person_add_alt_1,
            size: 15,
            color: context.colors.textHeader,
          ),
        ),
      ),
    );
  }
}
