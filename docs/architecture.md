<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# How Hardline is built

A map of the code: what runs where, how the parts connect, and where to look
first. For setting up and the checks before a pull request, see
[`development.md`](development.md). The source files explain the *why* of each
decision in their own comments; this page only points at them.

## In one paragraph

Hardline is a Flutter desktop app on top of the
[Matrix Dart SDK](https://pub.dev/packages/matrix). One SDK `Client` per open
account, stored in an encrypted SQLite file. State lives in Riverpod providers;
widgets watch them. Calls go through a LiveKit server (MatrixRTC, like Element
Call), one-to-one calls also peer to peer over WebRTC. A second Flutter engine
draws an always-on-top call overlay in its own native window.

## Repository layout

| Path | What is there |
| --- | --- |
| `lib/main.dart` | Start-up sequence, and `overlayMain`, the overlay engine's entry point |
| `lib/app.dart` | Root widget, `MaterialApp`, theme |
| `lib/bootstrap/` | Building the Matrix client, vodozemac, the router (splash → login → shell) |
| `lib/core/` | Shared, feature-free code: storage, Matrix helpers, providers, utilities |
| `lib/features/<name>/` | One folder per feature (see below) |
| `lib/theme/` | Palettes, colour roles, metrics, typography, theme files |
| `lib/l10n/` | Translations (`app_en.arb`, `app_de.arb`), see [`translating.md`](translating.md) |
| `windows/runner/` | Native Windows host, including the overlay window (`overlay_window.cpp`) and chat windows (`chat_windows.cpp`) |
| `linux/runner/` | Native Linux host, including the overlay window (`overlay_window.cc`) and chat windows (`chat_windows.cc`) |
| `linux/screencast/` | Screen sharing on Wayland through PipeWire and the desktop portal |
| `macos/` | macOS runner and entitlements, including the overlay (`Runner/OverlayBridge.swift`) |
| `web/` | Web build: page, manifest, loader; see [`web.md`](web.md) |
| `third_party/` | Patched `flutter_webrtc` and `livekit_client`, see [its README](../third_party/README.md) |
| `nix/`, `flake.nix` | Nix package and NixOS module, see [`nix.md`](nix.md) |
| `tool/` | Packaging, notices, advisories, icons, CFG check |
| `test/` | Unit and widget tests, one folder per feature |
| `integration_test/` | Tests that drive the real Windows app, see [`development.md`](development.md) |

## Start-up

`main()` in `lib/main.dart` does things in a fixed order, because each step
needs the one before it:

1. Install the log (`AppLog`), so a problem report has the whole start.
2. Load preferences through a store that two Hardline windows can share
   (`core/storage/cross_process_prefs.dart`).
3. Apply the proxy setting, before any HTTP client exists.
4. Initialise vodozemac. Without it the client still works, but cannot decrypt
   (see [Without the encryption library](#without-the-encryption-library)).
5. Pick the account and take its lock (`features/accounts/account_lock.dart`),
   since another window may have it open.
6. Open the store: with the system key, or with a passphrase from the lock
   screen (`features/auth/unlock_screen.dart`).
7. Build the client (`bootstrap/matrix_bootstrap.dart`) and call `runApp`.

`bootstrap/app_router.dart` then shows the splash while the session is
restored, and afterwards either the login screen or the main shell.

## State

- **Riverpod** throughout. Providers sit next to the feature that owns them
  (`*_provider.dart`, `*_controller.dart`).
- **The client** is owned by `ActiveClientController`
  (`features/accounts/active_client.dart`). It is the only place that creates or
  disposes a `Client`, so no two clients ever open the same database.
- **Preferences** are read once in `main()` and injected, so the first frame
  already has the right theme and account.
- **Room state is only partly loaded at startup.** Until `Room.postLoad()` has
  run, the SDK holds just what a room list needs and drops changes to the rest.
  Opening a timeline runs it, but a space has none: watch
  `roomStateLoadProvider` before reading its join rule, topic or guest access.

## Card heights

The gaps between cards can be dragged, and `features/shell/floating/shell_prefs.dart`
keeps where they are. The two side cards share their height by a stored
proportion, and neither gets shorter than `kMinSideCardHeight`. Whatever goes in
a side card therefore has to scroll when it is short.
`features/common/short_space.dart` does that for a list with a message field
below, and always leaves some messages in view: a list without any height would
mark new ones as read unseen.

## Jumping far back

A jump pages up to 200 events back. Beyond that,
`TimelineController.openAround` fetches the history around the message
(`/context`) and shows it as a second timeline, the window, in place of the
newest messages. Read receipts, threads and sending keep using the live
timeline beside it.

- The window pages in both directions. Once it overlaps with the live timeline
  and has been read to its end, the list goes back to the live one.
- It is never written to the store, which holds only the newest stretch.
- One controller serves every list of a room, so a call's chat and the room
  itself show the same window.

## Writing after Ctrl+K

Picking a room or person in search puts the caret in the composer of that chat
(`chat/composer_focus.dart`), except in the phone layout. A [direct chat
still being made](#starting-a-direct-chat) takes it itself and hands it on to
the room.

The composer often appears only after the chat opens, so the search leaves a
request that it picks up. The request lapses after five seconds, or once
somebody types elsewhere.

## Writing after coming back

A window that comes to the front, by Alt+Tab, the taskbar or a notification,
puts the caret in its chat's composer (`shell/window_return.dart`), or back in
the text field it was left from, such as a thread. A [direct chat still being
made](#starting-a-direct-chat) takes it in its own text field. The phone layout
is left alone.

- **What keeps the keyboard:** a click, another text field, selected text, a
  dialog, the first-start tour, a call on the stage, and push to talk with a key
  that types.
- **Keys still held from the other program:** an Enter or Escape right after
  coming back waits for its release. If it repeats, or is let go within 40 ms,
  it does nothing.
- **File dialogs:** open them through `fileDialog`
  (`core/platform/file_dialog.dart`). They belong to the main window, so a chat
  window has to be brought forward again afterwards. Nothing is sent until
  picked files are in the tray, and the caret then goes to their composer.

## Answering after a jump

Picking a message in search (Ctrl+K) also puts the caret in the composer, set
to reply to that message. The phone layout only jumps.

- **On arrival:** the request carries `answer: true` (`highlight_provider.dart`).
  The message list acts on it once the message is shown, through the
  `JumpAnswerLink` to its composer (`chat/jump_answer.dart`).
- **Only a suggestion:** such a reply is `ReplyTarget.automatic`. It ends with
  the next jump or on leaving the room. A reply the user chose is kept on
  leaving, but a jump to another message replaces it.
- **Unsent text wins:** while a composer of the room holds something unsent,
  only the caret moves.

## Editing captions

Editing a message with an attachment changes its caption only; voice messages
and stickers cannot be edited. An edit replaces the whole message, so
`captionedContent` (`features/chat/message_content.dart`) repeats the
attachment in it.

- Load an attachment through `attachmentSource`, which gives the message as
  first sent. The SDK takes an edit still on its way for an upload, and drops
  it when the file is not in its cache.
- Read a caption through `captionOf`. Other clients may leave the file name
  out of an edit.
- A removed caption disappears only once the server has the edit: without a
  caption, nothing on the row could show that it is pending or failed.

## Storage

Everything an account keeps is in one SQLite file per account, under the app's
support directory (`matrix/`).

- **Encryption at rest:** SQLite3 Multiple Ciphers, ChaCha20-Poly1305
  (`core/storage/store_cipher.dart`). The key is either a passphrase or a random
  key kept by the system: DPAPI on Windows, Keychain on macOS, Secret Service on
  Linux (`core/storage/system_key.dart`).
- **Attachments** are cached inside the same database, not as files
  (`core/storage/hardline_store.dart`), so they are protected the same way.
  The web build keeps media in a Cache API cache per account instead
  (`core/matrix/media_cache.dart`), deleted together with its database. Load
  pictures from the homeserver with `homeserverImage`
  (`features/common/homeserver_image.dart`), not `NetworkImage`: in a browser
  that one leaves them in the HTTP cache after logging out.
- **Search index:** an FTS5 table in the same file
  (`features/search/search_index.dart`). The Media tab reads from it and, at
  the end of its list, has `SearchIndexer.loadOlder` page older history from
  the server into it (`/messages` directly, so the open chat timeline is not
  filled).

What is stored and sent, in detail, is in [`privacy.md`](privacy.md).

## Features

| Folder | Responsible for |
| --- | --- |
| `accounts` | Several accounts, account locks, "Open in new window" |
| `activity` | The Activity view: who is where right now (calls, recent messages) |
| `auth` | Login, registration, password reset, browser (SSO) login, lock screen |
| `chat` | Timeline, composer, Markdown/HTML, reactions, threads, polls, voice messages, attachments, link previews, export |
| `common` | Small shared widgets (avatars, images, tooltips, badges) |
| `home` | Home view and "For you" |
| `hotkeys` | Global shortcuts: keys are registered with the system, mouse buttons only watched |
| `notifications` | Desktop notifications, push rules, timed mute, quiet hours |
| `overlay` | The call overlay (second engine, see below) |
| `people` | Presence, own status, profile cards, "New message" and creating group chats |
| `phone` | The web build's phone layout below 600 px: tabs, full-screen chat, sheets, safe area (see [`web.md`](web.md)) |
| `rooms` | Room list, members, room admin, tags, upgrades, directory |
| `search` | Local full-text search over messages |
| `settings` | All settings panes, encryption setup, verification, sessions, bug reports, settings export/import |
| `shell` | Main window layout, two chats side by side, chats in windows of their own, Ctrl+K switcher, shortcuts, first-start tour |
| `spaces` | Space rail, hierarchy, summaries |
| `updates` | Update check and install from GitHub Releases |
| `voice` | Calls: LiveKit, MatrixRTC membership, devices, noise gate, push-to-talk, screen sharing |

## Drawing on a phone

A browser redraws the whole screen in every frame, hidden parts included, and a
`RepaintBoundary` does not change that. On a phone this decides how smoothly the
app scrolls:

- **What a page covers is not drawn.** `PhoneShell` takes the tabs offstage once
  a chat has slid over them.
- **Blur is the most expensive thing on screen.** Use `FloatingCard`, which
  leaves it out on a phone, not a `BackdropFilter` of your own. Set `plainBehind`
  if only the background is ever behind the card.
- **The background is a picture.** `StillBackdrop` draws its gradients once.

## Group chats

A chat with several people is an ordinary private, encrypted room that carries
an `io.hardline.group` state event (`core/matrix/group_chats.dart`), set when it
is created (`features/people/new_chat.dart`).

- **Not in `m.direct`.** That maps a room to one person, so "Send message" to a
  member would open the group. Ask `isPeopleChat` for "is this listed under
  Home", and `Room.isDirectChat` only for a chat with exactly one person.
- **Names and faces** come from `Room.shownName` and `groupFaces`. Use
  `shownName` instead of the SDK's `getLocalizedDisplayname`, which calls a
  group without a name "Group with …". `HeroLoader` loads the members.
- **The marker is in `importantStateEvents`,** or it would only be known once
  the room is opened.
- **Encryption is checked before anybody is invited,** since the homeserver may
  leave it out without a word, and asked for again. If it is refused, the group
  is made anyway and says so (`PlainChatNote`, see below). If the homeserver
  does not say, the empty room is left and nothing is made.
- **Nobody writes in one not yet known to be encrypted.** Every new way to send
  or call has to ask `isHeldBack` first. This does not survive a restart.
- **No version upgrade:** the server would not copy the marker.

Other clients show a normal private room.

"Create a room" checks the encryption the same way
(`people/new_room_encryption.dart`), but keeps the room if the homeserver does
not say: trying again goes on with it, and Hardline keeps asking after the
dialog is closed. A room that is not settled when Hardline quits is an ordinary
one after the restart.

A voice message recorded while a chat is held back is only sent when somebody
presses send, even if it reaches its time limit.

## Starting a direct chat

Making the room takes several answers from the homeserver, so the chat opens at
once under a stand-in id, `starting:@user:server`, and trades it for the room id
when the room is ready (`people/starting_chats.dart`).

- **The stand-in id sits in the normal selection.** Code that takes the open
  room's id must expect it: ask `isStartingChat`. Text, caret and focus move to
  the room with the chat.
- **Nobody writes in the room before it is ready.** The sync can bring it before
  its encryption state, and a message would then go out in the clear. Every way
  to send into a room or call there has to leave out `heldBackRoomsProvider`;
  only the developer tools do not.
- **Silence is not a no.** Until the homeserver says whether the room is
  encrypted, it stays held back. If the chat goes on in another room meanwhile,
  this one is set aside: listed, asked about again, and passed over by
  `directChatWith`, which replaces the SDK's `getDirectChatFromUserId`.
- **A lost answer is not a refusal.** The room may exist, and a second one means
  a second invite. Trying again first looks for a room that was not there
  before.
- **A pending invite from the person is joined instead.** After two refusals the
  chat goes on without it: a dead invite cannot be told from a slow server.
- **`m.direct` is written from the server's copy,** since it is replaced as a
  whole. The chat opens even if that fails, and it is tried again later.
- **A room without encryption says so.** The homeserver may refuse it, or the
  person may have no device for it. `PlainChatNote` (`people/plain_chat.dart`)
  belongs above every `MessageComposer`.
- **Everything belongs to one account.** Unfinished chats are set aside when the
  account changes and come back with it. They do not survive a restart.

## Inviting people

`InvitePeopleDialog` (`spaces/widgets/invite_people_dialog.dart`) is the one
way to invite, for rooms, groups and spaces. It shares its field and list with
"New message" (`people/people_picker.dart`).

- **Who is listed** comes from local state (`peopleToMessage`) and the room's
  member list, not from the user directory, which many servers turn off.
- **Dismissing it does not stop the invitations.** The result is then a notice.
- **An email address is looked up first.** A failed lookup must fail the
  invitation: taking it for "no account" would send the address in the clear.

## Requests to join

Matrix calls them knocks. `features/rooms/join_requests.dart` knows who is
waiting, for Home, the overviews, the marks, the count beside "Members" and the
notification.

- **Not from the room's state.** The SDK drops members of a room that was not
  opened. `JoinRequestLog` asks the homeserver once per room where asking is
  possible and follows sync from there; after a gap in sync it asks again.
- **`arrivals` is what is new,** for the notification. The push rules do not
  cover requests, so `Client.onNotification` never brings one.
- **Which rooms those are** is in `m.room.join_rules`, therefore in
  `importantStateEvents`. A type added there later also belongs in
  `kRefiledStateTypes` (`core/storage/refiled_state.dart`), or what is already
  stored is not read at the start.

## Moderating people

`ModerationRows` (`rooms/widgets/moderation_rows.dart`) adds role, remove and ban
to a person's right-click card. They need the room the person was clicked in: a
new place that opens the card passes it as `PersonRef.roomId`, or gets no rows.

- **Only what is allowed is listed.** `room_capabilities.dart` decides, and
  `outranks` rules out people of the same or a higher power level.
- **A whole space is done room by room** (`rooms/space_moderation.dart`), spaces
  first, or a room open to a space's members would let them back in. Direct and
  group chats filed in the space are left alone.
- **Who is still in a room is asked of the server.** Loaded members can be out of
  date, and somebody passed over would stay without a word about it.

## The spaces dock

"Other rooms" (`kOtherRoomsId`, `@other`) is an entry like any space.
`dock_entries_provider.dart` puts the dock together: `dockPinsProvider` is the
pin zone and `dockListProvider` everything below, both with chats and spaces
mixed. The phone's Spaces sheet draws the same lists. What is pinned keeps its
place below in `spaceOrderProvider`, which is empty until somebody moves
something.

Any joined chat can be in either part and stays in its room list as well. Which
chats are below the pin zone is in `dockedChatsProvider`, not in the order: the
order is synced as a whole and the newest wins, so a chat added on another
computer would be lost with it. `dockEntriesProvider` has only the places a room
can be listed under, so no chats.

A drag (`shell/floating/dm_drag.dart`) slides a hidden dock in and opens the pin
zone, so the dock moves under a resting pointer. So a drop counts only once `DragPointer` says the
pointer went somewhere (`away`, `awayInList`). Whatever moves the list during a
drag has to end in `moveInPlace()`, or the gap stays where the pointer was.

**Two plus buttons, one job each:** the one in the dock is for spaces
(`AddSpaceDialog`), the one above the room list for rooms (`showNewChatMenu` in
`people/new_chat.dart`, shared with the phone). The second is not shown in a
space where you may not add rooms.

## Verification

- **Requests in the chat** are drawn as a card with their answer
  (`chat/widgets/verification_request_row.dart`), not as their fallback text.
  What the card shows is decided in `chat/verification_request.dart`, from the
  SDK's live request and the done, cancel and ready events that refer to it.
- **One path:** the corner card, chat rows and Settings › Sessions all answer
  or start through `IncomingVerificationListener` (`answer`, `start`).
  `KeyVerification` has a single `onUpdate`, so only one `VerificationSession`
  may wrap a request, and only one dialog is open at a time
  (`VerificationDialog.openDialogs`). Requests that arrive meanwhile wait and
  show on the corner card afterwards.

## Room keys

`core/matrix/key_backup.dart` closes gaps the SDK leaves between a session and
the key backup on the homeserver.

- **Locked messages:** `TimelineController` decrypts older pages again when it
  loads them, since the SDK returns them from the store as they arrived, and
  asks the backup for keys that are missing (`requestFromBackup`). It asks
  again once the recovery key opens the backup, and after a failure with
  growing pauses.
- **Signing out** deletes the room keys on this computer, and `Client.logout`
  backs up at most 50 of them first. `confirmKeysFrom`
  (`settings/encryption/sign_out_keys_dialog.dart`) sends all of them before
  and asks when that fails: enter the recovery key, export the keys (not in a
  browser), or log out anyway. A session that signing in again replaces is
  backed up without asking. Closing a browser tab without "Stay logged in"
  backs up nothing more; its service worker cannot.

## Without the encryption library

When vodozemac does not load, the SDK would send into encrypted rooms in the
clear. `HardlineClient` (`core/matrix/hardline_client.dart`) prevents that, and
can start the encryption later.

- **Every event passes `HardlineClient.sendMessage`,** which refuses what would
  go out in the clear in an encrypted room. The end of a call is the exception.
  Files are uploaded before that, so they go through `sendingFiles`
  (`core/matrix/plain_sends.dart`), whose uploads are refused the same way.
- **The interface asks first.** Every way to send or call has to ask
  `isHeldBack` (`people/starting_chats.dart`), which also says why nothing went
  out. Otherwise the message fails without a reason.
- **"Send anyway" is for one new text message.** `sendInTheClear`
  (`core/matrix/plain_sends.dart`) binds the consent to the room and the running
  send. The quote in front of a reply is taken out: the answered message was
  encrypted.
- **"Try again" starts the encryption as a whole or not at all.** All device
  lists are looked up first. What keeps encrypted events around listens to
  `onEncryptionStarted`.
- **The device keeps its account.** The SDK writes the session back without one
  at such a start, which `KeepsOlmAccount` (`core/storage/`) prevents.
- **Room keys that arrive in this state wait in memory** for "Try again". The
  server sends them only once, so after a restart only the key backup has them.

## Before the rooms are known

Until the first sync is through (`knowsRooms` in `core/matrix/plain_sends.dart`),
a room can be there without it being known that it is encrypted.

- **Ask `Room.mayBeEncrypted`,** not `encrypted`, before anything that an
  encrypted room must not do in the clear. Messages and files wait.
- **Ignoring somebody loads everything anew,** and the SDK drops all rooms until
  that is done. A message on its way brings its room back. `HardlineClient`
  remembers which rooms were encrypted, and brings it back as one. What the
  first sync then does not name was left, and is taken out again.
- **Devices are looked up anew** before a message is encrypted in that time. Until
  that works nothing goes out, and the message can fail as when offline.
- **The lists stay as they were** meanwhile (`isLoadingAnew`, `MatrixTick`), or
  open chats would close as if their rooms were left. Show rooms from
  `roomsToShow` and `roomToShow`, not `client.rooms`; a send needs `bringBack`
  first.
- **All `Room` objects are new** afterwards. What holds on to one watches
  `roomsLoadedAnewProvider`. An open chat starts over where it was read.
- **What is not sent yet** is stored again after the SDK emptied the store.
- **Commands** such as `/op` are refused with a notice, as are calls.
- **Roles and pinned messages** cannot be changed: they are written whole, and
  would replace what is not known yet. Room settings and notification levels
  wait as well.

## Calls

- **Group and room calls** use MatrixRTC. `livekit_token_service.dart` trades a
  Matrix OpenID token for a LiveKit token at the homeserver's `lk-jwt-service`;
  `livekit_call_controller.dart` then runs the call. Membership is published as
  room state (`matrix_rtc_membership.dart`) and renewed before it expires.
- **Leaving a call** silences what we send at once, then clears that
  membership; only the client that wrote it does so. Writes to it go out in
  order (`ordered_writes.dart`), because the last to arrive wins. For a client that dies in a call, the homeserver does it after about 20
  seconds if it supports delayed events (MSC4140; in Synapse, set
  `max_event_delay_duration`, which is off by default). Otherwise the person
  stays listed until the app next starts or the membership expires, after up
  to four hours. On Windows the runner asks Dart to hang up before the window
  closes (`lib/core/platform/windows_exit.dart`).
- **Muted and deafened** show in the room list without joining because Hardline
  adds both to its membership. In the call you are in, LiveKit says who is
  muted. A mute is sent after a second, at most three times in half a minute, and
  repeated until it arrives (`mute_announcer.dart`). Every rewrite keeps `created_ts` from the join: a
  new one reads as a new session, and everybody would send their media key
  again (`membershipTimes`).
- **One-to-one calls** the classic way (`m.call.invite`, peer to peer) live in
  `voice/direct_calls/`.
- **Microphone:** WebRTC echo cancellation, noise suppression and gain control,
  plus Hardline's own noise gate (`noise_gate.dart`) and push-to-talk.
  Changes apply to the running call, except the bitrate: it is read on joining,
  and the settings say so while the two differ (`callMicBitrateKbps`).
- **Noise suppression:** off, WebRTC's own, or on Windows and Linux "Strong":
  RNNoise in WebRTC's place, which also removes keyboards and other sudden
  noise (`noise_filter.dart`). The filter is one for the process, as is
  WebRTC's suppressor, so calls tell it when they open and close a microphone
  and how it is suppressed; with two calls at once it stays on rather than
  leave one with neither. See `third_party/README.md`.
- **Echo cancellation:** WebRTC's own, on Windows too, because the one built into
  Windows only records at 16 kHz. It knows only the sound Hardline plays, so on
  speakers the others can hear what other programs play. See
  `third_party/README.md`.
- **Audio devices:** WebRTC goes back to the system defaults each time its audio
  devices wake, so joining keeps them awake from selecting the chosen ones until
  the microphone is published (`audio_device_wake.dart`). On Windows, "System
  default" is the default communications device.
- **Volume:** the app volume (`VoicePrefsState.appVolume`) multiplies each
  person's own, up to 200% together (`playbackVolume`), and scales call sounds,
  ringing and direct calls. WebRTC measures remote levels after this gain, so
  `AudioLevelSampler` divides it out again for the speaking rings.
- **Sound quality in the log:** `call_quality.dart` reads WebRTC's statistics
  every ten seconds and logs `[voice] quality:` lines: the route (direct or
  relayed, UDP or TCP, round trip) and per stream data rate, packet loss,
  jitter, jitter buffer delay and concealment. Once in full early in a call,
  then only streams with 2% loss or 150 ms in the buffer, each once a minute;
  everything with "Log call connection details" on.
- **Screen sharing:** through `flutter_webrtc`; on Windows with the shared
  app's audio, on Wayland through `linux/screencast/`, with the audio of every
  program but Hardline (`app_audio.cc`). WebRTC processes audio the way the
  track published last asks for, so a shared sound carries the microphone's settings
  and starts again when they change.
- **Stream quality:** a share goes out in up to three layers at 15, 30 (the
  default) or 60 fps, and each viewer limits the resolution and frame rate they
  receive, in the settings or per person in the tile's right-click menu. The
  server applies the limits. `stream_bandwidth.dart` holds the bitrates and
  works out the expected bandwidth, choosing a layer the way livekit-server
  does. The server ignores a frame rate of 0, so lifting a limit asks for more
  than any stream has (`fpsToRequest`).

People are called from the header of their direct or group chat, a room from
its row in the list. In the list of these chats and on a face pinned to the
top, the phone shows only while a call runs. Ask `joinableCallRunningProvider` for that: it
leaves out this device, whose membership outlasts hanging up by a moment. Every
way into a call goes through `joinVoiceCall`, which asks before it changes the
room's permissions.

In a call, the stage takes the chat's place in the main window. Something that
types into a chat from outside the composer, such as "Mention" on a profile
card, first calls `showChatOf` (`voice/floating/side_call.dart`). That opens
the chat in the side card, or in place of the call where the side card can't
show it. The text then goes in on the next frame, through
`composerInsertProvider`.

## The call overlay

The overlay is a separate, always-on-top, click-through window with its own
Flutter engine: `windows/runner/overlay_window.cpp`, `linux/runner/
overlay_window.cc` and `macos/Runner/OverlayBridge.swift`, all answering the
same channel. On Windows the engine starts at `overlayMain` in `lib/main.dart`;
on Linux and macOS at `main` with `--hardline-overlay`, which goes straight to
the same place. Windows keys the window on a colour, because its engine renders
opaque; Linux and macOS have real alpha. On Wayland the window is a layer-shell
surface, so compositors without layer shell (GNOME) cannot show it. It shares nothing with the app: no client,
no providers, no preferences. The app sends it snapshots over a message channel
(`features/overlay/overlay_channel.dart`, `overlay_wire.dart`), and it only
draws them. Why that is forced rather than chosen is explained at the top of
`features/overlay/overlay_app.dart`.

Video is the exception to "only snapshots": the app's flutter_webrtc creates
renderers directly on the overlay engine's textures
(`features/overlay/overlay_video.dart`, patch in
[`third_party/`](../third_party/README.md)), and the overlay is only told the
texture ids.

Because the engine finds `overlayMain` by name in the library with `main`, the
integration tests must be run with `flutter drive`, not `flutter test`.

## Hotkeys on mouse buttons

A key is registered with the system as a global hotkey, which takes it from
every other program. No system registers a mouse button, so the runner only
watches the bound ones and reports each press (`watchMouseButtons` in
`overlay_channel.dart`): raw input on Windows, event monitors on macOS,
XInput 2 on X11. Wayland allows neither. `HotkeyBinder` decides what a press
means:

- The exact chord wins. Otherwise a button bound on its own fires whatever
  modifiers are held, because a game often has Shift or Ctrl down.
- The call's hotkeys are watched only during a call.
- One press reaches system-wide hotkeys, the app's own and push to talk alike.
  The settings name such a clash (`mouse_hotkey_clash.dart`).

## Two chats side by side

`features/shell/split_view.dart` holds the state, `split_chat_area.dart` draws
the panes and `pane_drag.dart` is the drag by a chat's header or a call's top
bar.

- **First pane (left):** follows the selected space and its open room. The room
  list, links, notifications and shortcuts open rooms here.
- **Second pane (right):** keeps its room until it is closed or moved. A room is
  never in both panes.
- **Active pane:** the side card and room search are about its room
  (`activeRoomIdProvider`). The keyboard goes with it: a pane that is left loses
  it, so nothing is typed into a chat that is not marked.
- **Opening a room from code:** go through `splitViewProvider` (`open`,
  `openFromList`, `showPlace`), not the selection providers. After a wait, pass
  `untouched()` as `takeFocus`, so the room does not interrupt someone typing.
- **Moving a chat** moves its `GlobalKey` too, which keeps unsent text, scroll
  position and a running recording.

## Chat windows (Windows, Linux)

A chat can open in a window of its own (`features/shell/chat_windows.dart`).
Unlike the overlay, that window has no engine of its own: the runner
(`windows/runner/chat_windows.cpp`, `linux/runner/chat_windows.cc`) adds a
second *view* to the app's engine, and the app draws into it through a `View`
anchored beside the main window's tree (`chat_window_views.dart`). So both
windows share one isolate, one client and one set of providers. Flutter's own
windowing API is still experimental; this uses only the multi-view support of
the embedders, which is stable. macOS is left out because its embedder enables
several views only through an internal call; there "Open in new window"
opens the room beside the current chat.

The room stays selected in the main window, which shows a note in its place
(`chat_in_window_note.dart`). Closing the window brings the chat back there.
Each room's window frame is kept in the account's own store, so it opens
where it was left. Before the main window closes on Windows, the runner asks
the app to close every chat window first, so that the engine's own quit
request still runs. The members card makes the window wider through the
runner, which remembers how much it added and leaves that out of the saved
frame. Which rooms had a window is kept in the same store, for the setting
that reopens them at the next start.

## First-start tour

`features/shell/floating/first_start_tour.dart` holds the whole tour.

- **Targets:** a widget a step explains is wrapped in `TourTarget`. The
  `TourLayer` over the shell finds it, puts the card beside it and leaves it
  lit in a mask over everything else. The shell brings out what a step needs:
  the dock for joining a space, the room card in portrait.
- **Nothing under the mask reacts** while the tour runs: clicks and hover stop
  at the mask, `ExcludeFocus` keeps the cards and the chat from taking the
  keyboard, and `AppShortcuts` swallows the app's hotkeys. Skip or Esc ends it.
  Incoming calls and dialogs are above the mask and keep working.

## Theme

Widgets never name a colour or size. They read roles through `context.colors`,
`context.metrics` and `context.text` (`theme/theme_context.dart`). Palettes are
in `theme/palettes.dart`, the only file with hex values. A theme is a file that
can be edited, exported and imported (`theme/theme_file.dart`); changing it
recolours the whole app on the next frame. Theme names are unique: naming a
theme refuses a taken name, importing and duplicating add a number.

Messages and the greeting on Home lie directly on the chat background, so
`ChatBackdropView` draws a light one under dark text (`AppPalette.hasDarkText`).
A picture whose brightness does not go with the text starts more faded, until
the dim slider is moved. A new built-in background needs both versions, and
`chat_background_test.dart` checks the contrast of the light ones.

## Updates

On Windows and macOS the app checks this repository's GitHub Releases
(`features/updates/update_controller.dart`). A download is installed only if
its hash is in `SHA256SUMS.txt` and that file carries a valid SSH signature
from the maintainer (`release_signature.dart`). How releases are made:
[`releasing.md`](releasing.md).

Settings › Updates shows the "Quick patch notes" of each release
(`patch_notes.dart`). Every check stores these lists, so a new version can show
its own right after the update and offline.

## CI

GitHub Actions in `.github/workflows/`:

- `dart.yml`: analyze, format, third-party notices check, unit tests
- `windows.yml`: build, installer and zip, and the integration tests on a real
  Windows desktop
- `macos.yml`: build and `.dmg`
- `web.yml`: the web build, see [`web.md`](web.md), and on `v*` tags its Docker image, see [`docker.md`](docker.md)
- `nix.yml`: Nix build with the locked inputs and against current nixpkgs
- `retry-unassigned.yml`: restarts macOS runs that never got a runner

## Further reading

- [`development.md`](development.md): setup, checks, house style, dependencies
- [`nix.md`](nix.md): the flake, the binary cache, how the package is built
- [`privacy.md`](privacy.md) and [`security.md`](security.md)
- [`releasing.md`](releasing.md) and [`releases.md`](releases.md)
- [`translating.md`](translating.md), [`preview-templates.md`](preview-templates.md)
