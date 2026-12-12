<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Notes

Notes that are expensive to rediscover.

Everything here records *why* the code is shaped the way it is: a quirk of the
Matrix protocol, a limitation in the SDK, a platform trap, or a decision that
looks arbitrary until you know what it was avoiding. It is not API
documentation - the code already says what it does. This file exists so that
whoever next touches one of these areas, very likely the author, does not have
to work the same thing out a second time.

Each section names where its code lives.

## Activity summary

Code lives in `lib/features/activity/`.

### The log exists because the SDK cannot answer the question

"What has been said recently, across every room" has no API. `Room.lastEvent`
gives exactly one event per room, and anything richer means opening a `Timeline`
per room — five live stream subscriptions each, for rooms nobody is looking at,
with decryption running behind them.

So `MessageActivityLog` accumulates the answer instead, from
`client.onTimelineEvent`, which is every room's timeline **after decryption**.
Three consequences worth knowing:

- **It starts nearly empty.** Seeding from each room's `lastEvent` costs nothing
  (the SDK already persists it for the room-list preview) and means a cold start
  is not blank, but it is one message per room. Everything else fills in as the
  app runs. That is what the opt-in backfill in settings is for.
- **It is not persisted, deliberately.** Writing it would put decrypted message
  bodies into `shared_preferences`. Re-asking the server is the better trade.
- **The record holds no names.** `MessageRecord` stores ids and a preview;
  display names and avatars are resolved when a row is drawn. Matrix loads room
  members lazily, so a message captured during the first sync usually knows its
  sender only as `@alice:example.org` — freezing that in would leave the summary
  showing raw ids for the rest of the session.

### The backfill filters server-side, which is what makes it cheap

Each room gets one `/messages` call carrying a filter with **`senders`** set to
the follow list, and `types` set to both `m.room.message` *and*
`m.room.encrypted`. Both types are needed: in an encrypted room the wire type is
the latter, so filtering on `m.room.message` alone comes back empty from exactly
the rooms most worth fetching. Because the server does the filtering, a limit of
20 events per room is spent entirely on people being followed rather than on the
room's general traffic.

Decryption is `Event.fromMatrixEvent` then `client.encryption.decryptRoomEvent`,
the same sequence `Room._refreshLastEvent` uses internally. History no megolm
session is held for comes back still typed `m.room.encrypted` and is dropped —
an undecryptable placeholder in a summary is worse than an absence, because
there is nothing to be done about it.

The run is **sequential**. Tens of `/messages` calls fired at once is how you
meet `M_LIMIT_EXCEEDED`; the user opted into a slower start, not into being
rate-limited. Per-room failures log and continue.

### Prefs are read once, not watched

`MessageActivityLog.build()` uses `ref.read` on the activity prefs rather than
`ref.watch`. Watching would tear the whole notifier down — subscription, records
and all — every time a toggle was flipped in settings, which is the one moment
somebody is definitely looking at the page. Live changes reach the feature
through the derived providers, which do watch.

### Something has to start it

The log is not auto-dispose, but a Riverpod provider is still built lazily on
first read. Without something reaching for it at start-up it would only begin
collecting when the page was first opened, and so be empty every time anyone
looked at it. `ActivityLogKeepAlive` is a zero-sized widget in the shell that
does this with `ref.listen`, not `ref.watch`: watching would rebuild the shell
on every message in every room, while listening still registers a real
subscription — which is what makes the provider rebuild when the client is
swapped on an account switch, and its `onDispose` fire to cancel the old stream.

### Scrolling to a message without a positioned-list package

The message list is a `ListView.builder` with no fixed extent, so there is no
offset to scroll to. `MessageList._reveal` does it in three steps: wait for the
timeline's first page (listener-driven, because opening a cold room takes a
second and frame-polling would burn a core to learn nothing), paginate until the
event is loaded (capped — a "recent" message is almost always on the first
page), then aim at `maxScrollExtent * index / items.length` and let
`Scrollable.ensureVisible` correct it once the real row exists.

The estimate is the builder delegate's own extrapolation from the children built
so far, which is exactly the average-row guess wanted here.

An event that is never found is **still highlighted**. The wash is what
identifies the message when the user scrolls to it themselves, and marking
nothing would make a failed jump indistinguishable from a jump to the wrong
place.

The highlight is accent-coloured and deliberately **not** the mention slots:
"someone said your name" and "this is the message you asked for" are different
facts, and sharing a colour would make every jump look like a mention.

### Unread counts come from the server, and only a receipt lowers them

`room.highlightCount` is not computed here — it is `unread_notifications.
highlight_count` off the sync, copied through by `RoomListItem.from`. The
homeserver lowers it when a read receipt moves past the events that raised it,
and at nothing else.

Nothing in this app sent one until now, which made every count **monotonic**.
Opening a room did nothing; a mention received once stayed badged until the same
account read that room in another client. `ReadReceiptSender` fixes that, with
two conditions that are the whole design:

- **At the newest end of the list.** Somebody scrolled up into history has not
  read what arrived underneath them.
- **The window is not hidden.** An unfocused but visible window still counts —
  on desktop that is a second monitor, which people do read — but a minimised or
  tray-ed one does not.

It also refuses to post a receipt for a room the server already considers read,
or the app would fire one on every room switch.

### A call ring is a doorbell that nobody withdraws

This is what put a red 1 on a room where nothing was said.

Starting a call sends **two** things. The membership state event is the one this
app reads. The other is a ring — `org.matrix.msc4075.rtc.notification`, an
ordinary timeline event carrying `m.mentions: {room: true}`. That mention is not
decoration: it makes the homeserver's `@room` push rule fire, which sets a
highlight tweak, which is a badge.

Three facts then conspire:

- **Leaving does not withdraw it.** Ending a call clears the *membership* to
  `{}`. The ring stays in the timeline for good.
- **Nothing rendered it.** `_isRenderable` in `message_grouping.dart` admitted
  `m.room.message` and seven state types. A ring is neither, so the badge
  counted an event the timeline refused to draw — a red 1 over an empty-looking
  room, with nothing on screen to explain it.
- **A ring has a lifetime.** MSC4075 has the sender state one; Element sends
  30 s. Past that it is describing something that already happened.

Two changes came out of that, and they are separate fixes to separate halves.

**The ring is now drawn**, as a system line — *"Alice started a call"*, with the
same green handset every other call affordance uses. The rule it establishes is
that **an event which can badge a room has to be visible in it**.

The call *membership* stays excluded, and that asymmetry is the point: it is
state, it changes on every join, leave and two-minute heartbeat, and drawing it
would bury the conversation under bookkeeping the room list already shows.
`isRenderableType` was split out of `_isRenderable` so both halves can be
pinned by a test without needing a `Room`, a `Client` and a database.

The wording is ours because the SDK has none for the type — it renders "Unknown
event org.matrix.msc4075.rtc.notification" — and, unlike a member event, the
body carries no actor, so the name is prefixed by hand. It deliberately does not
say *video* or *audio* call despite the ring carrying `m.call.intent`: in
captured traffic that field regularly contradicts the sender's own call
membership seconds later, so naming it would be confidently wrong about half the
time.

**The badge is now cleared** once the call is over, which is the rest of this
section.

`StaleRingSweeper` clears those. The delicate part is that a read receipt also
clears everything *before* the event it points at, so guessing is not an option
— which is why it asks **`/notifications`**, the one endpoint that says which
events actually produced each badge. `staleRingReceiptTarget` then refuses
unless it can prove the badge is only dead rings: nothing unread that is not a
ring, no ring still inside its lifetime, no live call in the room, and the
server's own highlight count no higher than the notifications it could see. Any
one of those failing leaves the room alone.

The receipt it sends is **private** (`m.read.private`). That clears our count
server-side, which is the point, while announcing nothing to the room —
broadcasting "read" for a doorbell nobody answered would be a claim about
messages that were never sent — and leaving `m.fully_read` where it was, so the
unread line in another client does not move.

It runs off the two clocks that already exist: the sync tick catches a call
*ending*, and the 30 second expiry tick catches a ring simply *aging out*, which
arrives as nothing at all because the caller may never have hung up. It
throttles itself to one request per 20 seconds and skips the network entirely
unless some room actually has a highlight, which is almost always.

### One timer, two questions

`voiceExpiryTickProvider` was written so a call membership could expire without
a sync arriving. "Spoke in the last 30 minutes" stops being true the same way —
silently, in a room producing no traffic — so the activity providers watch the
same 30 second sweep rather than adding a second timer. It remains the only
timer-driven provider in the app.

## Accounts and verification

Notes that are expensive to rediscover. Code lives in
`lib/features/accounts/` and `lib/features/settings/`.

### One live client, swapped — not several

`clientProvider` used to be a `ProviderScope` override, and its comment
explained that an override *cannot be rebuilt*, which is what stopped a second
`Client` from opening a second sqlite handle on the same file. Multi-account
made the client genuinely mutable, so that guarantee had to move rather than
disappear: `ActiveClientController` is now the only thing allowed to construct
or dispose a client, and the rule it enforces is that **no two live clients
share a storage key**.

Read sites did not change. `clientProvider` is still a `Provider<Client>`; it
just derives from the controller now. The one rule for callers is the one that
was always implied: `watch` it, never cache it.

### Each account owns a database, and that is where its session lives

Nothing stores an access token. The token is already inside each account's
`MatrixSdkDatabase`, so switching is `Client(storageKey).init()` and the
registry only has to remember which database belongs to whom, plus a cached
display name and avatar so a row can be drawn for an account whose client is
not running.

`matrix_bootstrap.dart` is the only place a storage key becomes a name on disk.
The key `default` maps to the original unsuffixed `matrix_client.sqlite`, which
is what adopts a pre-multi-account installation — the upgrade signs nobody out.
Keys are random rather than sequential so removing an account cannot make the
next one reuse a directory a slow teardown has not finished deleting.

### The order of an account switch is not arbitrary

`AccountActions.switchTo` leaves the call **first**, and awaits it. This cannot
be left to provider disposal: swapping the client rebuilds
`callControllerProvider`, and `LiveKitCallController.dispose` only fires
`unawaited(_teardown(...))` — which races the old client's teardown and loses,
leaving us advertised in a channel we are not in until the membership expires
hours later.

