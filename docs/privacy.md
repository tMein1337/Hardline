<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Privacy information for Hardline: details

Last updated: 2026-12-13.

This document describes what Hardline stores, what it sends, and to whom. It
describes the software **as it is built from this repository**, rather than any
one release — the version and commit your own copy was built from are shown in
`Settings → About`. If you build a modified version, this document may no
longer be accurate for it.

## The short version

- Hardline is a **client**. It talks to the Matrix homeserver you sign in to,
  to the call server that homeserver advertises, and — to look for new
  versions — to GitHub. The update check can be turned off.
- It contacts the sites that links in messages point to **only if you switch
  that on** (`Load myself` for link previews, off by default). Nothing else.
- **The developer of Hardline receives nothing.** No telemetry, no analytics,
  no crash reporting, no licence checks. There is no server operated by the
  developer for this application to talk to; the update check reads GitHub's
  public release list, and GitHub does not pass on who asked.
- Everything Hardline stores, it stores **locally on your computer**, in your
  own user profile. If you switch on settings sync, an encrypted copy of your
  settings is also kept in your account on your homeserver.
- Hardline is not a hosted service. Whoever runs your homeserver — which may be
  you — is the party that actually processes your messages, and their privacy
  policy is the one that governs your account.

## What is stored on your computer

All application data lives under your Windows user profile, in the application
support directory:

```text
%APPDATA%\Mein1337\Hardline\
```

On Windows this path is derived from the executable's `CompanyName` and
`ProductName` resources; on Linux and macOS it is the equivalent per-user
application support directory. The preference store is a
`shared_preferences.json` file in that same directory.

### Account and session information

| What | Where | Notes |
|---|---|---|
| Access token, device id, user id, homeserver URL; for a browser sign-in on a next-gen-auth server also the refresh token and the client id it was issued to | Matrix SDK database (`matrix\*.sqlite`) | This is what keeps you signed in. Anyone who can read this file can act as your account until the session is revoked. |
| The list of accounts you have added, and which was last active | Windows preference store, key `accounts_v1` | Display names and homeserver hosts, so the account switcher can be drawn before any account is loaded. |
| The last homeserver you typed | Windows preference store, key `last_homeserver` | Convenience only, so the login field is prefilled. |

### Encryption keys

End-to-end encryption keys — your device keys, cross-signing keys, and the
Megolm session keys needed to read encrypted history — are held in the same
Matrix SDK database, managed by the Matrix Dart SDK and the `vodozemac`
cryptographic library.

**By default the database is encrypted with a key the system keeps for you.**
On Windows the key is random and sealed with DPAPI for your Windows user
(`device-key.dpapi` beside the databases); on Linux it is kept in the Secret
Service (GNOME Keyring, KWallet), which unlocks when you log in. Nobody types
anything at start. Programs running as you can still get the key. On macOS,
and on Linux without a Secret Service, the database is not encrypted by
default; it is then protected by the app sandbox (macOS), file permissions and
whatever full-disk encryption you have enabled.

**You can set a passphrase** under `Settings → Security → Encrypt the data
stored on this device`. Every account's database is then encrypted with a
passphrase you choose instead (SQLite3MultipleCiphers, ChaCha20-Poly1305, with
the key derived from the passphrase by PBKDF2-SHA256), and Hardline asks for it
each time it starts. That covers the access token, the encryption keys, the
messages and the cached attachments, since all of them live in that database.
The passphrase is then the only key.

What that protects against, and what it does not:

- It covers somebody who reads the files without being you: another account on
  the computer, a backup, a disk taken out of the machine.
- It does not cover anything running as you while Hardline is unlocked, which
  has the passphrase in memory.
- Turning it on does not erase what was already written unencrypted. Fragments
  of the old files can stay recoverable until the disk reuses that space.
  Full-disk encryption is what covers that.
- It does not cover the preference store described below, which stays a
  readable file either way.
- The Linux package built with Nix encrypts the same way: it builds SQLite3
  Multiple Ciphers from source, with the same cipher. A build without the
  cipher would refuse to switch the setting on rather than pretend. See
  [`docs/nix.md`](nix.md).

