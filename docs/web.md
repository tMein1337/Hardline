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
- notifications while the app is closed (Web Push)
- voice messages, local search (the server still searches
  unencrypted rooms), exporting and importing room keys
- calls: their encryption runs in a worker script the web build does not
  ship yet

What a browser cannot do is left out of the app there, not greyed out: call
buttons, the microphone in the composer, the Media tab, and the settings pages
Voice and video, Overlay, Hotkeys, System and Updates. The language is chosen
under Appearance instead.

An account is open in one tab at a time; a second tab says so.

## Stay logged in

**Stay logged in** on the sign-in page is off by default, for a computer that
is not yours. Off, the account lasts as long as its tab: closing the tab, or
switching to another account, ends the session at the homeserver and deletes
the account's messages, keys and settings from the browser. Reloading keeps
it. Tick the box on your own device to stay logged in until you log out; it
can be changed later under **Security**.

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

To update, replace the folder's contents with a newer build. Open tabs pick
up the new version when they are reloaded.

## Docker

Each release is also a Docker image, `ghcr.io/tmein1337/hardline-web`: nginx
with the files and the headers under [Serving](#serving), on port 8080
behind your HTTPS proxy. Setup, Compose example and settings:
[`docker.md`](docker.md).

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
app's background reaches under the status bar and the home indicator, and
the app itself keeps clear of both.

## Building

Needs Rust nightly with `rust-src` and the `wasm32-unknown-unknown` target,
`wasm-pack`, and `flutter_rust_bridge_codegen` in the version of
`flutter_rust_bridge` in `pubspec.lock`. The CI workflow `web.yml` shows the
exact commands and uploads the result as `hardline-web`.

```sh
flutter pub get
tool/web/build_vodozemac.sh   # vodozemac for the browser, into web/pkg/
tool/web/fetch_fonts.sh       # fallback fonts, into web/fallback-fonts/
flutter build web --release
```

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
		Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-eval' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' data: blob:; font-src 'self'; connect-src 'self' blob: https://matrix.example.org; worker-src 'self' blob:; manifest-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'none'; object-src 'none'"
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
  up there. Add the LiveKit JWT service and SFU of your homeserver once calls
  are used.
- `blob:` in `connect-src`: a file picked for sending or as a picture is
  read through its `blob:` address.
- `'unsafe-eval'` is needed by the loader of the encryption library
  (flutter_rust_bridge evaluates a short script to find it).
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
the browser's IndexedDB, not encrypted by Hardline itself. On an iPhone it is
protected by the phone's own encryption, as every app's data is.