The new client is then built and initialised **before** the old one is
disposed, and only published once it is ready. Two clients coexist for a
moment, which is safe precisely because they are on different databases, and it
means a homeserver that is down leaves the user on the account they had rather
than on nothing.

Note `dispose()`, never `logout()`, when switching. `logout()` calls `clear()`,
which empties the store — switching away from an account would sign you out of
it.

`bootstrapProvider` deliberately watches the *boot* client rather than
`clientProvider`. A swapped-in client has already been initialised, and
re-entering `init()` on it throws `ClientInitPreconditionError` and drops the
whole app to its error screen.

### Verification is off unless `verificationMethods` is set

`KeyVerificationManager` returns early on **every** `m.key.verification.*`
to-device event while `Client.verificationMethods` is empty, which is its
default. Nothing logs anything; incoming requests simply never arrive. The
constructor in `matrix_bootstrap.dart` passes both `emoji` and `numbers`.

### `short_authentication_string` is an intersection, not a choice

This one silently made verification against Element impossible, and looked like
a bug in the protocol rather than in us.

Both sides send every SAS method they know. The SDK keeps the **intersection**
(`_calculatePossibleMethods`), so between two full clients emoji *and* decimal
are both agreed — and each end then independently decides which to draw. Both
derive from the same shared secret, so either is a complete check. Element
leads with emoji. We drew only digits. The result: two people staring at a
seven-emoji row and a twelve-digit number, unable to compare anything, with no
error anywhere because nothing was wrong.

So the dialog shows **one** code, chosen by a preference (Settings → Sessions &
Security → *Verification code*), defaulting to numbers — they are unambiguous
to read aloud, where emoji depend on two people naming the same picture the
same way. When the other end agreed to both, the dialog offers a one-click
switch, because that is the escape hatch for exactly this mismatch.

`resolveSasDisplay` is the rule, and the point of it is that **the preference
cannot override the protocol**: a method the peer never offered is not
renderable, so it falls back rather than showing an empty box. The in-dialog
switch is per-verification and is deliberately not written back — needing to
read someone's emoji once says nothing about which code is easier in general,
and a modal that silently rewrites a setting is a bad way to discover it
changed.

Emoji are rendered with their names underneath for the same reason Element
does: the glyphs differ per platform, and "rabbit" is comparable where two
drawings of a rabbit are not.

### The decimal SAS is twelve digits, and all of them are shown

`KeyVerification.sasNumbers` splits five shared bytes into three 13-bit values
and adds 1000, so it is always three numbers in 1000–9191 — twelve digits,
about 39 bits. There is no six-digit form of this; showing half the digits
would halve the strength of the comparison while looking identical.

We group them as **four groups of three**, Element groups them as three groups
of four. Same digits, read left to right. The dialog says so explicitly,
because a different-looking layout otherwise reads as a mismatch — and
"mismatch" is the one conclusion that must never be reached by accident.

`sas_digits.dart` asserts the input shape rather than regrouping blindly, so an
SDK change that produced something else fails loudly instead of rendering a
short code that still looks checkable.

### Why Element flags your messages: local verification signs nothing

This is the single most misleading thing in the whole feature, and it cost a
release to notice.

Element's per-message shield asks exactly one question: **is this device's key
signed by its owner's self-signing key?** It has not honoured legacy
device-to-device verification for years. So a session can be verified
everywhere in our UI and still be flagged in Element, because "verified" in our
store and "trusted" by everyone else are unrelated facts.

The SDK is explicit about it. `verifyKeysSAS` marks keys with
`setVerified(true, false)` — signing disabled, commented *"we don't want to
sign the keys juuuust yet"* — and publishes a signature only if
`crossSigning.isCached()`. Worse, `Client.isUnknownSession` is literally
`deviceKeys[deviceID]?.signed != true`, so an unsigned session makes the SDK
*skip its own `askSSSS` step* and jump to `done`. The result was a dialog
reporting success while nothing left the machine.

Two consequences are baked into the code now:

- `EncryptionStatus.ownDeviceSigned` is the field that answers "why does
  Element warn about me", and the sessions pane leads with it.
- The verification dialog resolves `signedWithAccountKeys()` before claiming
  anything, and says *"Verified on this device only"* when that is the truth.

### Setting cross-signing up is what makes the client standalone

An account that has only ever used this app has no cross-signing identity at
all, so there is nothing to unlock — it has to be created. `EncryptionSetup`
covers both directions:

- **`createRecovery`** drives the SDK's `Bootstrap` state machine: create a
  recovery key, create the three cross-signing keys, publish them, sign this
  device, turn on the message-key backup. Returns the recovery key, which is
  derived from a private key living only in memory — hence the dialog showing
  it once behind a confirmation checkbox.
- **`signInWithRecoveryKey`** is `crossSigning.selfSign`, for an identity that
  already exists. It unlocks secret storage, caches the keys, and signs *this
  device* with the self-signing key. That signature is the whole fix.

Two things about `Bootstrap` that are not obvious:

- **It hangs without a UIA listener.** Uploading cross-signing keys goes
  through `uiaRequestBackground`, which publishes to `client.onUiaRequest` and
  then waits forever. `_handleUia` answers the password stage; without it there
  is no error, no timeout, and nothing on screen to say why.
- **It never wipes.** Every `askWipe*` state is answered with `false`, and
  `askBadSsss` is turned into an error rather than accepted. Secret storage can
  hold a message-key backup belonging to sessions we know nothing about, and
  overwriting it is not recoverable — not a decision to take inside a wizard.

`enableDehydratedDevices` defaults to false, so the `dehydratedDeviceSetup`
call the bootstrap makes outside its own try/catch is a no-op for us. Worth
knowing before turning that flag on.

### `Size.fromHeight` is an infinite minimum *width*

`FilledButton`'s theme carried `minimumSize: Size.fromHeight(44)`, which reads
as "44 tall" and means `Size(double.infinity, 44)`.

It survived unnoticed for two stages because every button in the app lived in a
`Column(crossAxisAlignment: stretch)`, which hands down a tight width that
clamps the infinity away. The first button placed in a **`Row`** broke: a Row
lays out non-flex children with unbounded main-axis constraints, nothing clamps
it, and layout throws `BoxConstraints forces an infinite width`.

The symptom looks nothing like a button problem. Layout aborts for the whole
subtree, so the pane is never laid out and never painted — a **blank screen**,
followed by a cascade of `RenderBox was not laid out`, `Cannot hit test a render
box with no size`, and mouse-tracker assertions as hit tests walk into
unsized boxes. It presented as "the Sessions tab renders blank", and it looked
intermittent only because that pane draws a spinner (no Row of buttons) until
`encryptionStatusProvider` resolves: the first open laid out fine, the second
had real content and died.

`test/theme/button_theme_test.dart` pins all three cases — a button in a Row, a
button in dialog actions, and the stretched Column that still has to produce a
full-width login button.

### The sync tick must not gate an async provider

`matrixTickProvider` fires every few hundred milliseconds while syncing. Its own
doc says everything else should be a synchronous snapshot derived from `client`
plus a watch on that counter — and every provider in the app follows it except
where this was got wrong once.

Making an **async** provider watch the tick means it is thrown back to
`AsyncLoading` several times a second. Anything rendering it with
`when(loading: …)` then shows a spinner essentially forever. The failure is
delayed and looks unrelated: the pane is correct on first open, because the
provider has just resolved, and blank on every open after, because by then the
tick has moved. That is what made the sessions pane appear to "render blank
after switching tabs".

`sessionsProvider` is therefore a plain `Provider<AsyncValue<…>>` that maps
`deviceListProvider`'s value; only a real `/devices` re-fetch can show a loading
state. `encryptionStatusProvider` has to stay async — `isCached()` awaits — so
it is read with `skipLoadingOnReload: true`.

### Only the requester may send the start

The most expensive bug in this feature, because everything reports success
while the two people are looking at different codes.

The SAS bytes come from an HKDF info string that names the **start** sender
first:

```
MATRIX_KEY_VERIFICATION_SAS|<starter>|<accepter>|<transaction id>
```

The SDK decides that order from `KeyVerification.startedVerification` — which
it sets in `sendRequest()`. So the flag actually means *"we sent the
request"*, and it is only the same thing as *"we sent the start"* when the
requester is also the starter.

Accepting a request and then sending a start breaks precisely that.
`acceptVerification()` leaves us in `askChoice`, and auto-continuing from there
sends a second start — the requester has already sent one. The SDK resolves the
glare by sorting `userId|deviceId` and letting the smaller win. If **our** start
wins we are the starter while the flag still says we are not, so we build the
info string in the opposite order to the other client:

- different SAS bytes → different emoji **and** different digits,
- the MAC at the end fails,
- Element reports *"Your messages are not secure — one of the following may be
  compromised"*, naming the homeserver and the network.

Whether it happens at all depends on how two device ids sort, which is what made
it look intermittent and environmental rather than like a bug in us.

So `_advance` returns early at `askChoice` unless `startedVerification` is true.
That is not a deadlock: with QR unadvertised, `isQrSupported` is false and the
SDK sends the start straight from its own ready handler, without asking the app.
The requester always starts; the accepter always waits. All four combinations of
(who started) × (which client) then agree.

### The states with exactly one sensible answer, and the one without

`askChoice` is auto-answered only on the requesting side, for the reason above.
QR is not advertised, so SAS is the only possibility and there is nothing to put
in front of the user.

`askSSSS` is deliberately **not** auto-answered any more. It used to call
`openSSSS(skip: true)`, which is what produced a green tick here and a warning
in Element with no way to connect the two. It is now a question — enter the
recovery key, or continue knowing the result is local-only.

The SDK calls `onUpdate` again from inside the very calls `_advance` makes, so
it tracks which state it last acted on — without that the auto-continue
re-enters itself and sends the same start event repeatedly. `EncryptionSetup`
guards its `Bootstrap` driver the same way, for the same reason.

## On-device encryption

Notes that are expensive to rediscover. Code lives in `lib/core/storage/`,
`lib/features/settings/device_encryption.dart` and
`lib/features/auth/unlock_screen.dart`.

