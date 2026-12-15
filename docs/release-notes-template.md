<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Release notes template

The GitHub release body. Keep everything above the first `<details>` short:
most readers stop there. The app reads only the bullets under "Quick patch
notes" (see `lib/features/updates/patch_notes.dart`). What is the same for
every release lives in [releases.md](releases.md) and is only linked.

Copy from the line below.

---

# Hardline X.Y.Z

### Quick patch notes

- Five to eight bullets, one line each, in user words

---

*(Pre-releases only, one sentence:)* **Pre-release.** Offered only on the
Pre-releases update channel (Settings → Updates).

## Download

| File | For |
|---|---|
| `hardline-X.Y.Z-windows-setup.exe` | Windows, installer |
| `hardline-X.Y.Z-windows.zip` | Windows, portable |
| `hardline-X.Y.Z-macos.dmg` | macOS |
| `nix run github:tMein1337/Hardline/vX.Y.Z` | NixOS |

Unsigned builds, checksums, requirements, source and licence:
[About the release downloads](https://github.com/tMein1337/Hardline/blob/main/docs/releases.md).

<details>
<summary>All changes</summary>

The full list, grouped by area (design, messages, rooms, account, system).

</details>

<details>
<summary>Checksums and build details</summary>

SHA-256 of every attached file, `hardline.exe` and the Nix store path (same
values as `SHA256SUMS.txt`).

Tagged commit, new direct dependencies, the nixpkgs revision from
`flake.lock`.

Build provenance table (version, tag, commit, Flutter, Dart, toolchain, runner
per platform) and links to the workflow runs.

</details>
