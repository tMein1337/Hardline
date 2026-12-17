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

- a layout for phone screens (it is the desktop layout)
- signing in through the browser (SSO, next-gen auth): password only
- notifications while the app is closed (Web Push)
- voice messages, local search, exporting and importing room keys
- calls (not tried in a browser yet)

An account is open in one tab at a time; a second tab says so.

## Building

Needs Rust nightly with `rust-src` and the `wasm32-unknown-unknown` target,
`wasm-pack`, and `flutter_rust_bridge_codegen` in the version of
`flutter_rust_bridge` in `pubspec.lock`. The CI workflow `web.yml` shows the
exact commands and uploads the result as `hardline-web`.

```sh
flutter pub get
tool/web/build_vodozemac.sh   # vodozemac for the browser, into web/pkg/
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
	file_server
	header {
		Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-eval' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' data: blob:; font-src 'self' https://fonts.gstatic.com; connect-src 'self' https://matrix.example.org https://fonts.gstatic.com; worker-src 'self' blob:; manifest-src 'self'; frame-ancestors 'none'; base-uri 'self'; object-src 'none'"
		X-Content-Type-Options nosniff
		Referrer-Policy no-referrer
	}
}
```

- `connect-src` names the homeservers the app may talk to. Listing only your
  own keeps the app from being pointed anywhere else. Add the LiveKit JWT
  service and SFU of your homeserver once calls are used.
- `'unsafe-eval'` is needed by the loader of the encryption library
  (flutter_rust_bridge evaluates a short script to find it).
- `fonts.gstatic.com`: Flutter fetches the Roboto text font and, for
  characters it lacks (emoji, Chinese, symbols), Noto fonts from Google. Each
  visit therefore tells Google the visitor's IP address. Bundling the fonts
  instead is planned.

The renderer (CanvasKit) comes from your server, not from Google's CDN:
`web/flutter_bootstrap.js` sets that.

## What the server can do

The server sends the app's code on every start, so whoever controls it
controls the app: the signature check of the desktop updater has no
counterpart here. Run it on a server you trust, as you would the homeserver.

What the app keeps (the session, the encryption keys, the message cache) is in
the browser's IndexedDB, not encrypted by Hardline itself. On an iPhone it is
protected by the phone's own encryption, as every app's data is.