### The cipher is a build-time choice, made in pubspec.yaml

`package:sqlite3` version 3.x uses Dart build hooks to bundle a SQLite with the
app, and it will bundle a *different* one on request:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc
```

That swaps stock SQLite for the SQLite3 Multiple Ciphers build — the same
SQLite plus page-level encryption behind `PRAGMA key`. It is a drop-in: with no
key set it reads and writes ordinary SQLite files, so an installation that never
turns encryption on is unaffected, and the Windows bundle simply ships
`sqlite3mc.dll` where it used to ship `sqlite3.dll`.

Worth knowing because the TODO this came from assumed the opposite. It read
"SQLCipher on desktop means shipping a SQLCipher-enabled sqlite3 in place of the
stock `sqlite3.dll`", and costed the feature accordingly. That was true of
`sqlcipher_flutter_libs`, which is now marked end-of-life with the note "update
to version 3.x of package:sqlite3 instead". The four lines above are the whole
of what it replaced.

On Nix the sandbox cannot download, so the package builds the same library from
source and points the hook at it — see "The store cipher on Nix" in
[NIX-PACKAGING.md](NIX-PACKAGING.md).

### The file is the source of truth, not a preference

Nothing records "encryption is on". `main()` reads the first fifteen bytes of
the store and asks whether they are `SQLite format 3`; an encrypted database has
ciphertext there instead.

A flag in `shared_preferences` would have been easier and is the obvious design,
which is why it is worth saying why it was rejected. The flag and the disk can
disagree, and both directions are bad: a flag reading "off" against an encrypted
file gives an app that will not open a store it holds the key for, and a flag
reading "on" against a plain file gives an app that believes it is encrypting
when it is not. Neither is reachable if nothing but the file is ever consulted.

At runtime the same principle: `devicePassphraseProvider` holds the passphrase
or null, and "is it encrypted" is `!= null`. There is one fact, in one place.

### sqflite's database cache turns one typo into a lockout

`openStore` passes `singleInstance: false`, and that is not a stylistic choice.

sqflite caches open databases by path. A *failed* open leaves a broken entry in
that cache, so after one wrong passphrase the **correct** one fails too, for the
rest of the process. On a lock screen — the one screen guaranteed to be tried
more than once — that is a bug nobody could diagnose from a report: it presents
as the right passphrase having stopped working, and restarting the app fixes it.

Verified both ways in `test/storage/store_cipher_test.dart` ("a wrong attempt
does not spoil the next, correct one") and again through the UI in
`test/auth/unlock_screen_test.dart`. The invariant the cache would otherwise
have provided — never two handles on one file — is not lost, because
`ActiveClientController` already guarantees no two live clients share a storage
key.

### The passphrase is interpolated into SQL, so it is escaped

`PRAGMA key` takes no bound parameters. The passphrase goes into the statement
as a string literal, which means an apostrophe in it is a syntax error at best
and a truncated key at worst — and an apostrophe is exactly what a passphrase
somebody chose contains. `_sqlLiteral` doubles them.

The SDK ships a `SQfLiteEncryptionHelper` that does the same job and does *not*
do this; it also insists on `PRAGMA cipher_version`, which SQLite3 Multiple
Ciphers answers with an empty result, so it would throw on a perfectly good
library. Hence our own.

### The launch calls `runApp` twice, and the two roots need different keys

A locked start has to show a screen before it has a client, because the
passphrase is what opens the database the client is built from. So `main()`
runs the lock screen as an app of its own and then calls `runApp` again with
the real one.

The second call does **not** start a fresh tree. Flutter reconciles the new
root against the old one, and two `ProviderScope`s of the same type and key are
"the same widget, updated" — so Riverpod sees the override count go from one
(the preferences) to four (plus the client, the passphrase and whether
encryption is available) and aborts:

```
Tried to change the number of overrides. This is not allowed —
overrides cannot be removed/added, they can only be updated.
```

A red screen, immediately after a correct passphrase, which reads as the
unlocking having failed. `kUnlockScopeKey` and `kAppScopeKey` in `app.dart` are
what make the second `runApp` replace the first scope rather than update it.
They exist for nothing else and must stay different;
`test/auth/launch_sequence_test.dart` pumps the two real roots in order and
fails with that exact assertion if they ever match.

### Re-keying happens under the live connection

`PRAGMA rekey` rewrites the database in place through a connection that stays
open, so turning encryption on does not close the store, dispose the client or
rebuild the app around it. The SDK keeps using the same handle and never
notices.

That is what makes the settings toggle a toggle rather than a restart, and it is
why `HardlineStore` exposes its `connection`. Accounts that are *not* live have
no open handle, so they are opened, re-keyed and closed one at a time — and
because a half-applied change would not surface until somebody switched to one
of the accounts left behind, a run that fails part-way rolls the finished ones
back.

### The attachment cache moved into the database

The SDK's `DatabaseFileStorage` writes every downloaded attachment, avatar and
thumbnail into a directory as a plain file — decrypted, since holding the
plaintext is the point of a cache. Beside an encrypted database that is the
whole hole: the message saying "here is the photo" unreadable, the photo itself
sitting in a folder.

`HardlineStore` overrides the four file methods and keeps them in a
`hardline_files` table in the same sqlite file. One key covers everything, by
construction rather than by a second mechanism kept in step with the first.

It is unconditional rather than switched on with encryption. Two storage
layouts would mean a migration in each direction and a bug class where the cache
is wherever the other mode is not looking, and the directory buys nothing when
encryption is off. Installations upgrading from before this have their old
`matrix\files\` directory deleted on first launch; nothing is lost, because
every byte in it is a copy of something the homeserver still has.

Two details the SDK forces:

- `supportsFileStoring` has to be overridden. The mixin derives it from
  `fileStorageLocation`, which this store does not set, and answering "no" would
  turn every avatar into a fresh download.
- `clear()` and `clearCache()` have to be extended. `BoxCollection` only empties
  the tables it created itself, so without this a sign-out would leave every
  cached photo behind — the exact leftover `deleteAccountStorage` exists to
  sweep up.
- **The table has to be created before `MatrixSdkDatabase.open()`, not after.**
  Extending `clearCache()` is what makes the order matter: `open()` runs the
  SDK's own schema migration when the stored version is behind, and the default
  migration ends in `clearCache()` — which now reaches for a table that would
  not exist yet.

  Creating it afterwards works perfectly, for years, and then the app stops
  starting on the day some future `matrix` release bumps
  `MatrixSdkDatabase.version`. Nothing in this repository would have changed;
  the failure arrives with a dependency bump and looks like it came from the
  SDK. `test/storage/hardline_store_test.dart` writes an older version into
  `box_client` and reopens, which is the only way to see it before then.

### Why a passphrase and not the OS keystore

DPAPI on Windows and libsecret on Linux would make this invisible and
unlosable, and were deliberately not built. A keystore is only as strong as the
OS account, which is most of what the feature is defending against, and it would
add a native plugin to two platforms to buy that. A passphrase is the option
that actually delivers what the settings pane claims.

If one is ever added it belongs *beside* the passphrase, labelled as the weaker
choice, and never as a silent default.

## File attachments

Notes that are expensive to rediscover. Code lives in
`lib/features/chat/attachments/`.

### `Room.sendFileEvent`, never `Client.uploadContent`

`uploadContent` uploads **plaintext**. In an encrypted room that ships the file
to the server unprotected, with no error and nothing downstream able to tell.
The SDK's own doc says to use `sendFileEvent` for end-to-end encryption.

`sendFileEvent` also supplies, for free: the local echo, `fileSendingStatus`,
thumbnail generation with separate thumbnail encryption, the `m.upload.size`
pre-check, a retrying upload loop, the cache write that makes
`Event.sendAgain()` work later, and the `EventStatus.error` transition. All of
it arrives through the timeline's existing `onChange → notifyListeners` path,
so the feature added no new state plumbing to `TimelineController`.

### Captions are MSC2530, and the SDK does not expose them directly

`filename` holds the real name, `body` holds the caption when the two differ.
`sendFileEvent` spreads `extraContent` **last** into the event content, so
`extraContent: {'body': caption}` overrides the body while leaving `filename`
intact — exactly the right shape without hand-building content (which would
also mean reimplementing the encrypted-file block).

A caption belongs to *one* file. With several attachments the text is sent as
its own message ahead of them; putting it on the first would make Element render
it as a label for whichever image happened to lead.

### Classification ignores `hasAttachment`

`attachmentKindOf` deliberately switches on msgtype alone. The local echo that
`sendFileEvent` injects has neither `url` nor `file` until the upload finishes,
so gating on `hasAttachment` would render our own image as the text "sent a
picture" for a second and then pop into a thumbnail.

### Encrypted attachments cannot use `Image.network`

`Event.getAttachmentUri()` returns null for an encrypted attachment — the bytes
on the server are ciphertext. That null is the whole branch: when it comes back,
`downloadAndDecryptAttachment()` handles the download, decryption and caching.
One caveat: passing `getThumbnail: true` **throws** when no thumbnail exists,
hence `getThumbnail: event.hasThumbnail`.

### No byte-level upload progress exists

`FileSendingStatus` is a three-value enum (`generatingThumbnail`, `encrypting`,
`uploading`) and neither `sendFileEvent` nor `uploadContent` takes a progress
callback. The UI is indeterminate on purpose; a percentage would be invented.

### Videos we send have no poster frame

`Client.customVideoThumbnailGenerator` is not set and the SDK has no built-in
one, so our own videos render as a placeholder with a play glyph. Videos from
Element carry a thumbnail and do show one. Fixing this means a video decoding
dependency.

### Paste owns `PasteTextIntent`

Intercepting Ctrl+V in a `Focus.onKeyEvent` cannot work: the handler must answer
synchronously and every clipboard read is async. Overriding `PasteTextIntent`
instead also catches the context menu's *Paste* and Shift+Insert, and delegates
back to `EditableText` through `callingAction` when the clipboard holds no
attachment — so selection replacement and undo history stay the framework's job.
The cost is one clipboard round trip on every ordinary text paste.

Regression surface worth re-testing after touching `message_composer.dart`:
paste with a mid-word caret, paste over a selection, the context menu, and
Shift+Insert.

### Drafts are per room, text is not

Attachments staged in one room survive switching away and back, because
`AttachmentDrafts` is a non-autoDispose provider keyed by room id. Typed *text*
is still global — `MessageComposer` carries no `ValueKey(roomId)`, so its state
is reused across rooms. That predates this feature and is left alone
deliberately: adding the key would newly discard typed text on every switch.

### The `device_info_plus` override

`super_native_extensions` caps `device_info_plus` below 12.0.0 while
`livekit_client` requires `^12.3.0`. Without the override in `pubspec.yaml` pub
does **not** fail — it silently backtracks `super_*` to 0.1.x, a three-year-old
release with a different API. See the comment there for why overriding is safe.

If that ever stops being true, the three `attachment_*_source.dart` files are
the only ones that import an input package; `desktop_drop` + `pasteboard` is a
two-file swap. The cost of that route is no iOS support and no virtual files
(an attachment dragged straight out of Outlook or a zip viewer has no path).

## Custom themes

Settings → Appearance holds a **library** of themes. Each one is a name, a
value for every colour slot, and a **shape** (corners, card background,
avatars). A theme of your own can be applied, renamed, edited, duplicated,
exported to a file, or deleted.

The three built-in themes are **fixed**: they can be applied, duplicated and
exported, never renamed, edited or deleted — colours and shape alike. To change
one, duplicate it. A library saved by an earlier build, when built-ins were
editable, is fixed up on load: an edited built-in becomes a theme of the user's
own right below the original ("Flight Deck (edited)", or its new name if it
was renamed), the original comes back as shipped, and if the edited one was
selected the selection moves with it. A deleted built-in comes back.

### Inherited slots

The four card and menu slots (`cardSurface`, `cardBorder`, `menuSurface`,
`menuHighlight`) are *inherited*: they have no value of their own until
somebody sets one, and follow other slots until then (`ColorSlot.inherited`
says which). A theme made before cards existed therefore gets cards that match
it, and a theme whose accent changes gets a menu highlight that follows.
Built-in palettes leave them out on purpose. The colour editor offers "Follow …
again" on an inherited slot that has a colour of its own.

### The file format

An exported theme is UTF-8 JSON named `<theme name>.theme.json`. It ends in
`.json` because it *is* JSON: hand-editing one should get syntax highlighting
for free.

```json
{
  "format": "hardline.theme",
  "version": 1,
  "name": "Midnight",
  "colors": {
    "spaceRail": "#FF0A0A0B",
    "roomSidebar": "#FF101012",
    "timelineBackground": "#FF151517",
    "accent": "#FFFF7A18"
  },
  "avatarPalette": ["#FFFF7A18", "#FF4FC3F7"],
  "shape": {
    "corners": "squircle",
    "cardRadius": 18,
    "avatars": "round",
    "cardBackground": "blur",
    "callBackground": "noChange",
    "translucency": 0.28
  }
}
```

| Field | Meaning |
|---|---|
| `format` | Always `hardline.theme`. Files written by earlier builds say `matrix_client.theme` and are still accepted; anything else is refused. |
| `version` | Format version, currently `1`. A higher number is refused. |
| `name` | The theme's name. Trimmed, and capped at 60 characters. |
| `colors` | Slot name → `#AARRGGBB`. The slot names are the constants in `ColorSlot`; an export writes all of them, in that order, except an inherited slot nobody set, which is left out so it keeps following. The three slots renamed in the redesign (`serverRail`, `channelSidebar`, `chatBackground`) are still read under their old names. |
| `avatarPalette` | The ramp used for users with no profile picture. Optional. |
| `shape` | Optional. `corners` (`squircle` or `circular`), `cardRadius` (0–28), `avatars` (`round`, `squircle`, `roundedSquare`), `cardBackground` (`blur`, `translucent`, `solid`), `callBackground` (`noChange`, `translucent`, `solid`), `translucency` (0–0.6). Missing or unreadable fields take the default; a file without the block gets the standard shape. Older builds ignore the block. |

