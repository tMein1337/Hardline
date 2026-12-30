<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# The web build

The same app, built for a browser, served from your own server. On an iPhone
or iPad, open it in Safari and add it to the home screen: it then runs as a
web app in its own window, with no App Store and no Apple developer account.

This is an early stage. Signing in with a password, syncing, and reading and
sending end-to-end encrypted messages work. Not yet:

- signing in through the browser (SSO, next-gen auth): password only
- voice messages, local search (the server still searches
  unencrypted rooms), exporting and importing room keys

What a browser cannot do is left out of the app there, not greyed out: the
microphone in the composer, the Media tab, and the settings pages Overlay,
Hotkeys, System and Updates. The language is chosen under Appearance instead.

## Calls

Room calls and one-to-one calls work as on the desktop, end-to-end encrypted.
What the browser lacks is left out by asking it, not by the screen size:

- Screen sharing goes through the browser's own picker; phone browsers
  cannot share. "Ask for audio when sharing" offers a tab's sound where the
  browser can (Chrome, Edge).
- The output device can be chosen where the browser allows it (not in
  Safari). The app volume and per-person volumes stop at 100%; iPhone and
  iPad do not offer them.
- Push to talk works only while the tab is in front. There is no overlay and
  no global hotkey.
- A refused, missing or busy microphone does not end the call: it goes on
  listen only, and a card says what to do and offers to try again.
- The browser plays call audio only after the page was tapped once; closing
  the tab during a call asks first.

