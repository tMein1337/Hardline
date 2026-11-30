# Hardline

An independent desktop client compatible with the Matrix protocol, written in
Flutter. Primary target is Windows desktop.

Hardline is not published, sponsored or endorsed by The Matrix.org Foundation
C.I.C., and is not affiliated with it. It speaks the Matrix protocol; that is
the whole of the relationship. "Matrix" and "Flutter" are the trademarks of
their respective owners.

Written in English to match the code comments.

## License

Hardline is free software under the **GNU Affero General Public License,
version 3 or later** (`AGPL-3.0-or-later`).

- Full text: [`LICENSE`](LICENSE)
- What it covers, and what it does not:
  [`PROJECT-LICENSING-NOTICE.md`](PROJECT-LICENSING-NOTICE.md)
- Third-party components and their own licenses:
  [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)

It comes with **no warranty**, to the extent permitted by applicable law.

Every binary release is published alongside the exact corresponding source for
that build — see [`RELEASING.md`](RELEASING.md) and [`SOURCE.md`](SOURCE.md).
The running application shows its own version, commit and source link under
**Settings → About**.

| | |
|---|---|
| Privacy | [`PRIVACY.md`](PRIVACY.md) |
| Security reports | [`SECURITY.md`](SECURITY.md) |
| Contributing | [`CONTRIBUTING.md`](CONTRIBUTING.md) |

## Design

A black panel with an orange accent, borrowing the conventions of an airliner
glass cockpit: surfaces separated by very little luminance, structure from thin
rules rather than a staircase of greys, and a small set of instrument colours
that mean the same thing everywhere — **green** normal, **amber** caution,
**red** warning, **cyan** reference, **orange** the accent and the current
selection.

Themes are user-editable and the three built-ins — *Flight Deck*, *Night Ops*
and *Day Panel* — are ordinary entries in the theme library, not a privileged
kind. See "Custom themes" in [notes.md](notes.md).

## How to Install

### Windows