Colours are written `#AARRGGBB` and read as either `#AARRGGBB` or `#RRGGBB`,
where the short form is taken as fully opaque. Alpha is always *written*,
because a handful of slots (`scrim`, `dropOverlay`, `voiceParticipantRow`) are
deliberately translucent and would import as solid blocks without it.

### Reading is deliberately forgiving

A file that declares itself a theme is read as far as it can be:

- **An unknown slot is ignored.** A theme written by a later version of the app
  can name slots this build has never heard of.
- **A missing slot is filled from the built-in dark palette**, except an
  inherited one, which follows its parents instead. A hand-written
  file listing four colours is a valid theme; the alternative is refusing
  somebody's work over a slot that was added after they saved it.
- **A single unparseable colour costs only that colour**, and is filled the same
  way.

What is *not* forgiven is identity: a file without the right `format`, without a
readable `version`, or without a `colors` object is refused outright, with a
sentence explaining which. Without that check any JSON object with a `colors`
key would silently become a theme.

### The file carries no id

Ids are local to an installation. Importing mints a fresh one, so an import can
never overwrite a theme already in the library — importing the same file twice
gives two entries, which is visible and undoable, rather than a silent
replacement. Name collisions are disambiguated (`Midnight (2)`) for the same
reason.

### What a theme is not

`tooltipDelay` is a setting, not a colour, and stays out of the file. The avatar
ramp *is* carried through export, import and duplication, but has no editor —
the colour grid renders `ColorSlot.all`, and the ramp is a list rather than a
slot. Anyone who wants to change it can edit an exported file and import it
back.

### Where the code lives

- `theme_entry.dart` — one theme, and the library's state. Storage shape only.
- `theme_file.dart` — the format above, as a pure codec. No `dart:io`, which is
  what lets every rule here be tested by handing a string to `decodeThemeFile`.
- `theme_file_io.dart` — the save/open dialogs and the disk. Isolates
  `file_selector` the way `attachment_picker_source.dart` does.
- `theme_library.dart` — the `Notifier` that owns the stored list.

Export is deliberately not a method on the library: it neither reads nor writes
the stored list, it serialises one entry the caller already has.

### The upgrade path from per-slot overrides

Before the library, colours were customised as a sparse patch over whichever
preset was selected — `AppThemeState.overrides`. Editing now happens *in* a
theme, so what is on screen is exactly what an export writes out, and nothing
writes to that field any more.

It is still read and still applied, so an installation that upgrades looks
identical to how it did. The appearance pane shows a one-time card offering to
save the patch as a theme of its own or to discard it, and after that it stays
empty forever. Removing the field outright would have silently reverted those
users' colours on first launch.

## Voice architecture

Notes that are expensive to rediscover.

### MatrixRTC, not the SDK's group calls

The `matrix` Dart SDK ships a VoIP layer, and it is **not usable here**. It
reads and writes `com.famedly.call.member`, a Famedly-only event type that no
Element client understands. Element Call uses `org.matrix.msc3401.call.member`.
The two never see each other.

So this app bypasses the SDK's VoIP layer entirely and speaks MatrixRTC
directly. See `matrix_rtc_membership.dart`.

Consequences worth knowing:

- **Leaving a call is an empty state event, not a redaction.** Most membership
  events in a synced room are `{}` tombstones from people who left. Anything
  that treats "has a state event" as "is in the call" will list everyone who was
  ever in one.
- The state key is `_{userId}_{deviceId}_m.call` (MSC3757 per-device keys).
- `importantStateEvents` in `matrix_bootstrap.dart` must list the membership
  type, or the SDK drops it for any room whose timeline was never opened — and
  the participant list is then permanently empty for exactly the rooms the user
  has not clicked into.

### The LiveKit room name is a hash

`lk-jwt-service` derives it as `SHA256(json([matrixRoomId, slotId]))`. The slot
is the literal string **`m.call#ROOM`** (`kMatrixRtcSlotId`), which is what the
legacy `/sfu/get` endpoint hardcodes. Sending the obvious-looking `m.call`
produces a different hash and lands you alone in an empty room — while the
token, the connection and the publication all report success. Symptom: nobody
hears anybody, and other clients show "waiting for media".

`/sfu/get` is therefore tried **before** `/get_token`, despite being deprecated:
it also assigns the plain-text identity `@user:server:DEVICEID` that Element
matches against Matrix memberships, where `/get_token` uses a hash.

### Device selection is not optional

`livekit_client` does not follow the operating system's default device. Its
`Hardware` singleton picks `devices.firstWhereOrNull(...)` — literally the first
enumerated entry, which on a machine with a virtual audio cable installed is
usually the cable.

Two separate mechanisms are needed, and using only one is a silent half-failure:

- **Output** — `Hardware.selectAudioOutput()`.
- **Input** — `AudioCaptureOptions(deviceId: …)` passed when the track is
  created. `Hardware.selectAudioInput()` alone is *not* enough: capture comes
  from `getUserMedia` constraints, so without a `deviceId` there is no
  constraint and the platform default wins.

### Switching the microphone mid-call is `setDeviceId`, not mute/unmute

`applyAudioDevices` used to swap devices by calling
`setMicrophoneEnabled(false)` then `setMicrophoneEnabled(true,
audioCaptureOptions: …)`. Reading what livekit_client does with that when a
publication already exists (`participant/local.dart`, `setSourceEnabled`) turns
up two problems rather than one:

- `false` is `publication.mute(stopOnMute: true)` — it **signals mute to the
  SFU**, so every remote peer watched us go muted and back for a change they
  should never have noticed.
- **`audioCaptureOptions` is ignored on that path.** It is read only for
  `stopAudioCaptureOnMute`; the unmute calls `restartTrack()` with the options
  the track already holds. So the `deviceId` constraint never arrived and the
  switch **did not actually work** — capture stayed on the old microphone.
  `Hardware.selectAudioInput` moved the native ADM's recording index, but
  libwebrtc applies that at `InitRecording`, not to a capture already running,
  so the settings dialog and the audio disagreed with nothing logging anything.