### Message and room data

The same database holds a local copy of what your account can already see on the
server: rooms you are in, their state, the timeline you have loaded, room
members, read receipts and your own read markers.

### Search index

So that encrypted rooms can be searched at all — the homeserver only ever sees
their ciphertext — Hardline keeps a full-text index of the messages it has
loaded: for each message its event id, room id, sender, time, kind and text.
It lives in two extra tables (`hardline_search_events` and an FTS5 index,
`hardline_search`) **inside the same account database**, so on-device
encryption covers it page by page, and signing the account out deletes it with
the rest of the database. Edits replace the indexed text, redactions remove it,
and leaving a room removes that room's messages.

Scrolling to the end of the Media tab (Photos, Files, Links) loads the room's
older history from your homeserver and indexes it too: up to 12 pages of 250
events on its own, more per click on "Load older messages". Nothing is fetched
while indexing is off.

Indexing runs in the Simple and Information-rich layouts and is on by default.
`Settings → Chat → Index messages on this computer` turns it off; what is
already indexed stays until `Delete index…`, in the row under it, is used.

### "For you" on Home

Home's "For you" keeps the last 30 replies, mentions and reactions addressed to
you: room, thread, sender, time and **the text of the message** (for a
reaction, your own message), and which you have read. Your own read receipts
from other devices count too; to compare one, Hardline may ask your homeserver
for the event it names. An entry goes when its message (or, for a reaction,
your message) is deleted. It lives in a `hardline_values` table
**inside the account database**, one list per account, so on-device encryption
covers it and signing the account out deletes it. Versions before this one kept
it in the preference store as `home_for_you_v1`, shared by all accounts; it is
moved into the account database the first time a newer version starts, keeping
only entries from that account's rooms, and removed from the preference store.

### Attachments and media

| What | Where | Retention |
|---|---|---|
| Downloaded attachments and images | inside the same account database (`matrix\*.sqlite`) | Deleted automatically **30 days** after they are cached. |
| Large attachments | not cached | Anything over **10 MB** is re-fetched on demand rather than stored. |
| Avatars | in-memory and the platform HTTP image cache | Not written to a dedicated cache by this application. |

