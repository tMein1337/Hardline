// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/matrix/plain_sends.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../l10n/l10n.dart';
import '../../../theme/theme_context.dart';
import '../../activity/widgets/user_context_menu.dart';
import '../../chat/attachments/attachment_picker_source.dart';
import '../../common/notice.dart';
import '../../common/hoverable.dart';
import '../../common/mx_avatar.dart';
import '../../phone/phone_layout.dart';
import '../../settings/settings_screen.dart' show FloatingSettingsTheme;
import '../../settings/widgets/settings_dialog.dart';
import '../../shell/selection_providers.dart';
import '../../spaces/space_summary.dart';
import '../../spaces/widgets/invite_people_dialog.dart';
import '../../notifications/push_routes.dart';
import '../join_requests.dart';
import '../room_admin.dart';
import '../room_upgrade.dart';
import 'room_access_section.dart';
import 'room_general_section.dart';
import 'room_members_section.dart';
import 'room_permissions_section.dart';
import 'room_personal_section.dart';
import '../../common/emoji_text.dart';

/// The pages of the dialog.
enum RoomManageSection {
  general,

  /// Yours alone, and only a chat has it: a space has no messages to notify
  /// about and no place in the list.
  personal,
  access,
  members,
  permissions;

  const RoomManageSection();

  String get label => switch (this) {
    RoomManageSection.general => l10n.general,
    RoomManageSection.personal => l10n.onlyForYou,
    RoomManageSection.access => l10n.whoCanJoin,
    RoomManageSection.members => l10n.members,
    RoomManageSection.permissions => l10n.permissions,
  };
}

/// Runs one change against the homeserver and reports how it went.
///
/// What every page of the dialog is handed instead of a way to set state on
/// it. [done] is what to say when it worked; null says nothing, for a change
/// whose result is already on screen.
typedef RunChange =
    Future<bool> Function(Future<void> Function() change, {String? done});

/// Picks an image for a room's picture. Null when the user cancels.
///
/// A provider so a test can answer without a file dialog, which a test has
/// no way to click.
final roomAvatarPickerProvider = Provider<Future<String?> Function()>(
  (ref) => pickImagePath,
);

/// What right-clicking a room in the list, or a space on the rail, opens.
///
/// One dialog for both because a space *is* a room — the differences are which
/// sections apply, not what the thing is. Two dialogs would have meant two
/// copies of a destructive routine drifting apart.
///
/// Everything here is gated on what the homeserver would actually accept, so
/// somebody with no power sees their way out and nothing else. A control that
/// fails on the click reads as the app being broken rather than as a
/// permission they do not have.
///
/// A direct chat is the one shape that gets a different answer rather than a
/// smaller one: it is really a person, so it offers the person.
class RoomManageDialog extends ConsumerStatefulWidget {
  const RoomManageDialog({
    super.key,
    required this.roomId,
    this.initialSection,
  });

  final String roomId;

  /// The page to open on. Without one that is the first, or on a phone the
  /// list of them.
  final RoomManageSection? initialSection;

  static Future<void> show(
    BuildContext context,
    String roomId, {
    RoomManageSection? section,
  }) async {
    final providers = ProviderScope.containerOf(context, listen: false);
    // Much of it would read as not set.
    if (!knowsRooms(providers.read(clientProvider))) {
      Notices.maybeOf(context)?.failed(l10n.syncNotReady);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => RoomManageDialog(roomId: roomId, initialSection: section),
    );
  }

  @override
  ConsumerState<RoomManageDialog> createState() => _RoomManageDialogState();
}

class _RoomManageDialogState extends ConsumerState<RoomManageDialog> {
  final _name = _FollowedField();
  final _topic = _FollowedField();

  late RoomManageSection? _section = widget.initialSection;

  /// Seeded once. Re-seeding on every rebuild would fight the cursor, since
  /// the info provider recomputes on every sync tick.
  bool _seeded = false;

  bool _busy = false;

  /// Whether what is going on reports for itself, also without this dialog.
  bool _reportsItself = false;

  /// Whether the dialog has to stay until the change under way is through.
  bool get _locked => _busy && !_reportsItself;

  /// Whether a chat was opened under this page, which goes as soon as nothing
  /// would be lost with it.
  bool _makeWay = false;

  /// Whether it was said why the page is still here.
  bool _toldWhy = false;