`LocalAudioTrack.setDeviceId()` is the API for this. It updates `currentOptions`
and restarts the track in place — `replaceTrack` on the existing sender, so the
publication, its sid and its frame cryptor all survive and nothing renegotiates.
The remaining gap is one `getUserMedia`, which is unavoidable: the device cannot
be changed under a live capture.

Two behaviours fall out of it for free, which is why there is no longer a
`republish` flag or any special-casing at the call sites:

- It **no-ops when the id is unchanged**, so changing the *output* device no
  longer disturbs the microphone.
- While **muted** it records the choice without opening the hardware, and
  `unmute()` restarts from it. Picking a microphone while muted now works.

For the same reason, `setMicMuted` passes no `audioCaptureOptions` — it would
be dead there too.

### A hard kill needs the server to withdraw the membership

Leaving a call is a client writing `{}` over its own membership. Every exit that
runs no Dart code — Task Manager, a crash, a power cut — therefore leaves us
advertised in a channel we are not in until `expires`, which is hours. The
`AppLifecycleListener` in `call_controller_provider.dart` covers only the
graceful close.

Two mechanisms, because neither is sufficient alone:

- **MSC4140 delayed events** (`delayed_leave.dart`). The `{}` write is scheduled
  on the homeserver at join time with a 20 s delay and its timer pushed back
  every 5 s. While we are alive it never fires; the moment we stop, it does.
  That inverts the failure mode — the *absence* of a client is now what removes
  us. Restarts are POSTs to the delayed-events endpoint, not room events, so
  unlike the membership itself they add nothing to the timeline.
- **A sweep** (`stale_membership_sweeper.dart`), for every homeserver that does
  not offer the above. It enforces one invariant off the sync tick: *if we are
  not in a call in room X, our device must not hold a live membership there.*

Three things are load-bearing:

- **Orphans are cancelled before a new withdrawal is scheduled.** A run that was
  killed leaves its withdrawal pending; rejoining inside the delay window would
  let it fire a few seconds later and clear the membership just published —
  vanishing from a channel while sitting in the call. (The SDK's own version of
  this loop in `famedly_call_extension.dart` never passes `from` when
  paginating, so do not copy it verbatim.)
- **Disarm happens before `_clearMembership`, not after.** Same reason in the
  other direction.
- **The sweep only touches our own user *and* our own device id**, and only
  while the controller is completely idle. `join()` publishes the membership
  before the status reaches `connected`, so a sweep in that window would clear
  a call being joined; another device of the same user may legitimately be in
  the call, which is what MSC3757 per-device state keys are for.

Synapse advertises `org.matrix.msc4140` **only when `max_event_delay_duration`
is set** in `homeserver.yaml` (e.g. `24h`). Unset, the delayed-leave half is
inert — it logs once and returns — and the sweep is what covers this.

### Audio state has one owner

Deafen, per-user local mute and per-user volume are three inputs to one track.
No code path touches a remote track directly; everything changes an input and
calls `_reapplyAudioState()`, which recomputes from all three. This is why
undeafening does not un-mute someone who was individually muted.

It re-runs on every `TrackSubscribedEvent`, which is what makes volumes survive
a peer rejoining — a new track arrives at gain 1.0 and LiveKit carries nothing
across.

Volume is stored **per device**, local mute **per person**: a gain calibrates
one microphone, while muting is a statement about a human.

That has a price, and it is not fixable rather than unfixed. **A Matrix device
id changes on every logout and login**, so somebody who signs out and back in
comes back as a device nobody has ever set a volume for, and the gain you
calibrated for their headset is gone. There is nothing better to key on: the
LiveKit identity carries `@user:server:DEVICEID` and that is the whole of what
we know about the far end, so the only alternative is per-person volume — which
is the wrong unit, because the point of the setting is that one person's laptop
microphone and their desk microphone need different gains.

Switching *accounts* does **not** lose them, and the difference is worth
knowing: an account switch restores a session from that account's own database
rather than re-authenticating, so the device id survives. Only an actual
logout/login cycle — theirs, not yours — resets it.

### Media encryption

LiveKit encrypts frames; Matrix is only the transport that gets the keys to the
right devices. Every participant invents their own 16-byte key, sends it to the
others as an encrypted `io.element.call.encryption_keys` to-device event, and
feeds keys they receive into LiveKit's frame cryptor. See
`call_encryption_manager.dart`.

Two things in here were expensive to find, because **both fail silently**: keys
arrive, indices and identities are right, both ends report `AES-GCM`, and no log
anywhere says anything is wrong.

- **The derivation must be HKDF, not PBKDF2.** The 16 bytes exchanged are only
  key *material*; the AES key is derived from them. LiveKit's web SDK imports
  raw bytes as HKDF material (`createKeyMaterialFromBuffer`) and Element Call
  sets its keys from raw bytes, so it derives with HKDF — while the native
  default is PBKDF2. Same material, different key, nothing decodes.
  `BaseKeyProvider.create()` does not expose the setting at all, which is why
  `createMatrixRtcKeyProvider()` builds `KeyProviderOptions` by hand.
- **A rotated key must be pushed to the running sender.** `E2EEManager` reads
  the key index exactly once, in `_addRtpSender` when a track is published.
  Rotating afterwards stores and distributes the new key while the sender keeps
  encrypting with the old index. Receivers are unaffected — they read the index
  from each frame header — so the symptom is one-directional: you hear everyone,
  nobody hears you.

Everything else:

- Enabled **only when the Matrix room is encrypted**, because everyone else
  follows the same rule — encrypting unilaterally would make us undecodable.
- `keyRingSize` is 255, not the default 16: indices count modulo 256, so a small
  ring makes index 17 overwrite index 1 after enough rotations. (Element passes
  256 to the web SDK; the native implementation documents 1–255.)
- The key is stored under the **LiveKit identity**, while `member.id` in the
  event is our **membershipID**. Identical strings today, different concepts —
  keeping them apart is what stops a future identity change from breaking this
  silently.
- A new key is generated on join and whenever somebody leaves; a mid-call joiner
  is sent the *current* key instead of forcing a rotation. Element additionally
  rotates on join once a grace period has passed. The security-relevant half — a
  departing participant losing access to later media — is implemented, and since
  media is never recorded, a joiner receiving the current key gains nothing
  retroactively.
- Membership changes are coalesced for two seconds before being believed. A
  rejoin is a withdrawal immediately followed by a publish, and participants
  republish as an expiry heartbeat; reacting per event sees people "leave" in
  the gaps. Every spurious rotation costs the whole call five seconds of
  silence.
- The LiveKit identity and the MatrixRTC `memberId` are the same string
  (`@user:server:DEVICEID`), so a key arriving for a member id is handed to
  LiveKit unchanged. This is why the legacy token endpoint matters: its
  plain-text identity is what makes the two line up.
- A received key is only accepted if the claimed member id belongs to the actual
  sender. Without that check any room member could hand us a key attributed to
  someone else and have their stream decoded as that person.
- A rotated key is published ~5 s before it is used. Switching to a key still in
  flight would cut everyone off until it arrived. The first key of a call is
  used as soon as it is sent, as matrix-js-sdk's `RTCEncryptionManager` does:
  nobody can decode us before they have it anyway, and decryption never gives
  up, so audio starts the moment it lands.
- Keys are never sent to a device whose keys we do not have — such a recipient
  is skipped, not fallen back to plaintext.

### Power levels gate joining

Joining writes `org.matrix.msc3401.call.member`, so it needs permission for that
state event. A fresh Synapse room has `state_default: 50`, making calls
moderator-only until someone adds an `events` entry. `voice_joinability.dart`
classifies this up front so the UI can explain it, and lowering the level
happens only after an explicit confirmation — it is permanent, room-wide and
visible to everyone.

Note room version 12 gives creators implicit power with no entry in `users`.

### The SFU's idea of "speaking" was too blunt to use

`Room.activeSpeakers` and `Participant.isSpeaking` are the obvious source, and
the first version used them. They do not work well enough: the SFU decides who
counts as active against a threshold configured on the server, no client can
reach it, and in practice it only trips for somebody talking loudly. Ordinary
speech left the ring dark. It also reports a couple of times a second, which is
sluggish for something meant to track a conversation.

So `ActiveSpeakersChangedEvent` is **deliberately not listened to at all**, and
levels are measured on this machine instead. `audio_level_sampler.dart` polls
WebRTC's own statistics every 100ms:

- **Remotely**, `inbound-rtp.totalAudioEnergy` over `totalSamplesDuration`,
  polled every other tick. Both accumulate, so the RMS across a tick is
  `sqrt(Δenergy / Δduration)`. Cumulative counters are used rather than an
  instantaneous reading precisely because they *cannot miss a burst between
  two polls* — everything that arrived since the last look is in the total.
- **Locally**, not from statistics at all, but from `MicTap`. `media-source.
  audioLevel` is the obvious reading and is the wrong one; see below.

Two things about the source that no amount of work changes:

- **It exists only inside a call you are connected to.** Nothing about who is
  talking reaches Matrix room state; `m.call.member` says who claims to be in
  the call and nothing more. A speaking indicator for a room you have *not*
  joined is not a feature left undone, it is one the protocol cannot supply.
  That is why `SpeakingParticipants` carries the room id: somebody in two calls
  at once is listed under both channels in the sidebar, and only the one we
  joined can answer for them.
- **Muted is silent, correctly.** A muted microphone publishes nothing, so no
  level is read and no ring appears. That is the right answer arrived at for
  the right reason, not a special case.

### The ring asks a different question about you than about everybody else

Deliberate asymmetry, and worth knowing before "fixing" it:

- **Other people ring for any audio at all**, down to about -80 dBFS. There is
  no breakpoint to set for somebody else's microphone and no way to know what
  their room sounds like, so the only honest rule is "we are receiving sound
  from them".
- **You ring when you are over your own breakpoint** — the same line the gate
  transmits on when it is switched on.

### "Am I speaking" and "is anything being withheld" are different questions

They look like one question, and treating them as one lit an avatar for the
whole of a call.

`MicLevel.gateOpen` means *audio is going out*. With the gate switched off —
which is how it ships — nothing is ever withheld, so it is permanently true. An
avatar wired to it lights on the first sample of a call and never goes out. The
same thing happens with the gate *on* the moment its fail-safe fires, since a
defeated gate reports open for ever after.

