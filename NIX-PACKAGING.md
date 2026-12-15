<!--
SPDX-FileCopyrightText: 2026 Mein1337
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Packaging Hardline for Nix / nixpkgs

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

## Status: `nix run` works (`flake.nix`)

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

The two blockers are solved with two builders of our own:

- **libwebrtc (Blocker 1)** — `nix/source-builders/flutter_webrtc.nix`
  pre-fetches the exact prebuilt release as a fixed-output derivation and drops
  both the zip and the pre-extracted `third_party/libwebrtc/` into the package
  source, so the plugin's CMake download guard is skipped and nothing is written
  at build time.
- **cargokit / rustup (Blocker 2)** — `flutter_vodozemac` 0.6.0 is not in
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

---

## Appendix: original investigation notes

The material below is the pre-implementation analysis. It is kept for context; the
shipped approach above (nixpkgs source builders) supersedes the hand-rolled
`patchelf` / `importCargoLock` sketch here.

## What works today (`flake.nix`)

`nix develop` (or direnv via `.envrc`) gives a shell where `flutter run -d linux`
both **builds and runs** (verified: the window shows and E2EE initialises). It
fixes five distinct NixOS breakages, each of which failed differently:

1. **Rust toolchain for cargokit** *(build fails loudly).* `flutter_vodozemac`
   and `super_native_extensions` compile Rust through *cargokit*, which invokes
   `rustup` directly. The shell provides `rustup` and installs a default `stable`
   toolchain on first entry. (nix-ld — already enabled on this host — is what
   lets rustup's downloaded binaries run.)
2. **`libwebrtc.so`'s native link deps** *(link fails loudly).* flutter_webrtc
   ships a prebuilt `libwebrtc.so` whose `DT_NEEDED` list (`libgbm.so.1`,
   `libdrm.so.2`, the `libX11*` set, glib, libstdc++) isn't on NixOS' default
   search path → `undefined reference to gbm_create_device` / `drmGetDevices2`.
   On `LD_LIBRARY_PATH` (nix-ld reads it at runtime too). `libpulse` is included
   as well — enables flutter_webrtc's system-audio loopback and silences its
   CMake warning — and its `libpulse-simple` plays the call join/leave cues
   (`dlopen`'d by bare name; without it the cues are silently skipped).
3. **GPU driver for rendering** *(silent — app runs, no window).* Foreign GL
   apps need the system's mesa driver at `/run/opengl-driver/lib`; without it EGL
   has no backend, Flutter renders no frame, and on Wayland a bufferless surface
   is never shown. Prepended to `LD_LIBRARY_PATH`.
4. **`libsqlite3.so`** *(silent — throws before `runApp`, so no window).*
   `sqflite_common_ffi` opens the Matrix store via a bare-name `dlopen`. Added
   via `pkgs.sqlite`. The hermetic package links SQLite3 Multiple Ciphers by
   absolute path instead; see "The store cipher on Nix" below.
5. **The app's own bundled Rust libs** *(silent — E2EE quietly disabled).*
   `libvodozemac_bindings_dart.so` lives in `build/…/bundle/lib` and is
   `dlopen`'d by bare name, but the Flutter runner leaves the executable with no
   usable RUNPATH under Nix. The shell adds the bundle lib dirs to
   `LD_LIBRARY_PATH`.

This is the reproducible *build+run environment*. The `devShell` is intentionally
inert on non-NixOS distros, where these libraries live in standard paths.

> The three *silent* failures (3–5) are the instructive ones: nothing errored in
> the build, the process ran happily, and the only symptom was "no window". They
> are also what the hermetic package must handle at **runtime** — via
> `patchelf`/`makeWrapper` (baking rpaths + `/run/opengl-driver/lib`), not
> `LD_LIBRARY_PATH`.

> Note: `flutter` is taken from your ambient (home-manager) install, not the
> shell. nixpkgs' `flutter` is currently **3.41.9**, whose bundled Dart predates
> this app's `sdk: ^3.12.2`. The hermetic package below must pin a flutter whose
> Dart is ≥ 3.12.2 (your working toolchain is 3.44.4 / Dart 3.12.2).

## Goal: a hermetic `packages.default` (`buildFlutterApplication`)

nixpkgs builds run in a sandbox with **no network**. Two dependencies fetch from
the network mid-build and are the whole difficulty. Everything else is standard
`flutter.buildFlutterApplication` (it consumes `pubspec.lock` and computes an
FOD for the pub cache).

### Blocker 1 — flutter_webrtc downloads a prebuilt `libwebrtc.so`

- **Where:** `flutter_webrtc/third_party/CMakeLists.txt` reads
  `third_party/libwebrtc_version.ini` (`binary_version`, `download_url`) and
  composes
  `"<download_url>/<binary_version>/libwebrtc-linux-x64-release.zip"`,
  saving to `third_party/downloads/<asset>.zip` and extracting into
  `third_party/libwebrtc/`. For this app that resolves to:
  ```
  https://github.com/webrtc-sdk/libwebrtc/releases/download/libwebrtc.m150.7871.07/libwebrtc-linux-x64-release.zip
  ```
- **Fix:** pre-fetch it as a fixed-output derivation and drop it where CMake
  expects it *before* the build, so the guarded download is skipped:
  ```nix
  libwebrtcZip = pkgs.fetchurl {
    url = "https://github.com/webrtc-sdk/libwebrtc/releases/download/libwebrtc.m150.7871.07/libwebrtc-linux-x64-release.zip";
    hash = "sha256-AAAA…";   # fill from the first build's mismatch error
  };
  ```
  Then in the app derivation, `preBuild`/`postPatch`:
  ```sh
  mkdir -p <plugin>/third_party/downloads
  cp ${libwebrtcZip} <plugin>/third_party/downloads/libwebrtc-linux-x64-release.zip
  ```
  Confirm `third_party/CMakeLists.txt` guards on `if(NOT EXISTS ${ZIPFILE})`
  (skip download when the zip is present); patch that guard if needed.
- **Runtime:** instead of relying on `LD_LIBRARY_PATH`, patch the shipped lib so
  the packaged binary is self-contained:
  ```sh
  patchelf --add-rpath ${lib.makeLibraryPath [ libgbm libdrm glib gtk3 stdenv.cc.cc.lib
      libx11 libxcomposite libxdamage libxext libxfixes libxrandr ]} \
    $out/.../lib/libwebrtc.so
  ```
  or add those to the wrapped executable's `runtimeDependencies` /
  `makeWrapper --prefix LD_LIBRARY_PATH`.

### Blocker 2 — cargokit (vodozemac + super_native_extensions) fetch crates

- **Where:** both plugins carry a `rust/Cargo.lock`
  (`flutter_vodozemac-0.6.0/rust/Cargo.lock`,
  `super_native_extensions-0.9.1/rust/Cargo.lock`). cargokit runs `cargo build`,
  which downloads crates, and drives `rustup` — both impossible in the sandbox.
- **Fix (approach):**
  1. Vendor each lockfile offline with `pkgs.rustPlatform.importCargoLock`
     (or `fetchCargoVendor`) → a `.cargo/config.toml` pointing at the vendored
     registry.
  2. Provide a real toolchain via `pkgs.rustPlatform`/`rustc`+`cargo` (or a
     pinned `rustc` from `rust-overlay`) and force cargokit onto it instead of
     rustup. cargokit honours `CARGOKIT_*` env and can use a "precompiled" /
     system-cargo path; the reliable route in nixpkgs is to set
     `CARGO_HOME`/`RUSTUP_HOME` and a cargo config so no network/rustup call is
     made. This is the part that needs iteration — cargokit's rustup assumption
     is the friction point (see `cargokit/build_tool/lib/src/rustup.dart`).
  3. Because there are **two** cargokit plugins, expect two vendor derivations.

### Skeleton to start from

```nix
packages.default = pkgs.flutter.buildFlutterApplication {
  pname = "hardline";
  version = "0.1.0";
  src = ./.;
  autoPubspecLock = ./pubspec.lock;         # pub deps FOD

  nativeBuildInputs = [ pkgs.pkg-config pkgs.patchelf /* + cargo/rustc */ ];
  buildInputs = runtimeLibs;                # same list as the devShell

  # postPatch: drop libwebrtcZip into third_party/downloads (Blocker 1)
  # + wire vendored cargo registries for the two rust plugins (Blocker 2)
  # postFixup: patchelf --add-rpath runtimeLibs into the bundled libwebrtc.so
};
```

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

- Prefer `patchelf`/`makeWrapper` over `LD_LIBRARY_PATH` so the result runs
  outside any dev shell.
- A nixpkgs submission for an app bundling a prebuilt `libwebrtc.so` will draw
  review scrutiny (binary blob, `webrtc-sdk` provenance). A personal flake
  `packages.default` is the pragmatic first destination; upstreaming is a later
  step once the two blockers above build reproducibly.
