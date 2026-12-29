<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Hardline on Nix

This documents the Nix support: a hermetic `packages.default` that anyone can run
with `nix run github:tMein1337/Hardline`, plus the `devShell` used for local work.

## Using the flake

The README covers the usual install. Everything else about using the flake is here.

### Non-NixOS Linux

The package targets **NixOS**, where the GPU driver lives at `/run/opengl-driver/lib`
(the wrapper puts it on the library path). On a **non-NixOS** distro a Nix-built
GL app cannot see the host driver, so launch it through
[nixGL](https://github.com/nix-community/nixGL):

```
nix run --impure github:nix-community/nixGL#nixGLIntel -- \
  nix run github:tMein1337/Hardline
```

(Use `#nixGLNvidia` / the variant matching your GPU.) For development,
`nix develop` gives the same build/run environment.

### Consuming the flake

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

**The locked nixpkgs must not be older than your system's.** The GPU driver
under `/run/opengl-driver` comes from your system and is loaded into
Hardline's process, which runs on the glibc of Hardline's nixpkgs. A driver
built against a newer glibc fails to load, EGL is left without a driver,
and Hardline aborts at start with
`No provider of eglGetPlatformDisplayEXT found`. If you see that, use
`inputs.hardline.inputs.nixpkgs.follows = "nixpkgs"` or the overlay until the
lock catches up.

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

---

## How the package is built

`packages.default` is a hermetic `flutter.buildFlutterApplication`
(`nix/package.nix`). Both network-fetching build steps are pinned; the build runs
with no network in the sandbox and the result is self-contained (verified: it
loads every native lib and reaches GTK display init).

It builds against any nixpkgs from 26.05 on, not only the revision in
`flake.lock`: `packages.*` uses the locked one (or the consumer's, with
`inputs.hardline.inputs.nixpkgs.follows`), the overlay uses the consumer's own.
CI builds all three (locked, `nixos-unstable`, the current stable release) on
every change and weekly. Nothing the build needs is taken from nixpkgs by
version:

- **Flutter** — `nix/flutter/` selects Flutter 3.44 (Dart 3.12, which satisfies
  `sdk: ^3.12.2`; the line the Windows and macOS releases use). It is
  `flutter344` from the calling nixpkgs when that has it; a nixpkgs without it
  (26.05 ships at most 3.41) builds the same SDK with its own
  `flutterPackages.mkFlutter` from nixpkgs' version data and patches for
  3.44.4, vendored in `nix/flutter/`. Not `pkgs.flutter`, which is whatever
  nixpkgs calls stable (3.47 at the locked revision, 3.50 later).
- **Source builders** — every pub package that needs native work gets a
  builder from `nix/source-builders/`, passed as `customSourceBuilders`, which
  take precedence over nixpkgs' own. nixpkgs' copies change between revisions
  (26.05's `sqlite3` builder patches a file `sqlite3` 3.5 no longer has; newer
  ones download an extra library with no hash for our version), so four of
  them (`matrix`, `sqlite3`, `super_native_extensions`, `xdg_directories`) are
  vendored unchanged from the locked nixpkgs. nixpkgs' files are MIT
  (`nix/COPYING.nixpkgs`).

Two network-fetching steps are replaced by builders of our own:

- **libwebrtc** — `nix/source-builders/flutter_webrtc.nix`
  pre-fetches the exact prebuilt release as a fixed-output derivation and drops
  both the zip and the pre-extracted `third_party/libwebrtc/` into the package
  source, so the plugin's CMake download guard is skipped and nothing is written
  at build time. The plugin is a patched copy in `third_party/` (a pub path
  dependency), so the builder writes into the package's own directory inside
  the repository copy pub2nix hands it (`passthru.packageRoot`). RNNoise, which
  the plugin is built with, is source in that copy
  (`third_party/flutter_webrtc/third_party/rnnoise`): nothing to fetch.
- **cargokit / rustup** — `flutter_vodozemac` 0.6.0 is not in
  nixpkgs' builder (its map stops at 0.5.0), so
  `nix/source-builders/flutter_vodozemac.nix` mirrors it and adds the 0.6.0
  `cargoHash`; `super_native_extensions` uses nixpkgs' builder, vendored. Both
  compile the Rust with `rustPlatform.buildRustPackage` (offline, vendored) and
  replace cargokit's rustup-driven `cargokit.cmake` with a stub — so **no rustup
  and no crate downloads** happen during the Flutter build.

Runtime self-containment (replacing the devShell's `LD_LIBRARY_PATH`): the wrapper
(our own `wrapProgram` in `postFixup`, not `extraWrapProgramArgs`, whose string
form nixpkgs stopped passing through a shell after 26.05) adds the runtime libs, `/run/opengl-driver/lib` and the app's bundled `lib/`, and
`NIX_LDFLAGS = -rpath …` bakes the libwebrtc DT_NEEDED libs (libgbm/libdrm/X11/…)
into the binaries — which is also what lets the final executable *link* against
the prebuilt `libwebrtc.so` (GNU ld resolves a transitive shared-lib dep via
-rpath, not `-L`). NixOS-first; non-NixOS users launch via nixGL (see
[Non-NixOS Linux](#non-nixos-linux)).

## The store cipher on Nix

**Optional on-device encryption (`Settings → Security`) works on the Nix build,
with the same cipher and on-disk format as Windows and macOS.** A store
encrypted on one platform opens on the others.

**What it takes.** `pubspec.yaml` asks `package:sqlite3` for the
[SQLite3 Multiple Ciphers](https://github.com/utelle/SQLite3MultipleCiphers)
build — stock SQLite plus a page-level cipher behind `PRAGMA key`:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc
```

Everywhere else the package's build hook answers that by downloading a
prebuilt library from GitHub releases at build time, which the sandbox cannot
do. nixpkgs' own source builder for the package does not help: it rewrites only
the hook's *default* branch (`fromGitHub(LibraryType.sqlite3)` →
`LookupSystem('sqlite3')`), not the `sqlite3mc` one, so with the define above
the build simply failed resolving `github.com`. (Until this was fixed, this
document claimed the nixpkgs patch overrode the define and linked plain SQLite.
It never did; the Nix build was red from the day the define was added.)

**The fix**, in two parts:

1. `nix/sqlite3mc.nix` builds SQLite3 Multiple Ciphers from its tagged source
   as `libsqlite3mc.so`, at the version `package:sqlite3` ships prebuilt for
   the release in `pubspec.lock` (sqlite3 3.5.1 → SQLite3 Multiple Ciphers
   2.5.0, SQLite 3.53.4), with that package's own compile-time options. Its
   check phase keys a database with `chacha20`, confirms the file no longer
   starts with `SQLite format 3`, and confirms it will not read back without
   the key — the failure this library exists to rule out is a `PRAGMA key`
   that is accepted and ignored.
2. `flake.nix`'s `postPatch` rewrites the define for the sandbox to
   `source: system` with `name: <store path>/lib/libsqlite3mc.so`. A `name`
   that is an absolute path is loaded as exactly that file, so the app links
   this library and nothing found by search path.

`requireCipherSupport()` in `lib/core/storage/store_cipher.dart` still probes
for `sqlite3mc_version()` before it keys anything, so a build that ever lost the
library would refuse rather than write plaintext behind a padlock.

**When `sqlite3` moves**, re-read its CHANGELOG for the bundled SQLite3 Multiple
Ciphers version and re-pin `version` and `hash` in `nix/sqlite3mc.nix`
together; the compile-time options are in the package's `doc/hook.md`.

## Toward nixpkgs proper

- A nixpkgs submission for an app bundling a prebuilt `libwebrtc.so` will draw
  review scrutiny (binary blob, `webrtc-sdk` provenance). A personal flake
  `packages.default` is the pragmatic first destination; upstreaming is a later
  step.