So `MicLevel.speaking` is its own field, decided by its own `NoiseGate` running
against the breakpoint whether or not the gate is switched on. It shares the
hold, so the ring does not strobe on the gaps inside a sentence, and it is
built with `failSafe: null`: an instance that silences nothing cannot blind
itself, and one that gave up would just stay lit — the same bug wearing a
different hat.

### Four ways to stop sending, three of which also stop listening

The gate has to silence the outgoing audio *without* silencing the measurement
that decides when to unsilence it. That turns out to be a narrow target, and it
was found by elimination. Every one of these looked right first:

1. **`Helper.setVolume(0)` on the local track.** A gain rather than a switch,
   and the app already uses it for per-person volumes. It lands on
   `AudioSourceInterface::SetVolume`, which libwebrtc implements for *remote*
   sources — where it is playout gain — and leaves as an empty base method for
   a local capture source. Accepted, and does nothing. Even granting it worked,
   automatic gain control is on by default and would spend the next second or
   two pulling the level back up.
2. **LiveKit's `setMuted`.** Signalled to the server and drawn as a muted
   microphone by every other client, so gating through it would make everyone's
   participant list flicker in time with the speaker's breathing.
3. **`mediaStreamTrack.enabled = false`.** Works, and blinds the tap: a
   disabled track stops feeding its sinks, and the tap is one.
4. **`sender.replaceTrack(null)`.** Also blinds it, and for a more fundamental
   reason — **WebRTC only runs the capture pipeline while a sender is consuming
   the track.** Detach it and the microphone stops being read at all. Observed:
   the gate closed, went blind, and had to be rescued by the fail-safe every
   single time.

What works is **deactivating the RTP encoding**: `sender.setParameters` with
`encodings[].active = false`. The track stays attached, so the encoder keeps
pulling audio and the tap keeps seeing it, while nothing goes on the wire.
flutter_webrtc's Windows plugin honours it — `flutter_peerconnection.cc` calls
`param->set_active(...)` — and it is signalled to nobody.

Worth knowing before "simplifying" this: three of the four alternatives above
fail *silently*, and two of them fail by breaking the measurement rather than
the audio, which presents as a gate that closes once and never reopens.

**A hard cut rather than a ramp is fine, and that is the hold's doing.** A real
noise gate ramps because cutting mid-waveform clicks; this one closes 400ms
*after* the level drops, so the transition happens during silence and there is
nothing to click. The hold is there for a different reason — speech is bursts
with gaps of tens to hundreds of milliseconds, and closing on the first quiet
sample would chop the pauses out of sentences — but it pays for the ramp as a
side effect.

### The reading is systematically low, which is what the gain is for

The tap asks the visualizer for **one** band spanning 10Hz to 8kHz and gets the
*average* magnitude across it. Speech lives between roughly 100Hz and 4kHz, so
its energy is divided among a majority of near-empty bins and the number comes
out far below the broadband level the same voice would show. Measured: ordinary
talking on a dynamic microphone reads about **-90 dB** on this scale.

Two things follow, and both were bugs before they were features.

**The breakpoint slider reaches to -100 dB**, not to a tidier -80. A floor above
somebody's speaking level is a breakpoint they cannot set, and therefore a gate
that never opens — which is exactly what the first version did on a quiet
microphone.

**There is a gain control, and it trims the measurement rather than the audio.**
It cannot do otherwise: WebRTC exposes no gain on a local capture source, per
the elimination above. It exists so a quiet microphone can be moved into the
part of the scale where the breakpoint has room to work, instead of pinned
against the bottom where one decibel is most of the useful range. Anybody too
quiet for *other people* needs their microphone's own level, in the operating
system — this control cannot help with that, and the tooltip says so.

**The gain applies before the breakpoint**, which is the only order that makes
sense: a breakpoint compared against the untrimmed reading would be comparing
against the very number the trim exists to fix. `noise_gate_test.dart` holds it.

**Silence is not trimmed.** A reading pinned at the absolute floor is how the
fail-safe recognises that measurements have stopped arriving; adding gain to it
hid that completely. With a +40 dB trim the floor read -60, the fail-safe
concluded the microphone was merely quiet, and a gate that had closed stayed
closed for the rest of the call. That was the whole of "turning the gate on
mutes me permanently".

### The measurement is tapped above the gate, not below it

The first version of this read `media-source.audioLevel` from the published
track — the same track the gate mutes. That is a circular design, and the
circle closes badly: if disabling a track also zeroes its reported source level
(platform behaviour we do not control), a closed gate reads silence, concludes
the room is quiet, and never reopens. Somebody would be inaudible, with a
microphone that looks perfectly live, until they restarted the app.

The fix is the ordinary one for any audio chain: **tap the signal upstream of
the thing that attenuates it.** `MicTap` attaches LiveKit's `AudioVisualizer`
to the capture track, which in the plugin's native code is an `AddSink` on the
`RTCAudioTrack` — fed from the capture source, not from the send path. The
measurement and the gated signal diverge at the source and never meet again, so
the question of whether disabling a track affects its statistics simply stops
mattering.

It also fixes a plainer problem that had nothing to do with the deadlock: with
the measurement downstream, **the meter went dead the moment the gate closed** —
so the one screen built for watching your level while you set the threshold
would stop showing a level exactly when the gate started working.

The price is real: a 2048-point FFT on every 10ms audio frame, pushed over an
event channel about a hundred times a second, for the whole duration of a call.
It runs natively and it is microseconds per frame, which on a desktop is worth
paying for a measurement the gate cannot blind. `AudioLevelSampler` reads the
tap's *peak since the last look* rather than its latest value, for the same
reason the remote half reads cumulative counters — it samples ten times a
second and the tap delivers a hundred, so taking one instant in ten would miss
the attack of a syllable, which is exactly the moment a gate must open on.

### The breakpoint is stored, compared and displayed in decibels

The visualizer does not hand back a level. It hands back frequency-band
magnitudes already squashed by its own curve, `sqrt(1 - |dB| / 100)`, over a
window clamped to -100..-30 dB. `MicTap` asks for **one** band, which makes it
a broadband reading, and then **undoes that curve** to recover the decibels.

Everything downstream is then in dB and nothing converts again: the tap
reports dB, `NoiseGate.thresholdDb` compares dB, `micThresholdDb` stores dB,
and the slider is labelled in dB. That is the point — the number under the
thumb is the number on the meter, and it still means the same thing tomorrow.

Reconstructing rather than passing the raw band through is what makes it
possible at all. Left alone, a quiet room lands around 0.63 and ordinary speech
around 0.80: the entire useful range in the top fifth of a 0..1 scale, which is
precisely where a threshold has to be placed. Decibels are also the right unit
on principle, because loudness is logarithmic — a control linear in amplitude
spends most of its travel on differences nobody can hear.

Two ends of the range are inherited rather than chosen. `MicTap.silenceDb`
(-100) is the visualizer's own floor, so a band of zero lands exactly there.
`MicTap.ceilingDb` (-30) is where it clamps its own input, so nothing louder can
be told apart — which is why the slider stops there and not at 0 dB. The
slider's bottom is -80 rather than -100 because the last twenty are a silent
room's noise floor, and a threshold there is a gate that never closes, which is
what the off switch is for.

It is a *relative* reading, not a calibrated one: one FFT band spanning 10Hz to
8kHz, referenced to full scale. It behaves like dBFS and is repeatable on one
microphone, which is all a gate needs, without being a number anybody should
quote.

`test/voice/mic_tap_test.dart` holds the reconstruction against an independent
restatement of the visualizer's formula — feeding it the band a known dB level
would produce and checking the same dB comes back.

### The gate still has a fail-safe, now as a backstop

With the tap above the gate the deadlock cannot happen, but `NoiseGate` keeps
its fail-safe anyway: closed for three seconds with the level pinned at
*exactly* zero, it gives up and stays open. It costs nothing and the failure it
guards against is silent, which is the worst kind for a microphone.

It turns on the fact that a genuinely quiet room never reads a hard zero —
there is always a noise floor, a fan, the microphone's own hiss. Only an exact
zero says the measurement has stopped arriving.

`MicTap.isLive` is the other half of the same caution: a tap that has never
delivered a single reading is *not* a quiet microphone, and the gate must not
act on it. An older plugin or a platform without the native visualizer leaves
the gate switched off and says so, rather than muting somebody on the strength
of a measurement that is not happening.

### The speaking notifier is deliberately not the controller's own

`LiveKitCallController` is a `ChangeNotifier`, and every other LiveKit event it
listens to ends in `notifyListeners()`. Speakers do not. They go to a separate
`ValueNotifier<SpeakingParticipants>`.

The reason is the rate. `ActiveSpeakersChangedEvent` fires as often as a
conversation changes hands — several times a second — and the things listening
to the controller are the call stage and the voice footer, neither of which
draws who is speaking. Routing it through the usual channel would repaint both
at that rate for nothing, and would drag the sidebar in as soon as the
participant rows started listening. The sidebar is built around *not*
repainting; see the `ListSnapshot` note under "Accounts and verification".

Two things keep the cost down, and both are load-bearing:

- `SpeakingParticipants` compares by value, including an unordered set compare.
  `ValueNotifier` only fires when the value differs, so one person talking for
  ten seconds is one notification at the start and one at the end — not one per
  report.
- `SpeakingWatch` is a `StatefulWidget` rather than a `ValueListenableBuilder`.
  A builder would rebuild every ring on screen on every change; this one asks
  the single question it cares about and calls `setState` only when *its own*
  answer moves. Somebody else taking over the conversation is not a rebuild.
  `test/voice/speaking_ring_test.dart` counts child builds to hold that.

  It was extracted from `SpeakingRing` when the call grid wanted the same
  behaviour in a different shape — a border around a tile rather than a ring
  around a face. The discipline is subtle enough that two copies of it would
  have meant one correct copy and one that drifted.

### A ring must not change the layout

The ring reserves its width whether or not anybody is talking, and appears by
gaining a colour rather than a size. Anything else shoves every name in the
sidebar sideways each time somebody draws breath.