  String? _error;
  String? _saved;

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    super.dispose();
  }

  /// Makes one change, with the dialog locked while it is in flight.
  ///
  /// The one place a request is made from this dialog and its pages, so there
  /// is one place that decides what "busy" disables and how a refusal reads.
  Future<bool> _run(Future<void> Function() change, {String? done}) async {
    // Asked by a menu, too, that was left open when the page made way.
    if (!mounted || _busy) return false;
    setState(() {
      _busy = true;
      _error = null;
      _saved = null;
    });
    try {
      await change();
      if (mounted) {
        setState(() => _saved = done);
        _giveWay();
      }
      return true;
    } catch (error) {
      _failed(error);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Says why a change did not go through, in the chat that was opened
  /// meanwhile if there is one.
  void _failed(Object error, [String Function(Object)? describe]) {
    if (!mounted) return;
    final message = (describe ?? _describe)(error);
    if (_makeWay && !_edited) {
      Notices.maybeOf(context)?.failed(message);
      return _closeSelf();
    }
    setState(() {
      _busy = false;
      _saved = null;
      _error = message;
    });
    _giveWay();
  }

  /// Uncovers the chat that was opened under this page, unless that would
  /// throw away what is typed and not saved: then it turns to the page where
  /// that can be saved or discarded, and goes after that.
  void _giveWay() {
    if (!_makeWay) return;
    if (!_edited) return _closeSelf();
    if (_toldWhy) return;
    setState(() {
      _toldWhy = true;
      _section = RoomManageSection.general;
      _saved = l10n.chatOpenBehind;
    });
  }

  Future<void> _save(RoomAdminInfo info) async {
    final name = _name.text;
    // Another client may have set a name of nothing but spaces, which is no
    // reason to refuse a new topic.
    if (name.isEmpty && _name.edited && !info.canBeNameless) {
      setState(() => _error = l10n.needsAName(_kind(info)));
      return;
    }

    // Decided before anything is sent: sync may move the saved values on
    // while the first request is on its way.
    final topic = _topic.text;
    final renamed = _name.edited;
    final described = _topic.edited;
    await _run(() async {
      final admin = ref.read(roomAdminProvider);
      // Only what changed. Each is a state event and a round trip, and
      // rewriting a topic nobody touched would put a pointless entry in
      // everybody's timeline. Each is remembered once it is through, so that
      // a refusal of the second does not forget the first.
      if (renamed) {
        await _name.send(
          () => admin.rename(widget.roomId, name),
          ask: () => admin.nameOnServer(widget.roomId),
        );
      }
      if (described) {
        await _topic.send(
          () => admin.setTopic(widget.roomId, topic),
          ask: () => admin.topicOnServer(widget.roomId),
        );
      }
    });
  }

  bool get _edited => _name.edited || _topic.edited;

  /// Keeps up with a change made elsewhere.
  void _follow(RoomAdminInfo? before, RoomAdminInfo? now) {
    if (!_seeded || before == null || now == null) return;
    final named =
        before.fullName != now.fullName ||
        !identical(before.nameEvent, now.nameEvent);
    final described =
        before.topic != now.topic ||
        !identical(before.topicEvent, now.topicEvent);
    if (!named && !described) return;
    setState(() {
      if (named) _name.follow(now.fullName);
      if (described) _topic.follow(now.topic);
    });
  }

  Future<void> _changePicture() async {
    if (!mounted) return;
    final path = await ref.read(roomAvatarPickerProvider)();
    if (path == null || !mounted) return;
    await _run(
      () => ref.read(roomAdminProvider).setAvatarFromPath(widget.roomId, path),
      done: l10n.pictureChanged,
    );
  }

  static String _kind(RoomAdminInfo info) => info.isSpace ? 'space' : 'chat';

  Future<void> _leave(RoomAdminInfo info) async {
    final confirmed = await _confirm(
      title: info.isDirect ? l10n.leaveChat : l10n.leaveNameQuestion(info.name),
      body: info.isDirect
          ? l10n.conversationStaysThemThey
          : info.alias.isEmpty
          ? l10n.leaveBodyInviteOnly
          : l10n.leaveBodyWithAddress,
      action: l10n.leave,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(roomAdminProvider).leave(widget.roomId);
      if (!mounted) return;
      _closeAndGoHome();
    } catch (error) {
      _failed(error, describeLeaveFailure);
    }
  }

  /// Runs [flow], which reports for itself, and closes when it went through.
  /// What went wrong is said here for as long as the dialog is open, since it
  /// covers the app's notices.
  ///
  /// From here rather than from the page, which may be turned meanwhile.
  Future<void> _closeAfter(
    Future<bool> Function(void Function(String) onProblem) flow,
  ) async {
    final notices = Notices.maybeOf(context);
    setState(() {
      _busy = _reportsItself = true;
      _error = null;
      _saved = null;
    });
    final done = await flow((problem) {
      if (!mounted) return notices?.failed(problem);
      setState(() => _error = problem);
    });
    if (!mounted) return;
    setState(() => _busy = _reportsItself = false);
    if (done) _closeSelf();
  }

  Future<bool> _followUpgrade(void Function(String) onProblem) async {
    final room = ref.read(clientProvider).getRoomById(widget.roomId);
    if (room == null) return false;
    return followTombstone(context, room, onProblem: onProblem);
  }

  /// On the page over the whole window, which a small dialog is not.
  final _pageKey = GlobalKey();

  Future<void> _delete(RoomAdminInfo info) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteConfirmation(info: info),
    );
    if (confirmed != true || !mounted) return;

    final notices = Notices.maybeOf(context);
    final providers = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = _reportsItself = true;
      _error = null;
    });

    try {
      final problems = await providers
          .read(roomAdminProvider)
          .dismantle(
            widget.roomId,
            onStep: (step) {
              if (mounted) setState(() => _saved = '${step.label}…');
            },
          );
      if (mounted) {
        _closeAndGoHome();
      } else if (providers.read(selectedSpaceIdProvider) == widget.roomId) {
        providers.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
      }
      if (problems.isEmpty) return;

      // Gone from this account either way — the leave at the end succeeded or
      // the whole thing threw. What is left to say is which parts the server
      // refused, and that is worth showing rather than swallowing.
      notices?.failed(
        l10n.removedButPartsFailed(
          _kind(info),
          problems.length,
          problems.first,
        ),
      );
    } catch (error) {
      if (!mounted) return notices?.failed(_describe(error));
      _reportsItself = false;
      _failed(error);
    }
  }

  /// Closes this dialog with the menus and questions opened over it, and
  /// nothing when it is on its way out already.
  void _closeSelf() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    Navigator.of(context)
      ..popUntil((above) => above == route)
      ..pop();
  }

  void _closeAndGoHome() {
    _closeSelf();
    // The rail entry is about to disappear; leaving it selected would show an
    // empty column with nothing to explain it.
    ref.read(selectedSpaceIdProvider.notifier).select(kHomeSpaceId);
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) => confirmRoomChange(context, title: title, body: body, action: action);

  Future<void> _invite(RoomAdminInfo info) => InvitePeopleDialog.show(
    context,
    roomId: widget.roomId,
    roomName: info.name,
    isSpace: info.isSpace,
  );

  void _open(RoomManageSection? section) => setState(() {
    _section = section;
    // What one page said about its last change is not about the page being
    // turned to.
    _error = null;
    _saved = null;
  });

  String _describe(Object error) {
    final text = error.toString();
    if (text.contains('M_FORBIDDEN')) {
      return l10n.homeserverRefusedMayNot;
    }
    return text;
  }

  // Not while something is under way: how it went would be lost.
  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_locked, child: _content(context));

  Widget _content(BuildContext context) {
    // What the state says is only known once all of it is loaded. A load that
    // fails still shows what there is.
    ref.listen(roomStateLoadProvider(widget.roomId), (_, load) {
      if (load.isLoading) return;
      ref.invalidate(roomAdminInfoProvider(widget.roomId));
      // Said, because a rule or topic that could not be read looks like one
      // that is not set.
      if (load.error case final error?) {
        setState(() => _error = l10n.couldNotLoadError(error));
      }
    });
    ref.listen<RoomAdminInfo?>(roomAdminInfoProvider(widget.roomId), _follow);
    // Over the whole window it would hide the chat somebody just went to, from
    // a member's profile say. A flow that opens a room itself closes it too.
    ref.listen(roomsOpenedProvider, (_, _) {
      if (_pageKey.currentContext == null) return;
      _makeWay = true;
      _toldWhy = false;
      if (!_locked) _giveWay();
    });
    final loading = ref.watch(roomStateLoadProvider(widget.roomId)).isLoading;
    final info = ref.watch(roomAdminInfoProvider(widget.roomId));

    if (info == null) {
      return SettingsDialog(
        title: l10n.roomNoLongerHere,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
        children: const [],
      );
    }

    if (!_seeded && !loading) {
      _seeded = true;
      _name.seed(info.fullName);
      _topic.seed(info.topic);
    }

    // A direct chat has two people in it and nothing to configure: no member
    // list worth the name, and permissions between two people who both hold
    // all of them.
    if (info.isDirect) {
      return UnsavedInput(unsaved: () => _busy, child: _direct(context, info));
    }

    final sections = [
      for (final section in RoomManageSection.values)
        if (section != RoomManageSection.personal || !info.isSpace) section,
    ];
    // Where the list of pages and a page do not fit side by side, they take
    // turns.
    if (isPhoneLayout(context) || MediaQuery.sizeOf(context).width < 640) {
      return _paged(context, info, sections, loading);
    }

    final section = sections.contains(_section)
        ? _section!
        : RoomManageSection.general;
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: FloatingSettingsTheme(
        child: SizedBox(
          width: 760,
          height: 620,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Nav(
                roomId: widget.roomId,
                info: info,
                sections: sections,
                selected: section,
                onSelected: _open,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 20, 20, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              section.label,
                              key: const Key('room_manage_title'),
                              style: context.text.title.copyWith(
                                fontSize: context.text.sized(20),
                                fontWeight: FontWeight.w700,
                                color: context.colors.textHeader,
                              ),
                            ),
                          ),
                          _CloseButton(
                            onTap: _locked
                                ? null
                                : () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: _page(context, info, section, loading, side: 26),
                    ),
                    ..._footer(context, info, section, side: 26),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One page's content, scrolling inside the height it is given.
  Widget _page(
    BuildContext context,
    RoomAdminInfo info,
    RoomManageSection section,
    bool loading, {
    required double side,
    bool withLeave = true,
  }) {
    // Drawn a moment later rather than with "not set" everywhere.
    if (loading) return const SizedBox.shrink();
    final padding = EdgeInsets.fromLTRB(side, 4, side, 24);
    if (section == RoomManageSection.members) {
      return RoomMembersSection(
        roomId: widget.roomId,
        isSpace: info.isSpace,
        busy: _busy,
        run: _run,
        side: side,
        onInvite: info.canInvite ? () => _invite(info) : null,
      );
    }
    return SingleChildScrollView(
      // Each page starts at its top.
      key: ValueKey(section),
      padding: padding,
      child: switch (section) {
        RoomManageSection.personal => RoomPersonalSection(
          roomId: widget.roomId,
          busy: _busy,
          run: _run,
        ),
        RoomManageSection.access => RoomAccessSection(
          roomId: widget.roomId,
          info: info,
          busy: _busy,
          run: _run,
        ),
        RoomManageSection.permissions => RoomPermissionsSection(
          roomId: widget.roomId,
          info: info,
          busy: _busy,
          run: _run,
        ),
        _ => RoomGeneralSection(
          roomId: widget.roomId,
          info: info,
          busy: _busy,
          run: _run,
          name: _name.controller,
          topic: _topic.controller,
          onEdited: () => setState(() => _error = null),
          onPickPicture: _changePicture,
          onUpgrade: () => _closeAfter(
            (onProblem) =>
                upgradeRoomFlow(context, widget.roomId, onProblem: onProblem),
          ),
          onFollowUpgrade: () => _closeAfter(_followUpgrade),
          onLeave: withLeave ? () => _leave(info) : null,
          onDelete: withLeave ? () => _delete(info) : null,
        ),
      },
    );
  }

  /// How the last change went, and the bar that saves name and topic.
  List<Widget> _footer(
    BuildContext context,
    RoomAdminInfo info,
    RoomManageSection? section, {
    required double side,
  }) => [
    // Not only around the fields, which go with their page.
    UnsavedInput(
      unsaved: () => _busy || _edited,
      child: const SizedBox.shrink(),
    ),
    if (_status(context) case final status?)
      Padding(padding: EdgeInsets.fromLTRB(side, 8, side, 12), child: status),
    if (section == RoomManageSection.general &&
        info.canDescribe &&
        _seeded &&
        _edited)
      _SaveBar(
        busy: _busy,
        onDiscard: () {
          setState(() {
            _error = null;
            _name.discard();
            _topic.discard();
          });
          _giveWay();
        },
        onSave: () => _save(info),
      ),
  ];

  Widget? _status(BuildContext context) {
    final failed = _error != null;
    final message = _error ?? _saved;
    if (message == null) return null;
    final color = failed ? context.colors.danger : context.colors.textMuted;
    return Row(
      spacing: 8,
      children: [
        Icon(
          failed ? Icons.error_outline : Icons.check,
          size: 15,
          color: color,
        ),
        Expanded(
          child: Text(
            message,
            key: Key(failed ? 'room_manage_error' : 'room_manage_saved'),
            style: settingsNoteStyle(
              context,
            ).copyWith(fontSize: context.text.sized(13), color: color),
          ),
        ),
      ],
    );
  }

  /// A person before it is a room: what is yours about the chat, and the way
  /// to the person.
  Widget _direct(BuildContext context, RoomAdminInfo info) => SettingsDialog(
    width: 400,
    status: _status(context),
    header: Row(
      spacing: 12,
      children: [
        MxAvatar(
          name: info.name,
          seed: info.directUserId ?? widget.roomId,
          mxcUri: info.avatarMxc,
          size: 40,
        ),
        Expanded(
          child: EmojiText(
            info.name,
            style: context.text.title.copyWith(
              fontSize: context.text.sized(18),
              fontWeight: FontWeight.w700,
              color: context.colors.textHeader,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
    trailing: info.directUserId == null
        ? null
        : TextButton(
            onPressed: () {
              // This dialog is gone by the time something is picked there.
              final host = Navigator.of(context, rootNavigator: true).context;
              Navigator.of(context).pop();
              UserContextMenu.show(
                host,
                userId: info.directUserId!,
                displayName: info.name,
                avatarMxc: info.avatarMxc,
              );
            },
            child: Text(l10n.profile),
          ),
    children: [
      RoomPersonalSection(roomId: widget.roomId, busy: _busy, run: _run),
      if (info.parents.isNotEmpty || info.claimedParents.isNotEmpty)
        RoomParentRows(
          roomId: widget.roomId,
          info: info,
          busy: _busy,
          run: _run,
        ),
      if (info.canInvite)
        SettingsActionRow(
          title: l10n.invitePeople,
          trailing: TextButton(
            key: const Key('room_manage_invite'),
            onPressed: _busy ? null : () => _invite(info),
            child: Text(l10n.inviteEllipsis),
          ),
        ),
      SettingsSection(
        title: l10n.leave,
        children: [
          SettingsActionRow(
            title: l10n.leaveKind('chat'),
            trailing: DangerTextButton(
              key: const Key('room_manage_leave'),
              label: l10n.leaveEllipsis,
              onPressed: _busy ? null : () => _leave(info),
            ),
          ),
        ],
      ),
    ],
  );

  /// The list of pages, or the one opened from it, over the whole window.
  Widget _paged(
    BuildContext context,
    RoomAdminInfo info,
    List<RoomManageSection> sections,
    bool loading,
  ) {
    final kind = _kind(info);
    final section = sections.contains(_section) ? _section : null;
    return PopScope(
      canPop: section == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _open(null);
      },
      child: Dialog.fullscreen(
        backgroundColor: context.colors.floatingSurface,
        child: Scaffold(
          key: _pageKey,
          backgroundColor: Colors.transparent,
          body: FloatingSettingsTheme(
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
                    child: Row(
                      spacing: 4,
                      children: [
                        SizedBox.square(
                          dimension: kPhoneTouchTarget,
                          child: IconButton(
                            key: const Key('room_manage_back'),
                            tooltip: l10n.back,
                            icon: Icon(
                              Icons.arrow_back_ios_new,
                              size: 18,
                              color: context.colors.textHeader,
                            ),
                            onPressed: section != null
                                ? () => _open(null)
                                : _locked
                                ? null
                                : () => Navigator.of(context).pop(),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            section?.label ?? l10n.kindSettings(kind),
                            key: const Key('room_manage_title'),
                            style: context.text.title.copyWith(
                              fontSize: context.text.sized(17),
                              fontWeight: FontWeight.w700,
                              color: context.colors.textHeader,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: section == null
                        ? _Overview(
                            roomId: widget.roomId,
                            info: info,
                            loaded: ref
                                .watch(roomStateLoadProvider(widget.roomId))
                                .hasValue,
                            sections: sections,
                            onSelected: _open,
                            onLeave: _busy ? null : () => _leave(info),
                            onDelete: _busy ? null : () => _delete(info),
                          )
                        : _page(
                            context,
                            info,
                            section,
                            loading,
                            side: 16,
                            withLeave: false,
                          ),
                  ),
                  ..._footer(context, info, section, side: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A text field that shows what the room says, until somebody types in it.
class _FollowedField {
  final controller = TextEditingController();

  /// What the room last said, or was last told.
  String _saved = '';

  /// The field as it was when it was last sent. As long as it has not been
  /// typed in since, whatever the room says next may take its place.
  String? _sent;

  /// Until the answer is there, the field may hold the only copy of what is
  /// being sent.
  bool _sending = false;

  /// How often the room has said something since the dialog opened.
  int _heard = 0;

  // Trimmed on both sides: a topic from another client may end in a newline.
  String get text => controller.text.trim();
  bool get edited => text != _saved.trim();

  void seed(String value) => controller.text = _saved = value;

  void discard() => _show(_saved);

  void follow(String value) {
    _heard++;
    // Not trimmed here: a space just typed is the start of the next word.
    final untouched = controller.text == _saved || controller.text == _sent;
    _saved = value;
    if (_sending) return;
    if (untouched) _show(value);
    _sent = null;
  }

  /// Sends the field with [request]. [ask] is what the server has afterwards,
  /// needed when the room said something meanwhile: that may be from before
  /// this change or from after it. Null when that says nothing.
  Future<void> send(
    Future<void> Function() request, {
    required Future<String?> Function() ask,
  }) async {
    final value = text;
    final sent = controller.text;
    var heard = _heard;
    var current = value;
    _sending = true;
    try {
      await request();
      while (heard != _heard) {
        heard = _heard;
        try {
          current = await ask() ?? _saved;
        } catch (_) {
          // It was saved all the same, and this is the last that is known.
          current = _saved;
        }
      }
    } finally {
      _sending = false;
    }
    if (current != value && controller.text == sent) _show(current);
    _saved = current;
    _sent = current == value ? sent : null;
  }

  /// Leaves the caret alone when there is nothing new.
  void _show(String value) {
    if (controller.text == value) return;
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void dispose() => controller.dispose();
}

/// The card on the left: whose settings these are, and the pages.
class _Nav extends StatelessWidget {
  const _Nav({
    required this.roomId,
    required this.info,
    required this.sections,
    required this.selected,
    required this.onSelected,
  });

  final String roomId;
  final RoomAdminInfo info;
  final List<RoomManageSection> sections;
  final RoomManageSection selected;
  final ValueChanged<RoomManageSection> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: 204,
      margin: const EdgeInsets.fromLTRB(10, 10, 0, 10),
      padding: const EdgeInsets.all(10),
      decoration: ShapeDecoration(
        color: colors.textHeader.withValues(alpha: 0.035),
        shape: context.shapes.rounded(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
            child: Row(
              spacing: 10,
              children: [
                MxAvatar(
                  name: info.name,
                  seed: roomId,
                  mxcUri: info.avatarMxc,
                  size: 36,
                  borderRadius: BorderRadius.circular(11),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmojiText(
                        info.name,
                        style: context.text.title.copyWith(
                          fontSize: context.text.sized(15),
                          fontWeight: FontWeight.w700,
                          color: colors.textHeader,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Row(
                        spacing: 5,
                        children: [
                          Flexible(
                            child: Text(
                              l10n.memberCount(info.memberCount),
                              style: settingsNoteStyle(context),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (info.isEncrypted)
                            Icon(
                              Icons.lock_outline,
                              size: 12,
                              color: colors.textMuted,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  for (final section in sections)
                    Semantics(
                      button: true,
                      selected: section == selected,
                      child: Hoverable(
                        key: Key('room_manage_nav_${section.name}'),
                        focusable: true,
                        onTap: () => onSelected(section),
                        builder: (context, hovered) => AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          height: 34,
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: ShapeDecoration(
                            color: colors.textHeader.withValues(
                              alpha: section == selected
                                  ? 0.1
                                  : hovered
                                  ? 0.06
                                  : 0,
                            ),
                            shape: context.shapes.row(),
                          ),
                          child: Row(
                            spacing: 6,
                            children: [
                              Expanded(
                                child: Text(
                                  section.label,
                                  style: context.text.messageBody.copyWith(
                                    fontWeight: section == selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: section == selected || hovered
                                        ? colors.textHeader
                                        : colors.textPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (section == RoomManageSection.members)
                                _RequestCount(roomId: roomId),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How many are asking to join, beside "Members".
class _RequestCount extends ConsumerWidget {
  const _RequestCount({required this.roomId});

  final String roomId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(joinRequestCountProvider(roomId));
    if (count == 0) return const SizedBox.shrink();
    final colors = context.colors;
    return Container(
      key: const Key('room_manage_requests'),
      constraints: const BoxConstraints(minWidth: 20),
      height: 20,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: ShapeDecoration(
        color: colors.textHeader,
        shape: const StadiumBorder(),
      ),
      child: Text(
        '$count',
        style: context.text.badge.copyWith(color: colors.floatingSurface),
      ),
    );
  }
}

/// A phone's first page: whose settings these are, the pages, the ways out.
class _Overview extends StatelessWidget {
  const _Overview({
    required this.roomId,
    required this.info,
    required this.loaded,
    required this.sections,
    required this.onSelected,
    required this.onLeave,
    required this.onDelete,
  });

  final String roomId;
  final RoomAdminInfo info;

  /// Whether the room's state has been read, and not only what a list needs.
  final bool loaded;
  final List<RoomManageSection> sections;
  final ValueChanged<RoomManageSection> onSelected;
  final VoidCallback? onLeave;
  final VoidCallback? onDelete;

  String? _value(RoomManageSection section) => switch (section) {
    RoomManageSection.access => switch (shownAccess(info, loaded: loaded)) {
      RoomAccess.inviteOnly => l10n.invitedShort,
      RoomAccess.askToJoin => l10n.onRequest,
      final access => access?.label,
    },
    RoomManageSection.members => '${info.memberCount}',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final kind = info.isSpace ? 'space' : 'chat';
    final counts = [
      l10n.memberCount(info.memberCount),
      if (info.isSpace) l10n.roomCount(info.childCount),
    ].join(' · ');

    Widget group(List<Widget> rows) => ClipPath(
      clipper: ShapeBorderClipper(shape: context.shapes.rounded(16)),
      child: ColoredBox(
        color: colors.textHeader.withValues(alpha: 0.05),
        child: Column(children: rows),
      ),
    );
    Widget row(
      String label, {
      Key? key,
      String? value,
      Widget? mark,
      bool danger = false,
      VoidCallback? onTap,
    }) => Semantics(
      button: true,
      child: Hoverable(
        key: key,
        focusable: true,
        onTap: onTap,
        builder: (context, hovered) => Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          color: colors.textHeader.withValues(alpha: hovered ? 0.06 : 0),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: context.text.messageBody.copyWith(
                    color: danger ? colors.danger : colors.textHeader,
                  ),
                ),
              ),
              ?mark,
              if (value != null) SettingsValue(value),
              if (!danger)
                Icon(Icons.chevron_right, size: 18, color: colors.textMuted),
            ],
          ),
        ),
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
      children: [
        Center(
          child: MxAvatar(
            name: info.name,
            seed: roomId,
            mxcUri: info.avatarMxc,
            size: 76,
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        const SizedBox(height: 10),
        EmojiText(
          info.name,
          textAlign: TextAlign.center,
          style: context.text.title.copyWith(
            fontSize: context.text.sized(18),
            fontWeight: FontWeight.w700,
            color: colors.textHeader,
          ),
        ),
        Text(
          counts,
          textAlign: TextAlign.center,
          style: settingsNoteStyle(context),
        ),
        const SizedBox(height: 18),
        group([
          for (final section in sections)
            row(
              section.label,
              key: Key('room_manage_nav_${section.name}'),
              value: _value(section),
              mark: section == RoomManageSection.members
                  ? _RequestCount(roomId: roomId)
                  : null,
              onTap: () => onSelected(section),
            ),
        ]),
        const SizedBox(height: 18),
        group([
          row(
            l10n.leaveKindEllipsis(kind),
            key: const Key('room_manage_leave'),
            danger: true,
            onTap: onLeave,
          ),
          if (info.canDismantle)
            row(
              l10n.deleteKindEllipsis(kind),
              key: const Key('room_manage_delete'),
              danger: true,
              onTap: onDelete,
            ),
        ]),
      ],
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  /// Null while a change is on its way, whose end would go unsaid.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox.square(
      dimension: 30,
      child: IconButton(
        key: const Key('room_manage_close'),
        tooltip: l10n.close,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => colors.textHeader.withValues(
              alpha: states.contains(WidgetState.hovered) ? 0.15 : 0.08,
            ),
          ),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: const WidgetStatePropertyAll(CircleBorder()),
        ),
        icon: Icon(Icons.close, size: 16, color: colors.textHeader),
      ),
    );
  }
}

/// Offers to keep what was typed. Only there while something is.
class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.busy,
    required this.onDiscard,
    required this.onSave,
  });

  final bool busy;
  final VoidCallback onDiscard;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: ShapeDecoration(
        color: Color.alphaBlend(
          colors.textHeader.withValues(alpha: 0.06),
          colors.floatingSurface,
        ),
        shape: context.shapes.rounded(14),
      ),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(
              l10n.unsavedChanges,
              style: context.text.subtitle.copyWith(
                fontSize: context.text.sized(13),
                color: colors.textPrimary,
              ),
            ),
          ),
          TextButton(
            key: const Key('room_manage_discard'),
            onPressed: busy ? null : onDiscard,
            child: Text(l10n.discard),
          ),
          FilledButton(
            key: const Key('room_manage_save'),
            onPressed: busy ? null : onSave,
            child: Text(l10n.save),
          ),
        ],
      ),
    );
  }
}

/// Asks before something that changes the room for other people.
///
/// Shared by the dialog's pages, so the question looks the same wherever it
/// is asked from.
Future<bool> confirmRoomChange(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => SettingsDialog(
      title: title,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('confirm_action'),
          style: dangerButtonStyle(context),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(action),
        ),
      ],
      children: [SettingsDialogText(body)],
    ),
  );
  return result ?? false;
}

/// The confirmation for taking a space apart.
///
/// Says what will and will not happen, because "delete" promises more than
/// Matrix can deliver and somebody should not find that out afterwards. The
/// name has to be typed: this cannot be undone, it affects everybody else in
/// the space, and a misplaced click should not be enough.
class _DeleteConfirmation extends StatefulWidget {
  const _DeleteConfirmation({required this.info});

  final RoomAdminInfo info;

  @override
  State<_DeleteConfirmation> createState() => _DeleteConfirmationState();
}

class _DeleteConfirmationState extends State<_DeleteConfirmation> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final matches = _typed.text.trim() == info.name;
    final others = info.memberCount - 1;

    return SettingsDialog(
      title: l10n.deleteName(info.name),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('confirm_delete'),
          style: dangerButtonStyle(context),
          onPressed: matches ? () => Navigator.of(context).pop(true) : null,
          child: Text(l10n.delete),
        ),
      ],
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (info.isSpace && info.childCount > 0)
              _Point(text: l10n.releaseChildRooms(info.childCount))
            else if (!info.isSpace && info.parentNames.isNotEmpty)
              _Point(text: l10n.takenOutOfNames(info.parentNames.join(', '))),
            if (info.alias.isNotEmpty) _Point(text: l10n.addressStopsWorking),
            if (!info.memberCountKnown)
              _Point(text: l10n.removeEverybodyElse)
            else if (others > 0)
              _Point(text: l10n.removeOtherMembers(others)),
          ],
        ),
        // The part every "delete room" button in every Matrix client is
        // quietly wrong about.
        SettingsDialogText(
          l10n.deleteDoesNotErase(info.isSpace ? 'space' : 'chat'),
          small: true,
        ),
        SettingsField(
          fieldKey: const Key('delete_typed_name'),
          label: l10n.typeNameConfirm(info.name),
          controller: _typed,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (matches) Navigator.of(context).pop(true);
          },
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final style = context.text.messageBody.copyWith(
      height: 1.6,
      color: context.colors.textPrimary,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('•  ', style: style),
        Expanded(child: Text(text, style: style)),
      ],
    );
  }
}
