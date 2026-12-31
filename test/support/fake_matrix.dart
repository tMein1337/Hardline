// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
// `Visibility` is both a Flutter widget and a Matrix enum; see the same note
// in `create_room_dialog.dart`.
import 'package:matrix/matrix.dart' hide Visibility;
import 'package:matrix/matrix.dart' as mx show Visibility;

/// A homeserver small enough to hold in a test.
///
/// A real [Client] with the network taken out. The rooms in it are real
/// [Room] objects carrying real state events, so everything the app asks of
/// the SDK — power levels, membership, what a space contains — is answered by
/// the SDK's own code rather than by a guess at what it would say.
///
/// Only the requests are faked, and each one does two things: it is written to
/// [calls], so a test can assert what was *sent*, and it applies to the rooms
/// what a homeserver would have sent back down sync, so the screen under test
/// moves on the way the real one would.
///
/// Anything not overridden here still goes to the network, and with no
/// homeserver set that throws — which is the right answer for a test that
/// reaches for a request nobody expected.
class FakeMatrixClient extends Client {
  FakeMatrixClient({this.me = '@me:example.org', super.httpClient})
    : super('fake', database: _NoDatabase());

  /// Who this client is signed in as.
  String me;
  bool loggedOut = false;

  /// Null until the first sync is through, also after the cache was emptied.
  @override
  String? prevBatch = 's0';

  @override
  String? get userID => loggedOut ? null : me;

  /// This device, where a test needs one.
  String? device;

  @override
  String? get deviceID => device;

  /// Off, as when the encryption library did not load.
  bool canEncrypt = true;

  @override
  bool get encryptionEnabled => canEncrypt;

  /// Every request made, in order, as one readable line each.
  final List<String> calls = [];

  /// Requests the server will refuse, by the first word of their [calls] line.
  ///
  /// `refuse['kick'] = MatrixException...` makes every kick fail; removing the
  /// entry lets them through again.
  final Map<String, Object> refuse = {};

  /// What reading a room's stored state fails with, when it does.
  set storeFailure(Object failure) =>
      (database as _NoDatabase).failure = failure;

  /// The same for one exact [calls] line.
  final Map<String, Object> refuseLines = {};

  /// Members the server knows about and this client has not loaded.
  ///
  /// What lazy loading leaves out, and what `/members` returns on top of the
  /// state already in the room.
  final Map<String, List<MatrixEvent>> unloadedMembers = {};

  /// What `/hierarchy` returns for a space, one entry per page.
  final Map<String, List<List<SpaceRoomsChunk$2>>> hierarchyPages = {};

  /// Rooms published in the directory.
  final Set<String> listed = {};

  /// What `/publicRooms` lists, by server; the key `null` is this account's
  /// own homeserver. Paged by [publicRoomsPageSize] at most, filtered by name.
  final Map<String?, List<PublishedRoomsChunk>> publicRooms = {};

  /// Overrides the limit a request asks for, to test paging with few rooms.
  int? publicRoomsPageSize;

  int _events = 0;
  int _syncs = 0;

  // ---------------------------------------------------------------------------
  // Building a world
  // ---------------------------------------------------------------------------

  /// Adds a room this account is in, and returns it.
  ///
  /// [levels] gives people a power level; anybody not named has the default of
  /// zero. [events] is the `events` map of the power-levels event, for a room
  /// where a particular state event needs more or less than the default.
  /// [version] matters from 12 on, where the creator outranks everything.
  Room addRoom(
    String id, {
    String? name,
    bool space = false,
    String creator = '@creator:example.org',
    Map<String, int> levels = const {},
    Map<String, int> events = const {},
    Map<String, Object?> powerLevels = const {},
    bool withPowerLevels = true,
    String version = '10',
    Membership membership = Membership.join,
    List<String> members = const [],
  }) {
    final room = Room(id: id, client: this, membership: membership);
    rooms.add(room);

    state(id, EventTypes.RoomCreate, {
      'room_version': version,
      if (space) 'type': 'm.space',
    }, sender: creator);
    if (name != null) state(id, EventTypes.RoomName, {'name': name});
    if (withPowerLevels) {
      state(id, EventTypes.RoomPowerLevels, {
        'users': levels,
        'users_default': 0,
        'events': events,
        'events_default': 0,
        'state_default': 50,
        'invite': 0,
        'kick': 50,
        'ban': 50,
        'redact': 50,
        ...powerLevels,
      });
    }
    member(id, me);
    for (final userId in members) {
      member(id, userId);
    }
    return room;
  }