It also has to match the avatar's shape. Avatars are rounded squares, not
circles, so `kAvatarRadiusFraction` is public and the ring's radius is the
avatar's plus the ring's width — concentric corners. A ring with its own idea
of the radius does not read as slightly wrong; it reads as a box somebody drew
badly.

## The call grid

### A tile is a stream, not a person

The old `CallStage` drew a `Row` of `Expanded` video surfaces, one per
publication. Two things followed from that and both were wrong. Ten people in a
call produced ten slivers, because a `Row` divides rather than wraps. And
somebody with their camera off produced *nothing at all*, because there was no
publication to draw — a voice-only call left the chat column exactly as it was,
which is a strange thing for a call interface to do.

`tilesFor` in `live_participant.dart` replaces both. One tile per published
feed, or a single avatar tile for somebody sending nothing. That is what makes
"a person sharing a camera and two screens takes the space of three people"
fall out with no special case: they occupy three cells, and every cell is the
same size.

The arrangement comes from `chooseGrid`, which tries every column count and
scores the result. A formula does not work here — the answer depends on the
box's shape as much as on the count, and the chat column is nearly square while
a maximised window is not. Three tiles go across in a wide box and down in a
tall one, from the same function.

Maximising tile area alone is *almost* right, and wrong in one visible way: for
nine tiles in a squarish column it picks two columns of five, whose tiles are
about a tenth larger in area, over three rows of three. Five percent on an edge
is invisible; a tenth cell sitting empty at the bottom of a two-wide column
reads as a grid that has gone wrong. Hence `_gapTolerance`: within a tenth of
the best, no gaps wins. It only ever decides between arrangements that differ in
emptiness — five tiles leave a gap however they are arranged, so there the
largest tile still takes it.

### `LiveParticipant` is not `VoiceParticipant`, and both are needed

`VoiceParticipant` is built from Matrix room state, so it exists for calls we
have **not** joined — that is what the sidebar draws under a channel. It cannot
know whether somebody's camera is on or whether they have muted themselves,
because neither reaches room state under MatrixRTC.

`LiveParticipant` is built from LiveKit, so it exists only for the call we are
connected to, and it knows both. The names follow the distinction "Two halves
that must stay in sync" already draws: room state says who *claims* to be in the
call, LiveKit carries the media.

Two consequences worth stating:

- **`isScreensharing` is gone from `VoiceParticipant`.** It was hard-coded
  `false` with a comment promising it would be filled in from LiveKit later,
  which never happened, so the sidebar's screen-share badge was dead code. It
  now asks `LiveKitCallController.isScreenSharing` through a listenable — the
  same shape `voice_activity_row.dart` uses for `isInCallFor` — and draws
  nothing for a call we have not joined, because from outside one there is
  genuinely nothing to know.
- **Mute can be drawn on a tile but not on a sidebar row.** The SFU reports a
  remote participant's own mute as the microphone publication's `muted` flag.
  `voice_participant.dart` is right that it never reaches room state; it does
  reach *us*, once we are in the call.

### The value type is the point

`CallVideoTile` held a live `lk.VideoTrack` and defined no `==`, so a list of
them never compared equal to itself. That kept the call UI permanently outside
the `ListSnapshot` discipline the rest of the app is built on: every LiveKit
event repainted everything, and most LiveKit events change nothing.

`CallVideoFeed` compares on `key` — `identity|sid` — and **excludes the track**.
A publication sid is unique for the life of the publication, so the key
identifies the feed at least as precisely as the object does, and unlike the
object it can be compared. That one decision is what lets `participants` be
recomputed on every notify without the grid repainting.

### `adaptiveStream` and `dynacast` were off

`lk.Room` was constructed with only `encryption:` set, so `RoomOptions` defaults
applied and both were false. With one video that costs nothing. With nine tiles
it means nine full-resolution streams pulled for a screenful of postage stamps,
and every layer encoded whether or not anybody subscribed to it. Both are on
now; there was never a reason for them not to be, only no grid to notice.

### Several screen shares need `publishVideoTrack`, not the convenience method

`setScreenShareEnabled(true, …)` resolves to
`setSourceEnabled(TrackSource.screenShareVideo, …)`, which looks for an existing
publication of that source *first* and, if it finds one, unmutes it and discards
the new source id without a word. Sharing a second screen through it does not
fail — it silently re-shares the first.

So `startScreenShare` builds the tracks itself with
`LocalVideoTrack.createScreenShareTracksWithAudio` and publishes each. The pair
has to be taken down by hand too: the convenience method's paired teardown only
applies to the pair it created.

Media encryption survives the change. `E2EEManager` attaches a frame cryptor
from `LocalTrackPublishedEvent`, which direct publication fires exactly as the
convenience method does — and `LocalTrackPublishedEvent` and its unpublish
counterpart are now listened to, which they were not, because a share can also
end from outside the app entirely when Windows' own sharing banner stops it.

**Screen-share audio gain stays per device**, so two shares from one machine
share one slider. Per-share gain would mean keying `VoiceUserPrefs` off
publication sids, and those are regenerated every session — a stored preference
keyed on them would never match again.

## The call overlay

### Two engines, and why there is no choice about it

The overlay is a second top-level window with a **second Flutter engine** in it,
entered at `overlayMain`. That is not a design preference. Flutter's real
multi-view API exists in 3.44 but is `@internal` and its own error text says to
switch to the main channel; `_window_win32.dart` is explicit about it. A shipping
app on stable gets one view per engine.

The consequence is the whole shape of `lib/features/overlay/`. The two engines
are different isolates, so nothing is shared by reference — not the call
controller, not the theme, not `SharedPreferences`, not an avatar already
decoded. Everything the HUD draws arrives as bytes over a message channel that
`windows/runner/overlay_bridge.cpp` relays between the two.

**And the overlay engine registers no plugins at all.** flutter_webrtc's Windows
plugin keeps a process-global `g_shared_instance` that the most recent
registration overwrites (`flutter_webrtc_plugin.cc`). Registering it a second
time would leave the *app's* calls talking to the overlay's plugin instance.
Nothing else it could register is wanted either: a second `Client` on the same
database would violate the one-handle-per-store rule `active_client.dart`
documents.

### Which is also why the overlay cannot show video

A texture belongs to the engine whose registrar created it, so the overlay
engine cannot render a track the app engine owns. This is the one thing the
overlay does not do, and it is a property of the architecture rather than
something left undone.

The route to it, if it is ever wanted, is `DwmRegisterThumbnail`: DWM can mirror
a rectangle of the main window into the overlay window, GPU-side, without the
pixels crossing the isolate boundary. It needs the main window open and not
minimised, and it draws opaque rectangles above the destination's own content.
That is fine for video and useless for anything with alpha.

### Two kinds of message

A snapshot carries avatar images and is sent when the roster, the layout or the
theme changes. A speaking update is a set of user ids and is sent several times
a second. One message kind would mean pushing a few hundred kilobytes a second
between two isolates to redraw a ring.

Avatars are fetched by the app side through the same `avatarUriProvider` the
rest of the app uses, so the overlay gets the thumbnail already in cache rather
than a second copy at a size nothing else asked for.

### A window is not a HUD, so the overlay answers back

The overlay did not appear on the first call after launch, appeared on every
call after it, and went missing again after a restart. Four real defects were
fixed while chasing it and none of them was it.

**The cause.** The first `show` of a process is what creates the second engine.
The snapshot rode in with that call, and the speaking update followed as soon
as it returned. Both reached the overlay isolate before its Dart was
listening: the handler was installed from a widget's `initState`, and `runApp`
only *schedules* the first build. A platform channel with nobody listening
keeps **one** message, so the speaking update pushed the snapshot out. The
overlay came up knowing who was talking and not who was in the call, drew an
empty roster, and stayed that way until the roster next changed — which in a
call of the same people is never. Every later call found the engine running.

**Why it took so long to find: it only happens in an AOT build.** In a debug
build, creating the engine loads the kernel on the calling thread; `show`
blocks for half a second and the far side is listening long before the app
sends anything else. In AOT it returns in about 30 ms. It never once reproduced
under `flutter run`, which is where it was being looked for. Measured, in
`integration_test/overlay_window_flow.dart`, by capturing the screen: debug
painted the roster on the first call, a profile build of the same code did not.

Two changes, so that it does not depend on timing at all:

- **The overlay listens from its first line.** `runOverlayApp` installs the
  handler before `runApp`, on an `OverlayModel` that exists before any widget
  does. Nothing can arrive earlier — the engine delivers messages on the thread
  that is running the isolate.
- **The overlay says what it has done.** `ready` once it is listening, and
  `drawn(serial)` once the frame showing a given snapshot has finished. On
  `ready` the app sends the whole state again, because whatever went before may
  not have arrived and there is no way to ask.

**And the window is shown at zero opacity until `drawn` arrives.** This is the
part worth keeping even if the race could never happen again, because `show`
returning says the *window* is up and nothing about what is in it. There are
three things it can hold that are not this call, and all three were on screen
at some point:

- nothing, while the engine boots;
- the compiled-in colour key, before the first snapshot lands. The window is
  keyed on the real palette by then, so in any theme but the shipped one that
  frame is an opaque sheet over the whole monitor. With the shipped theme the
  two keys happen to match, which is why the reported symptom was "nothing"
  rather than "a black screen";
- the roster of the previous call. The engine does not draw while its window
  is hidden, so the last frame of one call was the first frame of the next.

It also covers the failure nothing else can detect: an engine that never runs
a line of Dart. `FlutterViewController` hands back an engine and a view for a
program whose `overlayMain` cannot be resolved, so `OverlayWindow::Create`
succeeds, and what is left is the window with nothing painted into it — a black
sheet. It now stays invisible, and five seconds later the log says which of
the two it is: an engine that announced itself and is not drawing, or one that
never started.

The serial is on the message envelope, not in `OverlaySnapshot`. Two snapshots
with the same contents have to stay equal, or the controller could no longer
skip sending one that has not changed.

**The linger starts at the reveal**, not at `show`. The engine's start-up is
not the HUD's time on screen.

### Why the integration suites are driven, not run with `flutter test`

