<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# About the release downloads

What holds for every release, so the release notes need not repeat it.

## Requirements

- **Windows** 10 version 1809 (x64) or later
- **macOS** 12 or later, Apple silicon or Intel
- **NixOS** x86_64 (other Linux distributions with Nix via nixGL, see
  [nix.md](nix.md))
- A Matrix account on any homeserver, or make one in the app

## Opening an unsigned build

The Windows and macOS builds are not signed by a certificate authority, so the
system cannot confirm who built them. Check the SHA-256 (below) instead.

- **Windows:** SmartScreen warns that the publisher is unknown. Click **More
  info**, then **Run anyway**.
- **macOS 15 and later:** open the app once, then go to **System Settings →
  Privacy & Security** and click **Open Anyway**.
- **macOS 14 and earlier:** right-click the app, **Open**, **Open**.

## Checking a download

Each release has `SHA256SUMS.txt` attached and lists the same values in its
notes. The in-app updater checks against that file and its signature,
`SHA256SUMS.txt.sig`.

- Windows: `Get-FileHash <file> -Algorithm SHA256`
- macOS: `shasum -a 256 <file>`

If the value does not match, do not run the program.

Release tags are signed with an SSH key and show as Verified on GitHub. The
same key signs `SHA256SUMS.txt` (from releases after 1.0.0-beta.1), which
covers the binaries.

## Source code

Hardline is free software under the GNU Affero General Public License, version
3 or later. For every release you can get the exact source it was built from:

- the `Source code` archives attached to the release,
- the tagged commit (`git checkout vX.Y.Z`),
- `hardline-vX.Y.Z-dependencies.zip`, with every package in `pubspec.lock`.

How each platform is built: [releasing.md](releasing.md).

## Privacy, licence, security

- No telemetry, analytics or crash reporting. See [`PRIVACY.md`](../PRIVACY.md).
- Copyright (C) 2026 Mein1337, AGPL-3.0-or-later, with **no warranty**.
  Third-party components keep their own licences:
  [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md).
- Hardline is not affiliated with The Matrix.org Foundation, Google, Apple or
  the NixOS Foundation.
- Security problems: not as a public issue, see [`SECURITY.md`](../SECURITY.md).