  /// Sets one state event, as though it had come down sync.
  void state(
    String roomId,
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
    String? sender,
  }) {
    getRoomById(roomId)!.setState(
      StrippedStateEvent(
        type: type,
        content: content,
        senderId: sender ?? me,
        stateKey: stateKey,
      ),
    );
  }

  bool _hasStoredState(String roomId) =>
      (database as _NoDatabase).storedState.containsKey(roomId);

  /// Puts one state event in the store only: the room does not have it until
  /// [Room.postLoad], as after a start.
  /// Makes looking up an event wait for [until].
  void holdEvents(Future<void> Function()? until) =>
      (database as _NoDatabase).eventsHeld = until;

  /// The ids of the stored timeline, newest first.
  void storedOrder(List<String> ids) => (database as _NoDatabase).order = ids;

  void storedEvent(Event event) =>
      (database as _NoDatabase).events[event.eventId] = event;

  void storedState(String roomId, String type, Map<String, Object?> content) =>
      (database as _NoDatabase).storedState
          .putIfAbsent(roomId, () => [])
          .add(
            MatrixEvent(
              type: type,
              content: content,
              senderId: me,
              stateKey: '',
              eventId: '\$stored${++_events}',
              originServerTs: DateTime(2026),
            ),
          );

  /// Puts somebody in a room, or changes how they stand in it.
  void member(
    String roomId,
    String userId, {
    Membership membership = Membership.join,
    String? displayName,
  }) => state(
    roomId,
    EventTypes.RoomMember,
    {'membership': membership.name, 'displayname': ?displayName},
    stateKey: userId,
    sender: userId,
  );

  /// Files [childId] under [spaceId], the way `m.space.child` does.
  void child(String spaceId, String childId, {String order = ''}) =>
      state(spaceId, EventTypes.SpaceChild, {
        'via': ['example.org'],
        if (order.isNotEmpty) 'order': order,
      }, stateKey: childId);

  /// One room as `/hierarchy` describes it.
  static SpaceRoomsChunk$2 summary(
    String roomId, {
    String? name,
    bool space = false,
    int members = 1,
  }) => SpaceRoomsChunk$2(
    roomId: roomId,
    name: name,
    numJoinedMembers: members,
    guestCanJoin: false,
    worldReadable: false,
    roomType: space ? 'm.space' : null,
    childrenState: [],
  );

  /// Tells whoever is listening that the store changed.
  ///
  /// The app recomputes from `matrixTickProvider`, which listens to exactly
  /// this stream. Without it a fake request would change the rooms and the
  /// screen would never find out.
  void synced() => onSync.add(SyncUpdate(nextBatch: 's${++_syncs}'));

  /// [event] set in [room] and brought by a sync, as the server would.
  void stateEvent(Room room, MatrixEvent event, {bool limited = false}) {
    // The SDK drops what is not important while a room is partly loaded.
    if (!room.partial ||
        importantStateEvents.contains(event.type) ||
        !_hasStoredState(room.id)) {
      room.setState(Event.fromMatrixEvent(event, room));
    }
    onSync.add(
      SyncUpdate(
        nextBatch: 's${++_syncs}',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(events: [event], limited: limited),
            ),
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // The requests
  // ---------------------------------------------------------------------------

  void _request(String line) {
    calls.add(line);
    final verb = line.split(' ').first;
    final refusal = refuseLines[line] ?? refuse[verb];
    if (refusal != null) throw refusal;
  }

  /// What a homeserver says to a request this account lacks the power for.
  static MatrixException forbidden([String message = 'You are not allowed']) =>
      MatrixException.fromJson({'errcode': 'M_FORBIDDEN', 'error': message});

  /// Holds back the answer to state that is sent until it completes.
  Completer<void>? stateGate;

  /// State sent while this is set waits in [heldState] for its sync: a
  /// test runs each one when the server would have answered.
  bool holdState = false;
  final heldState = <void Function()>[];

  /// Create events of rooms only the server knows, by room id.
  final unsyncedCreate = <String, Map<String, Object?>>{};

  /// What the server says about a member this client has not loaded, by room
  /// and user id: a [Membership], or what the request fails with.
  final memberAnswers = <String, Object>{};

  @override
  Future<Map<String, Object?>> getRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey, {
    Format? format,
  }) async {
    // Asked for by the SDK itself, for whoever it does not know yet.
    if (eventType == EventTypes.RoomMember) {
      final answer = memberAnswers['$roomId $stateKey'];
      if (answer is Membership) return {'membership': answer.name};
      if (answer != null) throw answer;
      final loaded = getRoomById(roomId)?.getState(eventType, stateKey);
      if (loaded != null) return loaded.content;
      return super.getRoomStateWithKey(
        roomId,
        eventType,
        stateKey,
        format: format,
      );
    }
    _request('read $roomId $eventType');
    if (readGate case final gate?) await gate.future;
    if (eventType == EventTypes.RoomCreate) {
      if (unsyncedCreate[roomId] case final content?) return content;
    }
    if (eventType == EventTypes.Encryption) {
      if (staleRead) {
        throw MatrixException.fromJson({'errcode': 'M_NOT_FOUND'});
      }
      if (encryptionGate != null) return {'algorithm': 'm.megolm.v1.aes-sha2'};
      if (getRoomById(roomId)?.getState(eventType) == null) {
        throw MatrixException.fromJson({'errcode': 'M_NOT_FOUND'});
      }
    }
    return getRoomById(roomId)!.getState(eventType, stateKey)!.content;
  }

  @override
  Future<String> setRoomStateWithKey(
    String roomId,
    String eventType,
    String stateKey,
    Map<String, Object?> body,
  ) async {
    _request('state $roomId $eventType${stateKey.isEmpty ? '' : ' $stateKey'}');
    await stateGate?.future;
    final eventId = '\$event${++_events}';
    void apply() {
      final room = getRoomById(roomId)!;
      stateEvent(
        room,
        MatrixEvent(
          type: eventType,
          content: body,
          senderId: me,
          stateKey: stateKey,
          eventId: eventId,
          originServerTs: DateTime.now(),
        ),
      );
    }

    holdState ? heldState.add(apply) : apply();
    return eventId;
  }

  void _membership(String roomId, String userId, Membership membership) {
    final room = getRoomById(roomId);
    if (room == null) return;
    final existing = room.getState(EventTypes.RoomMember, userId);
    state(
      roomId,
      EventTypes.RoomMember,
      {...?existing?.content, 'membership': membership.name},
      stateKey: userId,
      sender: me,
    );
    synced();
  }

  /// A room tag, written to the room's account data as sync would bring it.
  @override
  Future<void> setRoomTag(
    String userId,
    String roomId,
    String tag,
    Tag body,
  ) async {
    _request('tag $roomId $tag');
    _setTags(roomId, (tags) => tags[tag] = body.toJson());
  }

  @override
  Future<void> deleteRoomTag(String userId, String roomId, String tag) async {
    _request('untag $roomId $tag');
    _setTags(roomId, (tags) => tags.remove(tag));
  }

  void _setTags(String roomId, void Function(Map<String, Object?>) change) {
    final room = getRoomById(roomId)!;
    final tags = Map<String, Object?>.from(
      (room.roomAccountData['m.tag']?.content['tags'] as Map?) ?? const {},
    );
    change(tags);
    room.roomAccountData['m.tag'] = BasicEvent(
      type: 'm.tag',
      content: {'tags': tags},
    );
  }

  @override
  Future<void> setAccountDataPerRoom(
    String userId,
    String roomId,
    String type,
    Map<String, Object?> content,
  ) async {
    _request('account-data $roomId $type ${content['unread']}');
    getRoomById(roomId)!.roomAccountData[type] = BasicEvent(
      type: type,
      content: content,
    );
  }

  @override
  Future<void> setReadMarker(
    String roomId, {
    String? mFullyRead,
    String? mRead,
    String? mReadPrivate,
  }) async {
    _request('read $roomId $mFullyRead');
  }

  static String _because(String? reason) =>
      reason == null ? '' : ' because $reason';

  @override
  Future<void> kick(String roomId, String userId, {String? reason}) async {
    _request('kick $roomId $userId${_because(reason)}');
    _membership(roomId, userId, Membership.leave);
  }

  @override
  Future<Capabilities> getCapabilities() async => Capabilities(
    mRoomVersions: RoomVersionsCapability(
      default$: '12',
      available: {
        '10': RoomVersionAvailable.stable,
        '11': RoomVersionAvailable.stable,
        '12': RoomVersionAvailable.stable,
      },
    ),
  );

  @override
  Future<String> upgradeRoom(
    String roomId,
    String newVersion, {
    List<String>? additionalCreators,
  }) async {
    _request('upgrade $roomId $newVersion');
    return roomId;
  }

  /// The rooms the server says this account is in.
  List<String> joinedOnServer = [];

  @override
  Future<List<String>> getJoinedRooms() async {
    _request('joined');
    return joinedOnServer;
  }

  @override
  Future<void> leaveRoom(String roomId, {String? reason}) async =>
      _request('leave $roomId');

  @override
  Future<void> forgetRoom(String roomId) async => _request('forget $roomId');

  @override
  Future<void> ban(String roomId, String userId, {String? reason}) async {
    _request('ban $roomId $userId${_because(reason)}');
    _membership(roomId, userId, Membership.ban);
  }

  @override
  Future<void> unban(String roomId, String userId, {String? reason}) async {
    _request('unban $roomId $userId');
    _membership(roomId, userId, Membership.leave);
  }

  /// Every `/createRoom` request, as it was sent.
  final created =
      <
        ({
          String? name,
          mx.Visibility? visibility,
          CreateRoomPreset? preset,
          List<StateEvent> initialState,
          Map<String, Object?> powerLevels,
        })
      >[];

  /// People with devices that can read encrypted messages.
  final Set<String> withKeys = {};

  /// Holds back the SDK's own look at everybody's devices until it completes.
  Completer<void>? keysGate;

  /// How often that look at them fails, which the SDK says nothing about.
  int keysFail = 0;
  final _devices = <String, DeviceKeysList>{};

  @override
  Map<String, DeviceKeysList> get userDeviceKeys => {
    ...super.userDeviceKeys,
    ..._devices,
  };

  @override
  Future<void> updateUserDeviceKeys({Set<String>? additionalUsers}) async {
    await keysGate?.future;
    calls.add('devices ${additionalUsers?.join(',') ?? ''}');
    if (keysFail > 0) {
      keysFail--;
      return;
    }
    for (final userId in withKeys.intersection(additionalUsers ?? {})) {
      _devices[userId] = DeviceKeysList(userId, this)
        ..deviceKeys = {
          'DEVICE': DeviceKeys.fromMatrixDeviceKeys(
            MatrixDeviceKeys(userId, 'DEVICE', [], {}, {}),
            this,
          ),
        };
    }
  }

  /// Whether what is written to the list of direct chats comes down sync.
  bool directChatsSync = true;

  /// The list of direct chats as last written.
  Map<String, Object?>? directChatsWritten;

  /// Homeservers that do not answer when asked for somebody's devices.
  final Set<String> unreachable = {};

  @override
  Future<QueryKeysResponse> queryKeys(
    Map<String, List<String>> deviceKeys, {
    int? timeout,
  }) async => QueryKeysResponse(
    deviceKeys: {
      for (final userId in deviceKeys.keys)
        if (withKeys.contains(userId))
          userId: {'DEVICE': MatrixDeviceKeys(userId, 'DEVICE', [], {}, {})},
    },
    failures: {
      for (final userId in deviceKeys.keys)
        if (unreachable.contains(userId.domain)) userId.domain!: {},
    },
  );

  /// The list of direct chats as the homeserver has it, which may be ahead of
  /// the one here.
  @override
  Future<Map<String, Object?>> getAccountData(
    String userId,
    String type,
  ) async {
    if (type != 'm.direct') return super.getAccountData(userId, type);
    final content = directChatsWritten ?? accountData[type]?.content;
    if (content != null) return content;
    throw MatrixException.fromJson({'errcode': 'M_NOT_FOUND', 'error': ''});
  }

  /// The list of direct chats, which comes back down sync at once. Anything
  /// else goes the usual way, to [httpClient].
  @override
  Future<void> setAccountData(
    String userId,
    String type,
    Map<String, Object?> content,
  ) async {
    if (type != 'm.direct') return super.setAccountData(userId, type, content);
    _request('account-data $type');
    directChatsWritten = content;
    if (!directChatsSync) return;
    accountData[type] = BasicEvent(type: type, content: content);
    synced();
  }

  /// Whether rooms are made without the encryption asked for, unsaid.
  bool dropsEncryption = false;

  /// Whether a room asked for with encryption is not made at all.
  bool refusesEncryptedRooms = false;

  /// Whether sync gives only a part of the timeline of a room made here. The
  /// rest has nothing in it.
  bool limitsNewRooms = false;

  /// Holds back `/createRoom` until it completes.
  Completer<void>? createGate;

  /// Holds back the sync that brings a room made here until it completes.
  Completer<void>? arrivalGate;

  /// Holds back the sync that says a room made here is encrypted.
  Completer<void>? encryptionGate;

  /// Whether a room is said not to be encrypted though it is by now.
  bool staleRead = false;

  /// Holds back the answers about a single state event until it completes.
  Completer<void>? readGate;

  /// Whether the answer to `/createRoom` gets lost, though the room is made.
  bool loseCreated = false;

  @override
  Future<GetRoomEventsResponse> getRoomEvents(
    String roomId,
    Direction dir, {
    String? from,
    String? to,
    int? limit,
    String? filter,
  }) async => limitsNewRooms
      ? GetRoomEventsResponse(chunk: const [], start: 'start')
      : super.getRoomEvents(
          roomId,
          dir,
          from: from,
          to: to,
          limit: limit,
          filter: filter,
        );

  /// Makes the room and brings it down sync with the state it was asked for.
  @override
  Future<String> createRoom({
    Map<String, Object?>? creationContent,
    List<StateEvent>? initialState,
    List<String>? invite,
    List<Invite3pid>? invite3pid,
    bool? isDirect,
    String? name,
    Map<String, Object?>? powerLevelContentOverride,
    CreateRoomPreset? preset,
    String? roomAliasName,
    String? roomVersion,
    String? topic,
    mx.Visibility? visibility,
  }) async {
    await createGate?.future;
    _request('create ${name ?? ''}'.trim());
    if (refusesEncryptedRooms &&
        (initialState?.any((e) => e.type == EventTypes.Encryption) ?? false)) {
      throw forbidden();
    }
    created.add((
      name: name,
      visibility: visibility,
      preset: preset,
      initialState: initialState ?? const [],
      powerLevels: powerLevelContentOverride ?? const {},
    ));
    final id = '!created${created.length}:example.org';
    void arrive() {
      addRoom(
        id,
        name: name,
        creator: me,
        levels: {me: 100},
        powerLevels: powerLevelContentOverride ?? const {},
      );
      if (creationContent != null) {
        state(id, EventTypes.RoomCreate, {
          'room_version': '10',
          ...creationContent,
        });
      }
      if (limitsNewRooms) {
        // As the SDK does when it was not given the whole timeline.
        final room = getRoomById(id)!;
        room.lastEvent = Event(
          type: EventTypes.refreshingLastEvent,
          content: const {},
          room: room,
          eventId: 'refreshing',
          senderId: me,
          originServerTs: DateTime(2026),
        );
      }
      for (final event in initialState ?? const <StateEvent>[]) {
        if (dropsEncryption && event.type == EventTypes.Encryption) continue;
        void bring() => state(
          id,
          event.type,
          event.content,
          stateKey: event.stateKey ?? '',
        );
        if (encryptionGate case final gate?
            when event.type == EventTypes.Encryption) {
          unawaited(
            gate.future.then((_) {
              bring();
              synced();
            }),
          );
        } else {
          bring();
        }
      }
      getRoomById(id)!.summary = RoomSummary.fromJson({
        'm.heroes': [...?invite],
        'm.joined_member_count': 1,
        'm.invited_member_count': invite?.length ?? 0,
      });
      for (final userId in invite ?? const <String>[]) {
        _membership(id, userId, Membership.invite);
      }
      synced();
    }

    if (arrivalGate case final gate?) {
      joinedOnServer = [...joinedOnServer, id];
      unawaited(gate.future.then((_) => arrive()));
    } else {
      arrive();
    }
    if (loseCreated) throw Exception('504');
    return id;
  }

  @override
  Future<void> inviteUser(
    String roomId,
    String userId, {
    String? reason,
  }) async {
    _request('invite $roomId $userId');
    _membership(roomId, userId, Membership.invite);
  }

  /// Holds back `/members` until it completes.
  Completer<void>? membersGate;

  @override
  Future<List<MatrixEvent>?> getMembersByRoom(
    String roomId, {
    String? at,
    Membership? membership,
    Membership? notMembership,
  }) async {
    _request('members $roomId');
    await membersGate?.future;
    final room = getRoomById(roomId)!;
    final all = [
      for (final loaded
          in room.states[EventTypes.RoomMember]?.values ??
              const <StrippedStateEvent>[])
        MatrixEvent(
          type: loaded.type,
          content: loaded.content,
          senderId: loaded.senderId,
          stateKey: loaded.stateKey,
          eventId: '\$member${++_events}',
          originServerTs: loaded is MatrixEvent
              ? loaded.originServerTs
              : DateTime(2026),
        ),
      ...?unloadedMembers[roomId],
    ];
    return [
      for (final event in all)
        if (membership == null ||
            event.content['membership'] == membership.name)
          event,
    ];
  }

  /// A member event for [unloadedMembers].
  static MatrixEvent memberEvent(
    String userId, {
    Membership membership = Membership.join,
    String? displayName,
  }) => MatrixEvent(
    type: EventTypes.RoomMember,
    content: {'membership': membership.name, 'displayname': ?displayName},
    senderId: userId,
    stateKey: userId,
    eventId: '\$unloaded-$userId',
    originServerTs: DateTime(2026),
  );

  @override
  Future<GetSpaceHierarchyResponse> getSpaceHierarchy(
    String roomId, {
    bool? suggestedOnly,
    int? limit,
    int? maxDepth,
    String? from,
  }) async {
    _request(
      'hierarchy $roomId depth=$maxDepth${from == null ? '' : ' from=$from'}',
    );
    final pages = hierarchyPages[roomId] ?? const [];
    final index = from == null ? 0 : int.parse(from);
    return GetSpaceHierarchyResponse(
      rooms: index < pages.length ? pages[index] : [],
      nextBatch: index + 1 < pages.length ? '${index + 1}' : null,
    );
  }

  /// Every message sent with `/send`, in order, as the server received it.
  final List<({String roomId, String type, Map<String, Object?> content})>
  sentMessages = [];

  @override
  Future<String> sendMessage(
    String roomId,
    String eventType,
    String txnId,
    Map<String, Object?> body,
  ) async {
    _request('send $roomId $eventType');
    sentMessages.add((roomId: roomId, type: eventType, content: body));
    return '\$event${++_events}';
  }

  /// Events the server knows by id, for `/rooms/{id}/event/{eventId}`.
  final Map<String, MatrixEvent> roomEvents = {};

  @override
  Future<MatrixEvent> getOneRoomEvent(String roomId, String eventId) async {
    _request('event $roomId $eventId');
    final event = roomEvents[eventId];
    if (event == null) {
      throw MatrixException.fromJson({
        'errcode': 'M_NOT_FOUND',
        'error': 'Event not found',
      });
    }
    return event;
  }

  @override
  Future<Uri> uploadContent(
    Uint8List file, {
    String? filename,
    String? contentType,
  }) async {
    _request('upload ${filename ?? ''} ${file.length}b');
    return Uri.parse('mxc://example.org/upload${++_events}');
  }

  @override
  Future<mx.Visibility?> getRoomVisibilityOnDirectory(String roomId) async {
    _request('directory? $roomId');
    return listed.contains(roomId)
        ? mx.Visibility.public
        : mx.Visibility.private;
  }

  @override
  Future<void> setRoomVisibilityOnDirectory(
    String roomId, {
    mx.Visibility? visibility,
  }) async {
    _request('directory $roomId ${visibility?.name}');
    if (visibility == mx.Visibility.public) {
      listed.add(roomId);
    } else {
      listed.remove(roomId);
    }
  }

  @override
  Future<QueryPublicRoomsResponse> queryPublicRooms({
    String? server,
    PublicRoomQueryFilter? filter,
    bool? includeAllNetworks,
    int? limit,
    String? since,
    String? thirdPartyInstanceId,
  }) async {
    final term = filter?.genericSearchTerm ?? '';
    _request(
      'publicRooms server=${server ?? ''} since=${since ?? ''} term=$term',
    );
    final all = [
      for (final room in publicRooms[server] ?? const <PublishedRoomsChunk>[])
        if ((room.name ?? '').toLowerCase().contains(term.toLowerCase()) &&
            (filter?.roomTypes?.contains(room.roomType) ?? true))
          room,
    ];
    final start = int.tryParse(since ?? '') ?? 0;
    final size = publicRoomsPageSize ?? limit ?? all.length;
    final end = (start + size).clamp(0, all.length);
    return QueryPublicRoomsResponse(
      chunk: all.sublist(start.clamp(0, all.length), end),
      nextBatch: end < all.length ? '$end' : null,
      totalRoomCountEstimate: all.length,
    );
  }

  /// One room as `/publicRooms` describes it.
  static PublishedRoomsChunk published(
    String roomId, {
    String? name,
    String? alias,
    bool space = false,
    int members = 1,
    String joinRule = 'public',
    String? topic,
  }) => PublishedRoomsChunk(
    roomId: roomId,
    name: name,
    canonicalAlias: alias,
    numJoinedMembers: members,
    guestCanJoin: false,
    worldReadable: false,
    joinRule: joinRule,
    topic: topic,
    roomType: space ? 'm.space' : null,
  );

  @override
  Future<String> knockRoom(
    Object? roomIdOrAlias, {
    List<String>? via,
    String? reason,
  }) async {
    _request('knock $roomIdOrAlias via=${via?.join(',') ?? ''}');
    return roomIdOrAlias.toString();
  }

  /// Holds back the answer to a join until it completes.
  Completer<void>? joinGate;

  @override
  Future<String> joinRoom(
    Object? roomIdOrAlias, {
    List<String>? via,
    String? reason,
    ThirdPartySigned? thirdPartySigned,
  }) async {
    await joinGate?.future;
    _request('join $roomIdOrAlias via=${via?.join(',') ?? ''}');
    final room = getRoomById(roomIdOrAlias.toString());
    room?.membership = Membership.join;
    // The sync that brings the join also counts who is there.
    if (room != null && room.summary.mJoinedMemberCount == null) {
      room.summary = RoomSummary.fromJson({'m.joined_member_count': 2});
    }
    return roomIdOrAlias.toString();
  }

  // ---------------------------------------------------------------------------
  // Push rules
  // ---------------------------------------------------------------------------

  /// The account's `global` push rules, as the server would send them down
  /// sync after a change: kind → rules in order.
  Map<String, List<Map<String, Object?>>> get _rules {
    final global =
        accountData[EventTypes.PushRules]?.content['global']
            as Map<String, Object?>?;
    return {
      for (final kind in PushRuleKind.values)
        kind.name: [
          for (final rule in (global?[kind.name] as List?) ?? const [])
            Map<String, Object?>.from(rule as Map),
        ],
    };
  }

  /// Replaces the push rules, as account data coming down sync does.
  void pushRules(Map<String, List<Map<String, Object?>>> rules) {
    accountData[EventTypes.PushRules] = BasicEvent(
      type: EventTypes.PushRules,
      content: {'global': rules},
    );
    synced();
  }

  @override
  Future<void> setPushRule(
    PushRuleKind kind,
    String ruleId,
    List<Object?> actions, {
    String? before,
    String? after,
    List<PushCondition>? conditions,
    String? pattern,
  }) async {
    _request('pushrule set ${kind.name} $ruleId');
    final rules = _rules;
    final list = rules[kind.name]!..removeWhere((r) => r['rule_id'] == ruleId);
    list.insert(0, {
      'rule_id': ruleId,
      'actions': actions,
      'default': false,
      'enabled': true,
      'conditions': ?conditions?.map((c) => c.toJson()).toList(),
      'pattern': ?pattern,
    });
    pushRules(rules);
  }

  @override
  Future<void> deletePushRule(PushRuleKind kind, String ruleId) async {
    _request('pushrule delete ${kind.name} $ruleId');
    final rules = _rules;
    rules[kind.name]!.removeWhere((r) => r['rule_id'] == ruleId);
    pushRules(rules);
  }

  @override
  Future<void> setPushRuleEnabled(
    PushRuleKind kind,
    String ruleId,
    bool enabled,
  ) async {
    _request('pushrule ${enabled ? 'enable' : 'disable'} ${kind.name} $ruleId');
    final rules = _rules;
    for (final rule in rules[kind.name]!) {
      if (rule['rule_id'] == ruleId) rule['enabled'] = enabled;
    }
    pushRules(rules);
  }
}