Cached attachments are held inside the account's database rather than as loose
files in a directory, so that whatever protects the database protects them too.
A version of Hardline before 0.2.0 wrote them to a `matrix\files\`
directory instead; that directory is deleted the first time a newer version
opens the account.

Files you explicitly save with **Save as** go wherever you put them, and
Hardline does not track them afterwards.

**Open with default app** in the attachment viewer writes a decrypted copy of
the file to a `hardline-open` folder in your temporary directory and hands it to
the program your system uses for that type. That copy is outside the account
database, so on-device encryption does not cover it. Hardline deletes it again:
on Windows a minute after opening at the earliest, as soon as no program holds
the file open (a program that reads the file and lets go at once, such as
Notepad or Photos, loses it then while its window stays); everywhere, the folder
is emptied when Hardline starts and when it quits, except for files opened in
the last minute. With `Settings → Chat → Messages →
Keep opened files` the file goes to a folder you choose instead (by default
`Downloads\Hardline`), like a download, and Hardline neither deletes nor
overwrites it.

**Voice messages** pass through a `hardline-voice` folder in your temporary
directory. A recording is written there while you speak, read back when you send
or discard it, and deleted right away. To play a voice message, Hardline writes
a decrypted copy there, because the audio player reads from a file, and deletes
it when another message starts playing or the message has played to the end. A
copy or recording left behind because Hardline closed in the middle is deleted
the next time a voice message is shown.

### Preferences

Stored in the Windows preference store (`shared_preferences`), which on Windows
is a JSON file inside the same application data directory:

| Key | Contents |
|---|---|
| `accounts_v1` | Every account signed in on this machine: user id, homeserver, cached display name and avatar, and which one is active |
| `replaced_sessions_v1` | Only when signing in again replaced a session whose room keys could not be saved: which database it is in and its user id, to try again at the next start |
| `last_homeserver` | The homeserver address last typed at the sign-in screen |
| `app_theme_v1` | Selected theme, tooltip delay |
| `theme_library_v1` | Your themes, including any you imported |
| `app_layout_v1` | Which window layout is in use (Simple or Information-rich) |
| `shell_prefs_v1` | How the floating layouts are arranged: dock auto-hide, card sizes, which side cards are open |
| `first_start_tour_v1` | Whether the first-start tour is still to be shown or has run |
| `home_cards_v1` | Which cards Home shows, and in what order |
| `space_cards_v1` | Which cards a space's overview shows, and in what order (one layout for every space) |
| `pinned_dms_v1:<user id>` | Which chats and spaces you pinned to the spaces dock |
| `dock_chats_v1:<user id>` | Which chats you put among the spaces of the dock |
| `space_order_v1:<user id>` | The order you dragged your spaces, and the chats among them, into |
| `own_status_v1:<user id>` | The status and status message you last set |
| `quiet_hours_claim_v1:<user id>` | While quiet hours run: when they started, and the status to go back to afterwards |
| `quiet_hours_v1` | Whether quiet hours are on, their times and days |
| `chat_backgrounds_v1` | Chat backgrounds, globally and per room or space, and the **paths of the pictures on this computer** you added to `Your images`. Removing one there removes its path. The pictures themselves are not copied, uploaded or put in a theme file |
| `emoji_skin_tone_v1` | The skin tone chosen in the emoji and reaction picker |
| `link_previews_v1` | Where link previews come from in normal and in encrypted rooms, your site lists (including any you imported), and which previews you closed |
| `preview_templates_v1` | Which preview templates are on, their order, and the text of templates you imported |
| `media_prefs_v1` | Whether files show a preview, how large a file may be to load on its own, and the folder `Keep opened files` saves to, if you turned it on |
| `search_index_v1` | Whether messages are added to the search index (the index itself is in the account database, see above) |
| `room_directory_v1` | Other servers whose public room directory you added in "Join a room" or "Explore public spaces" |
| `app_hotkeys_v1` | Keyboard shortcuts that work only inside the app, such as search |
| `voice_prefs_v1:<user id>` | Chosen microphone and output device, noise gate, push to talk (on or off, its key and release delay) and microphone processing settings, call sounds, the app volume, per-person volumes and local mutes |
| `call_view_v1` | How the call view is laid out, and which video and screen shares it receives and at what quality, and the frame rate of your own share |
| `activity_prefs_v1:<user id>` | Which people you have chosen to follow |
| `kept_account_v1:<user id>` | Only after signing out with `Keep this account's settings here, encrypted`: the keys marked `<user id>`, encrypted (see below) |
| `call_hotkeys_v1` | The global hotkeys you have bound |
| `share_hotkey_target_v1` | What the screen-share hotkey shares: the focused window, the focused screen, or ask each time |
| `overlay_prefs_v1` | Call overlay settings and layouts, including the **names of the programs** (for example a game's `.exe`) you have assigned a layout to |
| `sas_display_v1` | Whether verification shows emoji or numbers |
| `security_prefs_v1` | Whether a link is confirmed before it is opened, and the sites you chose to **Always open** |
| `chat_prefs_v1` | Whether drafts are kept, whether desktop notifications are shown, and whether they show message text; what the timeline shows (joins and leaves, profile changes, hidden events, 12- or 24-hour clock), how Enter sends, the formatting bar, the privacy switches (typing notices, public read receipts, online status), and whether deleted messages leave a placeholder |
| `system_prefs_v1` | Whether closing the window keeps Hardline in the tray, and whether autostart starts it minimised |
| `network_prefs_v1` | Which proxy is used, and the proxy address you entered, **including its name and password** if you gave one |
| `settings_sync_v1:<user id>` | Only once settings sync was switched on or declined, or what to sync was chosen: what it syncs, and for each setting a fingerprint and the time of its last change |
| `settings_sync_owner_v1` | Which account the settings shared by all accounts here are synced with |
| `settings_sync_voice_v1:<user id>` | Only after sync switched push-to-talk while no call was on: which way, to say so in the next call |
| `settings_sync_before_v1` | Browser only: the shared settings from before sync, put back when that account signs out |
| `update_prefs_v1` | Whether updates are looked for automatically, the update channel, and a version you chose to skip |
| `patch_notes_v1` | The short patch notes of Hardline's own releases, from update checks |

**The preference store is not encrypted**, even with on-device encryption
turned on — it has to be readable before the passphrase is asked for, to draw
the account switcher and the lock screen. Anyone who can read your files can
therefore see which accounts are signed in here, their display names and
homeservers, which programs you have given an overlay layout, which sites you
trust, a proxy password if you entered one, the paths of the pictures you added as chat backgrounds, and — in `home_for_you_v1` — the
text of recent messages that replied to, mentioned or reacted to you, including
messages from encrypted rooms. It holds no keys or tokens.

No preference records whether on-device encryption is on. Hardline works that
out from the database files themselves, so there is nothing in the preference
store that could disagree with what is actually on disk.

Per-person volume settings name the other person's user id and device id, and
hold the volume you last chose for them, which their new devices start at. They
leave your computer only with settings sync, encrypted (see
[Settings sync](#settings-sync)).

The account list is what lets the account switcher show a row for an account
whose session is not currently running, which is why it holds a display name and
avatar rather than only a user id. Signing an account out removes its entry.
Signing out deletes the keys marked `<user id>` above. In the sign-out dialog,
`Keep this account's settings here, encrypted` keeps them instead: Hardline
encrypts them with AES-256-GCM under a new random key, stores only the
ciphertext here (`kept_account_v1:<user id>`), and puts the key into the
account's data on its homeserver (`org.hardline.kept_settings`), not on this
computer. Signing in to the same account again fetches the key, puts the
settings back and empties that account data. Whoever runs the homeserver can
read the key but does not have the ciphertext; whoever has this computer has
the ciphertext but not the key. `Settings → Security → Signed-out accounts`
lists what signed-out accounts left here, kept or from before signing out
deleted them, with `Delete` and `Delete all`.

`Settings → System → Settings file → Export…` writes the preferences above into
one unencrypted JSON file, only where you save it; nothing is uploaded. It holds
every key above except `accounts_v1`, `last_homeserver`, `kept_account_v1`,
`network_prefs_v1` (so no proxy password), `home_for_you_v1` (so no message
text) and the window position. The keys marked `<user id>` (per-person volumes,
followed people, chats and spaces in the dock, their order, your status) go in only if you turn on
`Include this account's settings`, and `Import…` takes them only into the same
account. Like the preference store, the file holds no keys or tokens, but it
does hold the overlay's program names, the sites you trust and the paths of
your chat background pictures and of `Keep opened files`. `Import…` leaves out
paths on a server (`\\server\share`), unless they are already set here:
Windows would connect to that server, and may sign in there, just by looking.

### What is *not* stored

- Your password. It is sent to your homeserver to obtain a token and is not
  written to disk. If you sign in through your browser instead, Hardline never
  sees it.
- Your Matrix recovery key or security passphrase. It is used in memory to
  unlock cross-signing and is not persisted by this application.
- The passphrase for on-device encryption, if you have turned it on. It is held
  in memory for as long as Hardline is running and is never written anywhere.
  Nothing on this disk can be used to check a guess at it except the databases
  it encrypts.
- Unsent message drafts and attachments you have picked but not sent. They are
  kept in memory while Hardline runs and are gone when it closes.
- The app log. The last few thousand lines Hardline logs are kept in memory
  for **Settings → About → Report a problem** and are gone when it closes.
  They reach the disk only if you save them from there, to a file you choose.

Turning on **Start Hardline when I sign in** (Settings → System) writes an
autostart entry outside the application data directory: the `Hardline` value
under `HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run` on
Windows, `~/.config/autostart/hardline.desktop` on Linux, and
`~/Library/LaunchAgents/org.hardline.autostart.plist` on macOS. Turning it off
removes it; signing out does not.

## What is sent, and where

### Your homeserver

Everything an ordinary Matrix client sends: authentication, sync, messages you
send, read receipts, presence and the status message you set (if the server
offers presence), media uploads and downloads, device and key management
traffic. Also, when you use the matching feature:

- **Search:** for rooms that are not encrypted, the words you search for, so
  the homeserver can search its own copy. Encrypted rooms are searched only in
  the local index.
- **Link previews:** with `Via homeserver` (the default for rooms that are not
  encrypted; off for encrypted rooms), the address of each link shown in a
  message, through `/_matrix/client/v1/media/preview_url` (or the older
  `/_matrix/media/v3/preview_url`). The homeserver then loads that page itself,
  from its own address, and may keep the result.
- **Signing in through your browser** (single sign-on, or a homeserver that
  uses next-gen auth such as matrix.org): Hardline opens the homeserver's login
  page in your default browser and waits on `127.0.0.1`, reachable only from
  this computer, for the browser to come back with the sign-in. On a
  next-gen-auth server it first registers itself with the server's account
  service, as "Hardline" with links to this project's GitHub page and this
  policy.
- **Notification settings:** the notification level you choose for a room
  and the keywords you add, stored as push rules in your account on the
  homeserver (the standard Matrix place, which your other Matrix apps read
  too). Keywords are plain text there, readable by the homeserver operator,
  also when the messages they match are encrypted. When you mute a room for a
  while, also the time the mute ends and the level to go back to, as room
  account data of type `org.hardline.timed_mute`, so any Hardline signed in to
  the account can end it on time.
- **Emoji and reactions:** how often you picked each emoji, in a message or as
  a reaction, for "Recent" in the picker. It is account data of type
  `io.element.recent_emoji`, shared with Element and readable by the
  homeserver operator.
- **Room directory:** when you browse public rooms or spaces to join, or enter
  an address there, the words you search for or the address and,
  when you browse another server, that server's name. Your homeserver then asks
  that server for its directory itself, from its own address.
- **Account settings:** an email address you add (the homeserver sends it a
  confirmation mail), a password change, or deactivating the account.
- **Keeping settings when signing out:** the random key that unlocks the kept
  settings, as account data of type `org.hardline.kept_settings`. The settings
  themselves stay on this computer. After the next sign-in the account data is
  emptied.

Your call membership (see below) also carries three Hardline-only fields that
other Hardline users read: whether you have deafened yourself
(`io.hardline.deafened`), whether your microphone is off (`io.hardline.muted`)
and whether you are sending camera or screen (`io.hardline.streams`). Like the rest of the membership they are room state,
visible to the room's members and the homeserver.

A group chat made in Hardline carries a state event, `io.hardline.group`, that
marks it as one so that Hardline lists it with the direct chats. It holds
nothing but a version number and a random id, and is visible in the same way.

An encrypted room made with "Create a room" carries a random id in its creation
event, `io.hardline.request`. Like the one of a group chat, it only tells Hardline which request made
the room if the homeserver's answer gets lost.

Your homeserver operator can see everything a Matrix homeserver can see. For an
encrypted room that does not include message content, but it does include
metadata — who is in a room, when you are active, message sizes and timing.

### Settings sync

Off until you switch it on in `Settings → Account → Settings sync`. Hardline
then keeps your settings in your account's data on your homeserver, so that
your other computers use the same ones. There is one entry for each group under
`What to sync`, of type `org.hardline.settings_sync.<group>`.

- **Included:** themes and layout, chat, privacy and call settings, sites you trust, link
  preview lists, room directory servers, chat backgrounds other than your own pictures, pinned chats
  and spaces, chats in the dock, the order of spaces, people you follow, per-person volumes and local mutes. Hotkeys, with
  push-to-talk, only if you switch them on, and never in a browser.
- **Never included:** microphone and speakers, text size, overlay settings, proxy,
  update settings, and pictures, files or folder paths.
- **Encryption:** AES-256-GCM, with keys derived from your account's
  self-signing key. Only your verified sessions have it. The homeserver sees
  which groups you sync, when they change and how large they are, but not what
  is in them.
- **Several accounts on one computer:** the settings they share are synced
  through one of them. The others sync only pins, chats in the dock, the order of spaces, and people.
- **Deleting:** `Synced copy → Delete…` empties the entries and switches sync off
  on all your computers. An entry with a random id
  (`org.hardline.settings_sync.deleted`) stays behind and tells them so; later
  entries name that id. Each computer keeps the settings it has.

Signing out in a browser also removes the synced settings from that browser and
puts back the ones from before.

### Call servers (MatrixRTC / LiveKit)

When you join a call, Hardline:

1. Reads the call server ("focus") advertised in the room's MatrixRTC state, or
   falls back to `<your homeserver origin>/livekit-jwt-service`.
2. Asks your homeserver for a **Matrix OpenID token** for your account, and
   sends it to that call server along with your user id, device id and the room
   identifier, in exchange for a LiveKit access token.
3. Connects to the LiveKit SFU named by that service and exchanges audio, video
   and screen-share media through it.

That server is operated by whoever runs the homeserver or the call
infrastructure for the room — **not** by the developer of Hardline. In an
encrypted room, media is end-to-end encrypted and the SFU relays it without
being able to decrypt it; the SFU still sees who is connected, from what IP
address, and for how long.

**What the OpenID token is, and is not.** It is not your access token and
grants no access to your account — handing it to a third party is exactly what
it is designed for. It is a short-lived, verifiable assertion of your Matrix
identity, so whoever receives one can prove to other services that they were
talking to you.

**Who chooses that server matters.** The address comes from state events written
by other members of the room, so joining a call in a room you do not control
means an identity token and your IP address go to a server somebody else
nominated. Hardline requires that address to use HTTPS (plain HTTP is accepted
only for `localhost`), rejects URLs carrying embedded credentials, and prefers a
call server on your own homeserver when the room offers one — but it cannot
refuse third-party call servers outright, because everybody in a call has to
reach the same one. If that matters for a given room, do not join its calls.

Your IP address is visible to your homeserver and to the call server, as it is
with any network client.

### One-to-one calls

A one-to-one call (**Ring … (1:1 voice/video)** in a direct chat, or answering
somebody who rings you that way) does not use a call server. The call is set up
with `m.call.*` events in the direct chat, end-to-end encrypted like its other
messages if the chat is, and the media then goes **directly between the two
computers**, encrypted by WebRTC. So the other person's computer learns your IP
addresses. When a direct connection is not possible, it is relayed through the
TURN server your homeserver names, which sees both addresses but not the media.

While a call rings, Hardline already opens your microphone (and camera, for a
video call) so that answering is immediate; nothing is sent before you answer.

### Links you click

Clicking a link hands the address to your operating system, which opens it in
your browser, and from that moment the site sees an ordinary visit from your
browser — including your IP address.

Because the address was written by somebody else, **Hardline asks first by
default**, showing where the link goes before anything opens. `Always open` in
that dialog skips the question for that site from then on; the list of such
sites, and the confirmation as a whole, can be changed under
`Settings → Security`. A link that points at a room or a message you are
already in opens inside the app and is not handed to anything.

### Link previews

Under `Settings → Chat → Link previews` you choose, separately for rooms with
and without end-to-end encryption, where a preview of a link in a message
comes from:

- **Via homeserver** — the default for rooms without encryption. Hardline asks
  your homeserver (see above); the site sees your homeserver, not you.
- **Load myself** — Hardline loads the page from this computer, with the
  `User-Agent` `Hardline (link preview)`. The site sees your IP address and the
  time, as it would if you had opened the link. Only `https://` pages are
  loaded, and only for sites your site lists (`Sites for self-loaded
  previews`) allow; `Sites in no active group` are blocked unless you set them
  to `Allow`. A redirect is followed only if its target meets the same
conditions, at most five times. With
  `Load it myself when the homeserver has none` (off by default),
  `Via homeserver` falls back to this.
- **Off** — the default for encrypted rooms, because asking the homeserver
  would hand it the address that the encryption was keeping from it.

A picture the page names on a website is loaded by this computer under the
same conditions as a page: `https://`, a site your lists allow, also after a
redirect, at most 5 MB. A picture on another site, such as an image CDN that is
not allowed, is left out. A preview from the homeserver uses a copy the
homeserver keeps.

**Preview templates** turn a preview into a richer card for particular sites.
Some, such as the built-in ones for GitHub and Wikipedia, read an extra JSON
document, for example `https://api.github.com/repos/<owner>/<repo>/pulls/<n>`.
That is fetched only when the preview is loaded by this computer anyway, only
from the template's own sites, and only if your site lists allow it — the same
conditions as the page itself. Templates you import come from a file you pick;
Hardline does not download templates or site lists from anywhere.

### Update checks (GitHub)

Hardline looks for new versions in the public release list of its own
repository, `https://api.github.com/repos/tmein1337/hardline/releases`.
With `Check for updates automatically` on (the default) this happens about 30
seconds after start and then every six hours; `Check now` under
`Settings → Updates` does it once, whether the setting is on or not.

The request is anonymous: no account, no token, no identifier. Its only header
of note is `User-Agent: Hardline/<version>`. GitHub sees that, your IP address
and the time, as with any visit to github.com, and its own privacy statement
governs what it does with them. The developer of Hardline cannot see who
checked.

When you choose to install an update — or an older version, if you go back to
one — Hardline downloads the installer
(Windows) or disk image (macOS) and the release's `SHA256SUMS.txt` and its
signature from the same GitHub release, and refuses the file unless the
signature is the maintainer's and its SHA-256 matches. On
Windows the download is kept in your temporary directory; on macOS it goes
wherever you choose in the save dialog. A copy running from the Nix store only shows that
a new version exists; your own system configuration updates it.

Turning the automatic check off under `Settings → Updates` stops every request
to GitHub except the ones you start yourself.

### Push notifications (web version, only if you turn them on)

Your homeserver then sends each notification to the push gateway named by the
server you open Hardline from: the room, the sender and, for rooms that are
not encrypted, the text. The gateway encrypts it for your browser and passes
it to the browser maker's push service (Apple, Google, Mozilla or Microsoft),
which sees the time, the size and your device's IP address, not the content.
With **Show who wrote** off, the gateway only gets the ids of the room and the
message; turning off only **Show message text** hides the text on the device,
not from the gateway. The desktop app does not use push. See [push.md](push.md).

### Identity server (only if you invite by email)

Inviting somebody by email address needs an identity server: the one your
account names, or else the one your homeserver suggests (you can change or
turn it off under Settings → Account). Only when you invite by email,
Hardline asks your homeserver for a short-lived OpenID token, registers it
with the identity server, accepts its terms after asking you, and sends it a
**hash** of the email address to look up whether it belongs to a Matrix
account. If it does not, your homeserver hands the **address itself** to the
identity server, with the room, so that it can email the invitation. If the
lookup fails, nothing more is sent.

### Problem reports

**Report a problem** sends nothing by itself. It opens a new GitHub issue in
your browser, filled in with what you wrote, the Hardline version and your
operating system, for you to read and submit. The app log is never put in the
issue; you can copy it or save it to a file and add it yourself. Tokens, keys,
passwords and message text are taken out of it. User, room and event IDs,
e-mail addresses, public IP addresses and the user name in file paths are
replaced by stand-ins such as `@user-1:server-1`, the same one each time.
Server addresses in web addresses stay in. Outside debug builds, the console
output gets the same treatment.

### Proxy

If you set a proxy under Settings → System, everything above except calls
goes through it, and the proxy sees which servers Hardline talks to. The
connections themselves stay encrypted end to end with those servers (HTTPS).

### Nobody else

Apart from the destinations above — and the sites of links, only as described
under *Link previews* — there are no outbound destinations. There is no
analytics endpoint and no error-reporting endpoint.

## Device access

Hardline asks the operating system for these only when you use the matching
feature:

| Capability | When | Notes |
|---|---|---|
| **Microphone** | When you join a call, change input device in settings, or record a voice message. Enumerating devices may require permission. | Captured audio goes only to the call server for that call, or, for a voice message, into the message you send. Muting stops transmission. While the noise gate holds your microphone shut, Hardline keeps reading it so it can open again when you speak, through a connection from your computer to itself that sends nothing over the network. |
| **Keyboard and mouse (push to talk)** | Only while you are in a call with push to talk switched on and a key chosen. | On Windows, Hardline registers for raw keyboard input (or mouse input, for a mouse button) so the key works inside other programs. Windows then shows Hardline every key press; all but the chosen key are dropped immediately in the native part of the app and never stored, logged or sent anywhere. The key is not taken away from other programs. On macOS and Linux, the key only works while Hardline is in front, and nothing is read outside its window. |
| **Mouse buttons (hotkeys)** | Only while a system-wide hotkey is bound to a mouse button: for the call hotkeys during a call, for the overlay's while the overlay is switched on. | Hardline watches the mouse so the button works inside other programs: raw mouse input on Windows, an event monitor on macOS, XInput on Linux with X11. Every press but those of the bound buttons is dropped immediately in the native part of the app, and so is all movement; nothing is stored, logged or sent anywhere. The button is not taken away from other programs. |
| **Camera** | Only when you turn your camera on in a call. | Off by default; never enabled without an explicit action. |
| **Screen sharing** | Only when you start a screen share and pick a source, or press the screen-share hotkey. | You choose the specific screen or window. The hotkey, by default, shares the window that is in front when you press it (or its screen, if you chose that); to find it, Hardline asks Windows which window is in front. |
| **System audio** | Only as part of a screen share, when you enable it. | On Windows, loopback capture of the shared application's audio (all audio except Hardline's own when a whole screen is shared). On Linux with Wayland, a separate setting, also off by default: the audio of every program except Hardline, recorded per program through the sound server, because the desktop does not tell Hardline what was picked. |
| **Clipboard** | When you paste into the composer or use `Paste from clipboard`, or copy from the app. | Read only on an explicit paste. |
| **Drag and drop** | When you drop a file onto the window. | Reads the dropped file, including virtual files that have no path on disk. |
| **File dialogs** | When you attach a file or save one. | Only the files you pick. |
| **Notifications** | When a message arrives that your push rules say should notify you, unless you turned notifications off under Settings → Notifications. | The room name, the sender and — unless you turned previews off — the start of the message are handed to the operating system, which may keep them in its notification history (Windows Action Center, macOS Notification Center, your Linux desktop's notification daemon), outside Hardline's encryption. On Windows, the first notification registers Hardline's app id under `HKCU\Software\Classes\AppUserModelId`. macOS asks for permission the first time. |

Hardline does not run in the background, does not register a startup entry, and
does not capture audio, video or the screen when you have not started a call, a
share or a voice message.

## Removing your data

- **Sign out of an account:** Hardline deletes that account's database file and
  its cached attachment directory, and removes its entry from the account list.
  See `deleteAccountStorage` in `lib/bootstrap/matrix_bootstrap.dart`.
- **Remove everything:** sign out of all accounts, close Hardline, and delete
  the application data directory named above, and the `hardline-open` folder
  in your temporary directory if you have used **Open with default app**.
- **Search index only:** `Settings → Chat → Delete index…`.
- **If you have forgotten the on-device passphrase:** the lock screen at
  startup offers to erase every account stored here and start over. That is a
  deletion, not a recovery — you can sign in again afterwards, but the Megolm
  keys that were in the store are gone, so history in encrypted rooms that no
  other device of yours holds keys for stays unreadable.
- Deleting local data does not delete anything from your homeserver. To remove
  data there, use your homeserver's own account management, and revoke sessions
  from **Settings → Sessions** or from another client.

## Children

Hardline is a general-purpose communication client and is not directed at
children. Whether an account may be created is a matter for the homeserver
operator.

## Changes

This file is versioned in the repository. Each release ships the copy that was
current when it was built, and the history is visible in the source repository.

## Contact

Security issues: see [`SECURITY.md`](../SECURITY.md).

Anything else: <https://github.com/tMein1337/hardline/issues>

## A note on scope

The developer of Hardline does not operate any service that processes user data
for this application, and therefore does not act as a controller or processor
for your messages. If that ever changes — telemetry, crash reporting, a hosted
sign-in, a relay, or any other developer-operated service — it will be
documented here **before** it is enabled, and it will be subject to a separate
data-protection review.
