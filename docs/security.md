<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Security policy: details

How to report a problem is in [`SECURITY.md`](../SECURITY.md). This page
holds the rest.

## If private reporting does not work for you

Open a public issue containing **only** the words "security contact request"
and no details.

## Coordinated disclosure

Please do not publish details while a report is still open. If a report
concerns the Matrix protocol itself, the Matrix Dart SDK, `vodozemac`, LiveKit
or the Flutter engine rather than Hardline's own code, it belongs with that
project; report it there.

## Supported versions

Only the **latest released version** is supported. There are no backports to
older releases.

## Scope

In scope — Hardline's own code:

- Handling of access tokens and encryption keys.
- Session teardown on sign-out.
- Parsing of untrusted input: room content, attachment filenames and MIME types,
  imported `.theme.json` files, URLs, and Matrix identifiers.
- Anything that causes secrets to be written to logs.
- The integrity of the release process and its published artifacts.

Out of scope:

- Your homeserver, or any call/SFU server. Those belong to their operators.
- Vulnerabilities in third-party dependencies with no Hardline-specific impact.
  Report those upstream.
- Anything requiring an attacker who already has administrator access to the
  machine, or physical access to an unlocked session.

## Known limitations

Stated plainly, because they are design positions rather than oversights:

- **The local database is encrypted with a key the system keeps for you.**
  On Windows (DPAPI) and on Linux with a Secret Service (GNOME Keyring,
  KWallet), every account's database is encrypted by default with a random
  key that only your user on this machine can unlock, so a copied file is
  useless on its own. Code running as you can still ask the system for that
  key. On macOS, and on Linux without a Secret Service, the database is
  protected by the app sandbox or file permissions and full-disk encryption.
  `Settings → Security` can set a passphrase instead — see
  [`docs/privacy.md`](privacy.md) for what that does and does not cover.
  Three limits of it are worth stating here:
  - It protects the files **at rest**. It does nothing against code running as
    you while the app is unlocked, which holds the passphrase in memory.
  - The passphrase is not recoverable. Hardline does not escrow it anywhere; a
    forgotten one means erasing the stored data.
  - Turning it on **cannot erase plaintext already written**. The database is
    re-encrypted in place, and fragments of the previous contents may remain in
    unused disk space. Full-disk encryption is what covers that.
- **The Nix/Linux package encrypts the same way.** It builds SQLite3 Multiple
  Ciphers from source rather than downloading it, at the same version and with
  the same cipher as the other platforms. A build that somehow lacked the
  cipher would refuse to enable the feature rather than appear to encrypt and
  write plaintext. See [`docs/nix.md`](nix.md).
- **The update check trusts GitHub.** Hardline asks the GitHub Releases API of
  this repository for newer versions (it can be turned off under Settings →
  Updates). Before installing, it checks the downloaded file against the
  release's `SHA256SUMS.txt`, and that file against `SHA256SUMS.txt.sig`, an
  SSH signature made with the maintainer's key outside GitHub. A release
  whose files and checksums were replaced together fails the signature and is
  not installed. Windows setups are not Authenticode-signed, and nothing is
  installed without a click. The Nix
  package and the zip archives are never updated by the app. See
  `lib/features/updates/`.
- **Release signing:** see [`docs/releasing.md`](releasing.md) for the signing and
  checksum status of the current release, and always verify the published
  SHA-256 checksum of what you downloaded.
- **Call servers are nominated by the room, not by you.** Joining a call sends
  a Matrix OpenID token for your account to the SFU token service advertised in
  the room's MatrixRTC state, which any room member can set. That token grants
  no account access, but it is a verifiable assertion of your identity and it
  reveals your IP address. Hardline requires HTTPS for that address, rejects
  embedded credentials, and prefers a call server on your own homeserver when
  one is offered; it cannot refuse third-party call servers outright, because a
  call is hosted on exactly one SFU and everybody in it must reach the same
  one. See `lib/features/voice/focus_policy.dart`.