/// The parts of a store the SDK touches on the paths these tests take.
///
/// Member loading reads the store before it asks the server and writes what
/// the server said back afterwards. Neither needs to remember anything here:
/// the rooms hold their own state for the length of a test.
class _NoDatabase extends Fake implements DatabaseApi {
  /// Nothing is cached: every attachment is downloaded.
  @override
  int get maxFileSize => 0;

  @override
  Future<void> removeEvent(String eventId, String roomId) async =>
      events.remove(eventId);

  @override
  Future<List<User>> getUsers(Room room) async => const [];

  /// State in the store that the room does not hold yet, by room.
  final Map<String, List<MatrixEvent>> storedState = {};

  @override
  Future<List<Event>> getUnimportantRoomEventStatesForRoom(
    List<String> events,
    Room room,
  ) async {
    if (failure case final failure?) throw failure;
    return [
      for (final event in storedState[room.id] ?? const <MatrixEvent>[])
        Event.fromMatrixEvent(event, room),
    ];
  }

  Object? failure;

  @override
  Future<User?> getUser(String userId, Room room) async => null;

  /// Timeline events in the store. What is not here is asked of the server.
  final Map<String, Event> events = {};

  @override
  Future<Event?> getEventById(String eventId, Room room) async {
    await eventsHeld?.call();
    return events[eventId];
  }

  /// The stored timeline, newest first.
  List<String> order = const [];

  @override
  Future<List<String>> getEventIdList(
    Room room, {
    int start = 0,
    bool includeSending = false,
    int? limit,
  }) async => order;

  /// Looking up an event waits for this.
  Future<void> Function()? eventsHeld;

  @override
  Future<void> storeEventUpdate(
    String roomId,
    StrippedStateEvent event,
    EventUpdateType type,
    Client client,
  ) async {}

  @override
  Future<void> forgetRoom(String roomId) async {}

  /// Sending a message writes its local echo through here.
  @override
  Future<void> storeRoomUpdate(
    String roomId,
    SyncRoomUpdate roomUpdate,
    Event? lastEvent,
    Client client,
  ) async {}

  @override
  Future<void> storeRoomAccountData(String roomId, BasicEvent event) async {}

  @override
  Future<void> transaction(Future<void> Function() action) => action();
}