On a phone the call fills the screen and shrinks to a green bar above the
tabs; Live now sits at the top of Home. The server's Content-Security-Policy
must allow the LiveKit hosts, see [Serving](#serving).

An account is open in one tab at a time; a second tab says so.

## Stay logged in

**Stay logged in** on the sign-in page is off by default, for a computer that
is not yours. Off, the account lasts as long as its tab: closing the tab, or
switching to another account, ends the session at the homeserver and deletes
the account's messages, pictures, keys and settings from the browser.
Reloading keeps it. Tick the box on your own device to stay logged in until
you log out; it can be changed later under **Security**.

Closing is noticed by a small service worker (`session_worker.js`), which
waits a few seconds to tell a closed tab from a reload. If the browser quits
at once, crashes, is offline or has no service workers (some private
windows), the next start of Hardline in that browser finishes the logout.
Without service workers, a reload logs you out too.
An account whose logout keeps failing is deleted from the browser after a
day all the same.

## Installing on your server

1. Get the files: build them as below, or download the artifact
   `hardline-web` from a run of the
   [Web workflow](https://github.com/tMein1337/Hardline/actions/workflows/web.yml)
   (signed in to GitHub) and unpack it.
2. Copy everything into a folder the web server serves, for example
   `/srv/hardline-web`. It can share the server with the homeserver, under
   its own name such as `hardline.example.org`. Always its own name, never a
   path under another site's: the browser keeps the session and the keys per
   name, readable by every page under it.
3. Serve it over HTTPS with the headers under [Serving](#serving).
4. Open the address and sign in with your homeserver and password.

To update, replace the folder's contents with a newer build (but keep your
`push.json`, if you have one). Open tabs pick
up the new version when they are reloaded.

## Docker

Each release is also a Docker image, `ghcr.io/tmein1337/hardline-web`: nginx
with the files and the headers under [Serving](#serving), on port 8080
behind your HTTPS proxy. Setup, Compose example and settings:
[`docker.md`](docker.md).

## Notifications

While the app is closed, messages arrive as push notifications, if your server
has a push gateway: [`push.md`](push.md). On an iPhone or iPad only the web app
on the Home Screen gets them.

## On a phone

- **iPhone and iPad:** open the address in Safari, tap Share, then
  **Add to Home Screen**. Hardline then opens in its own window, without
  Safari's bars.
- **Android:** open it in Chrome, then **Install app** in the menu.

Below 600 pixels wide the app switches to a phone layout; above that it is
the desktop layout chosen in Appearance. Home, Chats and You are tabs at the
bottom, a chat takes the whole screen, and what the desktop shows in side
cards and context menus comes up as sheets from the bottom. Hold a message
for its reactions and actions, swipe it to the right to answer it; hold a
room for its menu. Swipe a chat from the left edge or tap Back to leave it.
Every gesture has a button that does the same. As a home-screen web app the
app's background reaches under the home indicator, the status bar takes its
colour, and the app itself keeps clear of both.

iOS reads the style of the status bar only when the app is added to the Home
Screen. An icon added up to 1.0.0-beta.7 can keep a blur over the top of the
app until it is removed and added again. That may delete the app's data on
the phone, so have the recovery key at hand to sign in again.

Up to 1.0.0-beta.7, buttons could ignore taps after opening from such an icon,
while lists still scrolled. Updating the files on the server fixes that; the
icon can stay.

Themes with blurred cards get opaque ones here, because many phones cannot
blur them while scrolling. On a fast phone, turn on **Blur on this phone**
under Appearance.

## Building

Needs Rust nightly with `rust-src` and the `wasm32-unknown-unknown` target,
`wasm-pack`, and `flutter_rust_bridge_codegen` in the version of
`flutter_rust_bridge` in `pubspec.lock`. The CI workflow `web.yml` shows the
exact commands and uploads the result as `hardline-web`.

```sh
flutter pub get
dart run tool/write_build_info.dart  # version, commit and tag for About
tool/web/build_vodozemac.sh   # vodozemac for the browser, into web/pkg/
tool/web/fetch_fonts.sh       # fallback fonts, into web/fallback-fonts/
tool/web/build_e2ee_worker.sh # call encryption worker, web/e2ee.worker.dart.js
flutter build web --release
```

Built from a release tag, **Settings → About** has a **Release on GitHub**
button that opens that release; other builds leave it out. `dart run
tool/write_build_info.dart --reset` undoes the stamp in your checkout.

Before a release or after updating livekit_client, `node
tool/web/check_e2ee_worker.mjs` checks that the worker derives call keys as the
desktop and Element Call do. If it does not, encrypted calls connect but stay
silent.

`build/web/` is the whole app: static files, nothing runs on the server.

## Serving

Any web server will do. It must serve over HTTPS: over plain HTTP the
app refuses to start, because browsers give the locks that keep one account to
one tab (and the microphone, camera and notifications) only to secure pages.
`localhost` counts as secure. It must also serve `.wasm`
as `application/wasm`, which Caddy and current nginx do on their own.

Recommended headers, here for Caddy:

```caddy
hardline.example.org {
	root * /srv/hardline-web
	@hidden path */.*
	respond @hidden 404
	file_server
	header {
		Content-Security-Policy "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' data: blob:; font-src 'self'; connect-src 'self' blob: https://matrix.example.org; worker-src 'self' blob:; manifest-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'none'; object-src 'none'"
		X-Content-Type-Options nosniff
		Referrer-Policy no-referrer
		Cross-Origin-Opener-Policy same-origin
		Strict-Transport-Security "max-age=31536000"
	}
}
```

- `connect-src` names the homeservers the app may talk to. Listing only your
  own keeps the app from being pointed anywhere else. If your Matrix IDs use
  another domain than the homeserver (`@you:example.org` on
  `matrix.example.org`), list that domain too: the app looks the homeserver
  up there. For calls, add the LiveKit JWT service (`https://`) and the
  LiveKit server (`wss://`) your homeserver names under
  `org.matrix.msc4143.rtc_foci` in `/.well-known/matrix/client`.
- `blob:` in `connect-src`: a file picked for sending or as a picture is
  read through its `blob:` address.
- No `'unsafe-eval'`: the one line the loader of the encryption library
  would evaluate is answered by `web/flutter_bootstrap.js` instead.
- `frame-ancestors 'none'` keeps other sites from embedding the app. Without
  these headers `index.html` still brings a looser policy of its own (any
  HTTPS server in `connect-src`), and the app does not start inside another
  page; the headers are still what keeps it to your homeserver.

The app asks no one but your server and your homeserver for anything. Flutter
would load its renderer (CanvasKit) and its fallback fonts (Roboto, and Noto
for emoji, Chinese and other scripts) from Google, telling Google the
visitor's IP address on every visit; `web/flutter_bootstrap.js` points both at
your server instead. The fonts come from `tool/web/fetch_fonts.sh` (about
25 MB, every script Flutter knows; a browser loads only the ones a page
needs).

## What the server can do

The server sends the app's code on every start, so whoever controls it
controls the app: the signature check of the desktop updater has no
counterpart here. Run it on a server you trust, as you would the homeserver.

What the app keeps (the session, the encryption keys, the message cache) is in
the browser's IndexedDB, not encrypted by Hardline itself. Pictures and files
up to 10 MB are kept for a day in a cache of the account's own, 100 MB at most.
They never enter the browser's HTTP cache, which the app could not empty. On an
iPhone all of it is protected by the phone's own encryption, as every app's
data is. Logging out deletes it, and so does closing the tab unless
[Stay logged in](#stay-logged-in) is on.
