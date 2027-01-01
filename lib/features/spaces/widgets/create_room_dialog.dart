// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Visibility` is both a Flutter widget and a Matrix enum, so the SDK is
// prefixed here rather than hiding one name and leaving the next edit to
// rediscover the clash.
import 'package:matrix/matrix.dart' as mx;

import '../../../core/matrix/hardline_client.dart';
import '../../../theme/app_layout.dart';
import '../../../core/providers/injected_providers.dart';
import '../../../theme/theme_context.dart';
import '../../people/new_room_encryption.dart';
import '../../people/starting_groups.dart';
import '../../settings/widgets/settings_layout.dart';
import '../../shell/selection_providers.dart';
import '../../shell/split_view.dart';
import '../space_hierarchy_provider.dart';
import '../space_summary.dart';
import '../../../l10n/l10n.dart';

/// What is being made: a room, or a space to put rooms in.
enum CreateKind {
  room('room'),
  space('space');

  const CreateKind(this.noun);

  String get title => switch (this) {
    CreateKind.room => l10n.createRoom,
    CreateKind.space => l10n.createSpace,
  };

  String get blurb => switch (this) {
    CreateKind.room => l10n.roomsWhereConversationsHappen,
    CreateKind.space => l10n.spaceFolderRoomsHolds,
  };

  final String noun;
}

/// Makes a room or a space.
///
/// The app had no way to create either. Every room it could show was one
/// somebody had made in Element and invited this account to, which made
/// Hardline unusable as a first client on a new homeserver.
///
/// [parentSpaceId] puts the new room in that space, which is the ordinary case
/// — the control that opens this lives in that space's room list. Null creates
/// a room that belongs to no space, which is where the Home list draws from.

/// Per-event power levels for a room made here: Synapse's defaults, plus
/// calls for everyone. Given whole because the server replaces its default
/// `events` map with an override's rather than merging the two.
const kNewRoomEventLevels = <String, int>{
  'm.room.name': 50,
  'm.room.power_levels': 100,
  'm.room.history_visibility': 100,
  'm.room.canonical_alias': 50,
  'm.room.avatar': 50,
  'm.room.tombstone': 100,
  'm.room.server_acl': 100,
  'm.room.encryption': 100,
  'org.matrix.msc3401.call.member': 0,
};

typedef _Form = ({String name, String topic, bool public, bool encrypted});

/// How long trying again waits for the room of a request whose answer got lost.
const _kLostPatience = Duration(seconds: 10);

class CreateRoomDialog extends ConsumerStatefulWidget {
  const CreateRoomDialog({super.key, required this.kind, this.parentSpaceId});

  final CreateKind kind;

  /// The space to add the new room to, when there is one.
  final String? parentSpaceId;

  static Future<void> show(
    BuildContext context, {
    required CreateKind kind,
    String? parentSpaceId,
  }) => showDialog(
    context: context,
    builder: (_) => CreateRoomDialog(kind: kind, parentSpaceId: parentSpaceId),
  );

  @override
  ConsumerState<CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends ConsumerState<CreateRoomDialog> {
  final _name = TextEditingController();
  final _topic = TextEditingController();

  /// Private by default, and deliberately.
  ///
  /// A public room is discoverable by anybody on any federated server, and
  /// that is not something to arrive at by leaving a checkbox alone. Somebody
  /// who wants a public room will say so.
  bool _public = false;

  /// Encrypted by default, and also deliberately — with one exception below.
  bool _encrypted = true;

  bool _busy = false;
  String? _error;

  /// The rooms whose answer got lost, once sync has brought them, by what was
  /// asked for.
  final _made = <_Form, String>{};

  /// The same for those that are not here yet.
  final _lost = <_Form, Completer<String?>>{};

  /// The room to go on with. Any other is left again.
  ///
  /// Create stays on offer when a step after making it failed, and pressing it
  /// again must retry only that step: making the room a second time would leave
  /// two rooms of the same name, one of them outside the space.
  String? _kept;

  /// What was asked for last.
  _Form? _last;

  /// The rooms known to be encrypted or not, and those that are
  /// in the space if there is one.
  final _settled = <String>{};
  final _inSpace = <String>{};

  /// Those gone on with in the background.
  final _finishing = <String>{};

  _Form get _form => (
    name: _name.text.trim(),
    topic: _topic.text.trim(),
    public: _public,
    encrypted: _encrypted,
  );

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    super.dispose();
  }