`flutter test integration_test` does not compile the test file as the program.
It generates a bootstrap that imports it under a prefix and compiles *that*.
The overlay engine resolves `overlayMain` by name in the root library — the
Windows embedder has no way to name another — so under `flutter test` it finds
nothing and never starts. `flutter drive --target=…` compiles the target
itself, which is why `all_test.dart` declares its own `overlayMain`.

`--profile` is for the overlay suite only. `flutter_test`'s `enterText` and
simulated key events do nothing in a profile build, so the other suites fail
there for reasons that have nothing to do with the app.

### Transparency is a colour key, because the Flutter view is opaque

This section used to describe `SetWindowCompositionAttribute` with
`ACCENT_ENABLE_TRANSPARENTGRADIENT`, resolved from `user32.dll`, with
`DwmEnableBlurBehindWindow` behind it as a fallback. **Neither could ever have
worked**, and the reason is worth writing down because it is not the one the
old note assumed.

The Flutter view is a **child `HWND`**, parented into the overlay window in
`OverlayWindow::Create`. The engine renders it opaque: `flutter_windows.h`
exposes no clear colour, no background colour and no alpha mode — the only
handle it gives out on a view is `FlutterDesktopViewGetHWND`. So whatever the
*window* is told about its own composition, the child paints solid pixels over
the whole of it, and those are what reach the screen. Switching the overlay on
filled the monitor with the engine's default clear colour, which is white.

`SetLayeredWindowAttributes` with `LWA_COLORKEY` works at the other end. The
compositor takes the finished surface, child windows included, and drops every
pixel that exactly matches a chosen colour. So the overlay engine paints
`kChromaKey` — pure magenta — everywhere the game should show through, and
anything else it paints stays. Documented, and it does not care what the engine
does.

**The cost is that it is 1-bit.** There is no per-pixel alpha, so the HUD's
per-person `AnimatedOpacity` could not survive: a half-transparent avatar over
the key blends towards magenta rather than towards the game. `LWA_ALPHA`
alongside the key gives back the one kind of partial transparency a layered
window will do — a single value for the whole window — so the fade moved from
the person to the window. Everybody is drawn solid, and the HUD dims together
once nobody has spoken for `OverlayPrefsState.linger`.

That linger is what makes a window-wide fade read like the per-person one it
replaced: without it the roster would snap to its idle opacity between two
sentences. It is configurable from 100 ms to an hour, because both ends are
real answers — "show me only who is talking, right now", and "once the call
gets going, leave it up".

What is lost, and it is the only thing: one person talking brings the whole
roster to full rather than just them. The speaking ring is what still says
which of them it is.

**Nothing the HUD paints may carry alpha**, and this has already been got
wrong twice. The plate was `scrim` — the slot the rest of the app puts behind
text it has to keep readable over something it does not control, which is
exactly the right idea and exactly the wrong value, because it is 80% black.
Over the key that is purple, so the HUD came up purple. The quiet speaking ring
was `Colors.transparent`, which means "show what is behind" — and behind is the
key, so every silent person wore a bright magenta ring. Both are now opaque:
the plate is `floatingSurface`, and the quiet ring is the plate. Translucency
comes from the window's alpha, applied to everything at once.

A related trap in the same family: the overlay root has to be a `Material`.
Painting the key with a bare `Container` leaves no `DefaultTextStyle`, and
Flutter then draws every `Text` in yellow with a double underline — its marker
for missing style, which looks like a deliberate and very odd theme.

Two more consequences for anything drawn on the HUD:

- **Antialiased edges fringe towards magenta** where they meet the key. The
  roster draws its content on an opaque plate so only the plate's own rounded
  corners are exposed to it.
- **A pixel that happens to be exactly `#FF00FF` becomes a hole.** Avatars are
  arbitrary images, so this is a real if vanishingly unlikely failure — one
  transparent pixel in somebody's photograph.

### The window is a sheet of glass, not a window

`WS_POPUP` with `WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW |
WS_EX_NOACTIVATE | WS_EX_TRANSPARENT`. Each bit is load-bearing:

- `WS_EX_TOOLWINDOW` keeps it out of the taskbar *and* out of alt-tab. An
  overlay that can be tabbed to is an overlay that steals focus from the game by
  accident.
- `WS_EX_NOACTIVATE` and `SW_SHOWNOACTIVATE` mean showing it never pulls the
  foreground, which on a fullscreen game would minimise it.
- `WS_EX_TRANSPARENT` is what makes clicks fall through. Edit mode drops it
  **and** `WS_EX_NOACTIVATE`: the first alone keeps the mouse out, the second
  alone lets the mouse in but never gives the window the keyboard, so the HUD
  could be clicked but not typed into.

It is deliberately not a `Win32Window`. That class registers one window class
for the whole application, whose `WM_GETMINMAXINFO` handler enforces the app's
940x560 minimum, and it creates its window with `CreateWindow` — no extended
styles at all.

`HWND_TOPMOST` is re-asserted on a two-second timer. Other topmost windows — a
game's own overlay, a volume OSD — push us down as they come and go, and there
is no event for "somebody else went on top of you".

### Exclusive fullscreen is out of reach, and that is the end of it

A topmost window composites over borderless and windowed-fullscreen
applications. It cannot appear over true exclusive fullscreen, because that
bypasses the desktop compositor entirely. Discord and Steam get around this by
injecting a DLL into the game and hooking its graphics API. This app will not do
that. The settings pane says so, because the failure is silent otherwise: the
overlay is running correctly and simply cannot be seen.

### Layouts are named things, not properties of a game

The foreground application is detected from `EVENT_SYSTEM_FOREGROUND` and
`QueryFullProcessImageNameW` — an event hook rather than a poll, and
`PROCESS_QUERY_LIMITED_INFORMATION` because it is the least that can be asked
for and the only variant that succeeds against an elevated process.

But an executable does not *own* a layout, it points at one. Several games share
one HUD, and editing that HUD changes it everywhere at once, which is the whole
point: a newly installed game should be able to adopt an arrangement that
already works rather than have one rebuilt for it. `assignments` is
executable-to-layout-id, many-to-one, and everything unassigned gets
`defaultLayoutId`.

Two rules keep `layoutFor` total, so nothing anywhere has to handle "no layout":
the layout list is never empty (a file that lost its layouts comes back with
one), and an assignment to a deleted layout is dropped at parse time rather than
kept as a dangling id.

Positions are **fractions of the monitor**, not pixels. A layout arranged at
2560x1440 has to land in the same place when a game drives the same monitor at
1920x1080, and pixels do not survive that.

### The preferences key is flat

`overlay_prefs_v1`, not namespaced by user id — the same rule
`security_prefs.dart` follows. Keys holding opinions about *other people* are
per account because a shared computer must not leak them between logins. A
screen layout is not that. It answers "where on this monitor do I want things",
which does not change when a different account signs in.

## Rooms and spaces

### "May I" is asked of state events with `canChangeStateEvent`

Every control in `RoomManageDialog` is gated by a function in
`room_capabilities.dart`, so nothing is offered that the homeserver would
refuse. The one mistake worth remembering is which SDK call to ask.
`Room.canSendEvent(type)` falls back to `events_default` for a type the power
levels do not name; `Room.canChangeStateEvent(type)` falls back to
`state_default`. Those are 0 and 50 in an ordinary room. Asking the first about
a *state* event therefore answers "anybody" for every event type the room does
not happen to list — and Synapse lists `m.room.name` but not `m.room.topic`.
`canDescribe` and `canDismantle` both did this.

### Permissions are a map, edited as a copy

`room_permissions.dart` works on the content of `m.room.power_levels` as a
plain map and never touches the SDK. `withRequiredLevel` returns a copy with
one entry changed and **everything else carried over**, including fields the
app has no name for: rebuilding the event from the parts it understands would
reset every level another client had set for an event type it has never heard
of. The map handed in belongs to a state event the SDK is still holding, so it
is never written through.

A room with no power-levels event has an implicit one in which its creator is
at 100. Writing the first explicit one replaces that wholesale, so
`RoomAdmin.setPermission` writes the author's own level in with it. Without
that, the first permission anybody changed in such a room would put everybody
at zero, permanently.

Being allowed to edit the event is not being allowed to edit all of it. An
entry already above your own level cannot be changed, and none can be set
above it; `RoomAdminInfo.canSetPermission` checks both per row, which is why a
moderator with the right sees some rows as controls and some as text.

### The member list is fetched once and then kept by sync

The client syncs with lazy loading, so a room holds only the members who have
spoken lately. `roomMembersLoadProvider` asks `/members` once when the list is
opened and — up to 5000 people — writes the answer into the room's own state.
`roomMembersProvider` reads that state on every sync tick, so a removal made
from another client arrives as a member event like any other and the row moves
without a second fetch. It is forced (`enforceFetchFromServer`) rather than
left to the SDK's "is the local list complete" check, which compares joined and
invited counts and so can never notice a missing ban.

### The rail nests, one branch at a time

`space_tree.dart` holds the decision and the reasons. In short: spaces inside
no other are always on the rail; a space's sub-spaces are drawn beneath it,
smaller, while it or anything in it is selected. A folded entry carries the
unread counts of everything beneath it.

Two things the same change put right. A space's rail entry used to show the
space *room's* own unread count, and a space room holds no conversation — so
Home lit up for everything and a space for nothing. It now sums the rooms in
it. And the space overview asked `/hierarchy` with no `max_depth`, which
returns every room in every sub-space as one flat list; it now asks for one
level and follows `next_batch`, up to `kMaxHierarchyRooms`.

### `m.space.parent` is a claim, and is shown as one

`setSpaceChild` has always written a parent link into the child. It is read
now, for one purpose: a room whose space this account has not joined says so
in its dialog and offers to join it. It is not used to *file* the room
anywhere, because the specification only trusts a parent link when the space
lists the room back, and that cannot be checked from outside the space.

### The fake homeserver

`test/support/fake_matrix.dart` is a real `Client` with the requests replaced.
The rooms are real `Room` objects with real state, so power levels and
membership are answered by the SDK's own code. Each fake request records a
line in `calls` and applies what the server would have sent back down sync.
Anything not overridden still goes to the network and throws, which is the
right result for a request nobody expected. The integration suite imports it
from `test/` rather than keeping a second copy.