Download from the [Releases page](https://github.com/tMein1337/Hardline/releases).
Two forms of the same build are published:

- **Installer** — `hardline-<version>-windows-setup.exe`. Double-click and follow
  the prompts. If the build is unsigned you may get a SmartScreen warning; the
  release notes say whether it is signed.
- **Portable** — `hardline-<version>-windows.zip`. Extract it anywhere and run
  `hardline.exe`. Keep the folder together — the DLLs and data beside the `.exe`
  are part of the app, and the bare `.exe` will not run on its own.

Verify the download against the SHA-256 published in the release notes. Every
release is accompanied by the exact source it was built from.

### NixOS (flakes)

Add it to your system. In your flake:

```nix
inputs.hardline.url = "github:tMein1337/Hardline";
```

then, in your `nixosSystem` modules:

```nix
imports = [ inputs.hardline.nixosModules.default ];
programs.hardline.enable = true;
```

and `sudo nixos-rebuild switch`. The module also adds Hardline's binary cache
to your Nix settings, so from then on the app is downloaded rather than built
(see [The binary cache](#the-binary-cache)). Needs
`hardware.graphics.enable = true` (usually already on) to render.

To try it without installing anything, or on a **non-NixOS** distro, see
[Run on Linux with Nix](#run-on-linux-with-nix). The overlay and more detail are
under [Consuming this flake](#consuming-this-flake).

### Run on Linux with Nix

The flake ships a hermetic package, so no toolchain, checkout or dev shell is
needed:

```
nix run github:tMein1337/Hardline
```

Without [the binary cache](#the-binary-cache) set up, this builds the app from
source first.

This targets **NixOS**, where the GPU driver lives at `/run/opengl-driver/lib`
(the wrapper puts it on the library path). On a **non-NixOS** distro a Nix-built
GL app cannot see the host driver, so launch it through
[nixGL](https://github.com/nix-community/nixGL):

```
nix run --impure github:nix-community/nixGL#nixGLIntel -- \
  nix run github:tMein1337/Hardline
```

(Use `#nixGLNvidia` / the variant matching your GPU.) For development,
`nix develop` gives the same build/run environment (see `NIX-PACKAGING.md`).

### Consuming this flake

Add it as an input and install the package, the overlay, or the NixOS module:

```nix
{
  inputs.hardline.url = "github:tMein1337/Hardline";
  # Optional: build against your nixpkgs instead of the one in Hardline's
  # flake.lock (see below).
  # inputs.hardline.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { nixpkgs, hardline, ... }: {
    # a) directly:
    #    environment.systemPackages = [ hardline.packages.x86_64-linux.default ];
    # b) via the overlay:  nixpkgs.overlays = [ hardline.overlays.default ];
    #                      environment.systemPackages = [ pkgs.hardline ];
    # c) via the module:   imports = [ hardline.nixosModules.default ];
    #                      programs.hardline.enable = true;
  };
}
```

**Which nixpkgs it is built with.** The package builds against any nixpkgs
from 26.05 on; CI checks the locked revision, `nixos-unstable` and the current
stable release. It brings what used to tie it to one revision with it (Flutter
3.44 and the pub source builders), so you choose:

- `packages.*` and the module's default package use the nixpkgs in Hardline's
  `flake.lock`. That build is the one in the binary cache, so nothing is
  compiled; the cost is a second copy of the system libraries it links
  (GTK, glib, Mesa, …) next to your own.
- `inputs.hardline.inputs.nixpkgs.follows = "nixpkgs"` builds those same
  outputs against your nixpkgs instead, and the overlay always does. The app
  then shares your system libraries, but it is built on your machine: the
  cache only holds the locked build. On a nixpkgs without Flutter 3.44
  (26.05) that includes building the Flutter SDK itself.

The module takes any of them: `programs.hardline.package = pkgs.hardline;`
with the overlay, for example.

### The binary cache

CI pushes every build of `main` and of each release to
[`hardline.cachix.org`](https://hardline.cachix.org). Nix only uses a cache
the system configuration trusts; a flake can suggest one (this flake does, in
`nixConfig`), but Nix applies that only for a user in `trusted-users`, and
only when they pass `--accept-flake-config` or confirm the prompt. That is
deliberate: a cache can hand out any binary it likes, so only root decides
which ones count. No flake can switch it on for you.

- **NixOS with the module:** nothing to do; `programs.hardline.enable` adds the
  cache (turn that off with `programs.hardline.binaryCache.enable = false`).
  The rebuild that first enables it still compiles once, since the setting
  takes effect only after the switch. To download even then, pass the cache
  for that one run:

  ```
  sudo nixos-rebuild switch \
    --option extra-substituters https://hardline.cachix.org \
    --option extra-trusted-public-keys hardline.cachix.org-1:uT6o7En8gf05Q8TDpkEQcNPxlNAy74koJkuLUX3/WAQ=
  ```

- **NixOS without the module**, in your configuration:

  ```nix
  nix.settings.substituters = [ "https://hardline.cachix.org" ];
  nix.settings.trusted-public-keys = [ "hardline.cachix.org-1:uT6o7En8gf05Q8TDpkEQcNPxlNAy74koJkuLUX3/WAQ=" ];
  ```

- **Any other system with Nix:** add these two lines to `/etc/nix/nix.conf`
  and restart the Nix daemon (or run `sudo cachix use hardline`, which does the
  same):

  ```
  extra-substituters = https://hardline.cachix.org
  extra-trusted-public-keys = hardline.cachix.org-1:uT6o7En8gf05Q8TDpkEQcNPxlNAy74koJkuLUX3/WAQ=
  ```

After that, plain `nix run github:tMein1337/Hardline` downloads the app,
with no flags.

## TODO

Outstanding work - verifications that still need a second client or a second
machine, one known bug, the Nix packaging items, platform support, and ideas -
is in [`TODOs.md`](TODOs.md).

## Notes

Why the code is shaped the way it is - protocol quirks, SDK limitations,
platform traps, and the decisions taken around them - is in
[`notes.md`](notes.md).

It covers the activity summary, accounts and verification, file attachments,
custom themes, the voice architecture, the call grid, and the always-on-top
call overlay.