  bool get _isSpace => widget.kind == CreateKind.space;

  /// Whether what the form describes can still change: not while a request
  /// runs, and not once the room exists, where an edit would be ignored.
  bool get _locked => _busy || _kept != null;

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty || _busy) return;
    // This client could not read or write in it.
    if (!_isSpace &&
        _encrypted &&
        !ref.read(clientProvider).encryptionEnabled) {
      setState(() => _error = l10n.encryptionUnavailableBuild);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    // Outlives this dialog.
    final providers = ProviderScope.containerOf(context, listen: false);
    try {
      final client = providers.read(clientProvider);
      final account = client.userID;
      final topic = _topic.text.trim();
      final public = _public;

      Future<bool> settle(String roomId, mx.Client client) async {
        final encrypted = await settleEncryption(
          providers,
          client,
          account: account,
          roomId: roomId,
        );
        _settled.add(roomId);
        return encrypted;
      }

      Future<String> makeRoom({
        required bool encrypted,
        Map<String, Object?>? creationContent,
      }) => client.createRoom(
        name: name,
        topic: topic.isEmpty ? null : topic,
        visibility: public ? mx.Visibility.public : mx.Visibility.private,
        preset: public
            ? mx.CreateRoomPreset.publicChat
            : mx.CreateRoomPreset.privateChat,
        creationContent: creationContent,
        initialState: [if (encrypted) kEncryptionEvent],
        // Calls need `org.matrix.msc3401.call.member` to be sendable
        // by ordinary members. Synapse's default `state_default: 50`
        // means only moderators could join a call in a room made here
        // — the exact situation issue #7.1 was about, arriving fresh
        // in every new room. Set at creation, where it costs nothing
        // and needs nobody's consent, rather than left for the first
        // person who tries to call.
        //
        // As an override, not as `initial_state`: a power-levels event
        // there replaces the preset's whole event rather than merging
        // into it, so the creator lost their 100 and nobody could
        // administer the room. The override is merged, but only one
        // level deep: an `events` map given here replaces the server's
        // default one, so it repeats Synapse's defaults to keep
        // power levels, encryption, ACLs and tombstones admin-only.
        powerLevelContentOverride: {'events': kNewRoomEventLevels},
      );

      final parentId = widget.parentSpaceId;
      Future<void> addToSpace(String roomId, mx.Client client) async {
        if (parentId != null && !_isSpace) {
          final space = roomToShow(client, parentId);
          if (space != null && space.isSpace) await space.setSpaceChild(roomId);
        }
        _inSpace.add(roomId);
      }

      final form = _last = _form;
      // For when nobody presses Create again.
      Future<void> finishLater(String roomId) =>
          settleLater(providers, account, roomId, (client) async {
            bool surplus() => _kept != null && _kept != roomId;
            if (surplus()) return true;
            if (!_settled.contains(roomId)) await settle(roomId, client);
            if (surplus() || _inSpace.contains(roomId)) return true;
            // It may still be left for another one.
            if (mounted || _busy) return false;
            if (_kept == null && form != _last) {
              await giveUpRoom(providers, client, account, roomId, settle);
              return true;
            }
            try {
              await addToSpace(roomId, client);
            } on mx.MatrixException catch (error) {
              if (!isRefusal(error)) rethrow;
            }
            if (parentId != null) {
              providers.invalidate(spaceHierarchyProvider(parentId));
            }
            return true;
          });

      Future<void> arrivedLate(String roomId, mx.Client client) async {
        if (_kept != null || _made.containsKey(form)) {
          return giveUpRoom(providers, client, account, roomId, settle);
        }
        _made[form] = roomId;
        _lost.remove(form)?.complete(roomId);
        _finishing.add(roomId);
        await finishLater(roomId);
      }

      Future<String> make() async {
        if (_isSpace) {
          return client.createSpace(
            name: name,
            topic: topic.isEmpty ? null : topic,
            visibility: public ? mx.Visibility.public : mx.Visibility.private,
            waitForSync: true,
          );
        }
        if (!form.encrypted) return makeRoom(encrypted: false);
        try {
          return await createToEncrypt(
            providers,
            client,
            isGroup: false,
            create: ({required encrypted, required request}) => makeRoom(
              encrypted: encrypted,
              creationContent: {kRoomRequestKey: request},
            ),
            late: arrivedLate,
          );
        } catch (error) {
          if (!madeNoRoom(error)) _lost[form] ??= Completer();
          rethrow;
        }
      }

      if (_lost[form] case final arrival?) {
        final arrived = await arrival.future.timeout(
          _kLostPatience,
          onTimeout: () => null,
        );
        if (arrived == null && !mounted) {
          // Closed meanwhile.
          _busy = false;
          return;
        }
      }
      final roomId = _kept ?? _made[form] ?? await make();
      _kept = roomId;
      for (final other in _made.values) {
        if (other != roomId) {
          unawaited(giveUpRoom(providers, client, account, other, settle));
        }
      }
      _made.clear();

      // The homeserver may have left the encryption out without a word. Before
      // anybody can find the room.
      if (!_isSpace && form.encrypted && !_settled.contains(roomId)) {
        try {
          await settle(roomId, client);
        } catch (_) {
          // The room stays, and this may be closed now.
          if (_finishing.add(roomId)) unawaited(finishLater(roomId));
          rethrow;
        }
      }

      // Adding it to the space is a second request, and one that can fail on
      // its own: the room exists either way, so a failure here is reported
      // without pretending the whole thing did not happen.
      if (!_inSpace.contains(roomId)) await addToSpace(roomId, client);

      if (!mounted) return;
      Navigator.of(context).pop();
      _select(roomId, parentId);
    } catch (error) {
      _busy = false;
      if (mounted) {
        setState(() {
          _error = _describe(error);
        });
      }
    }
  }

  /// Opens what was just made, so creating something lands you in it.
  void _select(String roomId, String? parentId) {
    if (_isSpace) {
      ref.read(splitViewProvider.notifier).showPlace(roomId);
      return;
    }

    // The phone opens a chat over the list on screen: a room in no space
    // opens there, whether that is Home or "Other rooms".
    final String spaceId = switch (parentId) {
      final parent? => parent,
      _ when ref.read(phoneLayoutActiveProvider) => ref.read(
        selectedSpaceIdProvider,
      ),
      _ => kHomeSpaceId,
    };
    if (parentId != null) {
      ref.invalidate(spaceHierarchyProvider(parentId));
    }
    ref
        .read(splitViewProvider.notifier)
        .openFromList(spaceId: spaceId, roomId: roomId);
  }

  String _describe(Object error) {
    if (error is TimeoutException) return l10n.homeserverDidNotAnswer;
    final text = error.toString();
    if (text.contains('M_FORBIDDEN')) {
      return l10n.cannotCreateKind(widget.kind.noun);
    }
    if (text.contains('M_ROOM_IN_USE')) {
      return l10n.somethingAddressAlreadyExists;
    }
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return AlertDialog(
      backgroundColor: colors.floatingSurface,
      title: Text(widget.kind.title, style: context.text.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.kind.blurb, style: context.text.subtitle),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              autofocus: true,
              enabled: !_locked,
              style: context.text.inputText,
              decoration: InputDecoration(labelText: l10n.name),
              onSubmitted: (_) => _create(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _topic,
              enabled: !_locked,
              style: context.text.inputText,
              maxLines: 2,
              decoration: InputDecoration(labelText: l10n.topicOptional),
            ),
            const SizedBox(height: 8),
            SettingsSwitchTile(
              value: _public,
              title: l10n.anyoneCanFindJoin,
              subtitle: _public
                  ? l10n.willListedHomeserverS
                  : l10n.onlyPeopleInvitedCan,
              contentPadding: EdgeInsets.zero,
              onChanged: _locked
                  ? null
                  : (value) => setState(() {
                      _public = value;
                      // A public room that is also encrypted is a room whose
                      // history nobody joining later can read, which is almost
                      // never what a public room is for — and the combination
                      // is not reversible afterwards.
                      if (value) _encrypted = false;
                    }),
            ),
            if (!_isSpace)
              SettingsSwitchTile(
                value: _encrypted,
                title: l10n.endEndEncrypted,
                subtitle: _public
                    ? l10n.offPublicRoomJoining
                    : l10n.cannotTurnedOffOnce,
                contentPadding: EdgeInsets.zero,
                onChanged: _locked || _public
                    ? null
                    : (value) => setState(() => _encrypted = value),
              ),
            if (_error case final message?) ...[
              const SizedBox(height: 12),
              Text(
                message,
                style: context.text.subtitle.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel, style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: _busy ? null : _create,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.create),
        ),
      ],
    );
  }
}
