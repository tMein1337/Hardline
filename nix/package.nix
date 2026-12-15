# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# The hermetic package, built from whichever nixpkgs `pkgs` is: the one in
# this flake's lock for `packages.*` (or the consumer's, if they set
# `inputs.hardline.inputs.nixpkgs.follows`), the consumer's own for the
# overlay. Supported from nixpkgs 26.05 on; CI builds it against the locked
# revision, nixos-unstable and the current stable release.
#
# Uses nixpkgs' flutter.buildFlutterApplication, which consumes pubspec.lock,
# builds an FOD for the pub cache, and applies per-package "source builders"
# for pub packages that need native work. What used to tie the build to one
# nixpkgs revision now lives in this directory instead:
#   * flutter/          — the Flutter SDK (3.44), from the caller's nixpkgs
#                         when it has that version, built from vendored
#                         version data otherwise.
#   * source-builders/  — all six source builders the app needs. Four are
#     nixpkgs' own, vendored unchanged; two are ours:
#       - flutter_vodozemac: nixpkgs' builder only knows versions up to
#         0.5.0 and throws on our 0.6.0, so we add the 0.6.0 cargoHash.
#       - flutter_webrtc: pre-fetches the prebuilt libwebrtc as an FOD
#         (Blocker 1).
# The cargokit plugins are built from source, offline: the source builders
# compile the Rust with rustPlatform.buildRustPackage and stub out cargokit's
# rustup-driven cmake, so no rustup and no crate downloads happen mid-build.
{
  pkgs,
  # The source tree (the flake's `./.`).
  src,
  # The commit, or null for a dirty tree (the flake's `self.rev or null`).
  rev ? null,
  # "YYYYMMDDhhmmss" in UTC (the flake's `self.lastModifiedDate`).
  lastModifiedDate,
}:

let
  lib = pkgs.lib;
  runtimeLibs = import ./runtime-libs.nix pkgs;
  flutter = pkgs.callPackage ./flutter { };
  # Reuse the macOS app icon as the Linux hicolor icon source. A path to the
  # single file (rather than the whole tree) imports only it into the store.
  appIcon = src + "/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png";
  sqlite3mc = pkgs.callPackage ./sqlite3mc.nix { };
  # The app's own version, read from pubspec.yaml so the two cannot
  # drift ("0.3.0+5" -> "0.3.0", "1.0.0-beta.1+9" -> "1.0.0-beta.1"; the
  # build number is Flutter's).
  version = builtins.head
    (builtins.match ".*\nversion: ([0-9]+[.][0-9]+[.][0-9]+(-[0-9A-Za-z.]+)?).*" (builtins.readFile (src + "/pubspec.yaml")));
  # Release tag for the About screen, or null (see nix/release.nix). A
  # tag that does not start with this version is a stale stamp from an
  # earlier release, so refuse it rather than mislabel the build.
  releaseTag =
    let tag = (import ./release.nix).tag; in
    if tag == null || lib.hasPrefix "v${version}" tag then tag
    else throw "nix/release.nix names tag '${tag}', but pubspec.yaml is version ${version}.";
  # lastModifiedDate is "YYYYMMDDhhmmss" (UTC); render it as ISO-8601.
  buildTimestamp =
    let d = lastModifiedDate; sub = builtins.substring; in
    "${sub 0 4 d}-${sub 4 2 d}-${sub 6 2 d}T${sub 8 2 d}:${sub 10 2 d}:${sub 12 2 d}Z";
in
flutter.buildFlutterApplication {
  pname = "hardline";
  inherit version;
  inherit src;

  # pubspec.yaml asks package:sqlite3's build hook for SQLite3 Multiple
  # Ciphers (`hooks.user_defines.sqlite3.source: sqlite3mc`), the build
  # behind on-device encryption. The hook fetches it prebuilt from GitHub
  # at build time; the sandbox has no network, and nixpkgs' sqlite3 source
  # builder only redirects the hook's *default* download, not this one.
  # So the Nix build points the hook at the same library built from
  # source (nix/sqlite3mc.nix), by absolute store path: `source: system`
  # with a `name` that is a path is loaded as exactly that file.
  #
  # Then stamp the About screen the way tool/write_build_info.dart does
  # for the other platforms. The sandbox has no .git, so the commit comes
  # from the flake itself: `self.rev` exists only for a clean checkout,
  # and a dirty tree stays `unknown`, which the app reports as a
  # development build. The timestamp is the commit's, not the build's,
  # so the output stays reproducible. The tag cannot come from `self`
  # (a flake never sees the ref it was fetched by), so it is read from
  # nix/release.nix, which only a Nix release tag's own commit sets.
  postPatch = ''
    substituteInPlace pubspec.yaml \
      --replace-fail "      source: sqlite3mc" \
        "      source: system"$'\n'"      name: ${sqlite3mc}/lib/libsqlite3mc.so"
  '' + lib.optionalString (rev != null) ''
    substituteInPlace lib/core/build_info.dart \
      --replace-fail "const buildCommit = 'unknown';" "const buildCommit = '${rev}';" \
      --replace-fail "const buildTimestamp = 'unknown';" "const buildTimestamp = '${buildTimestamp}';"
  '' + lib.optionalString (rev != null && releaseTag != null) ''
    substituteInPlace lib/core/build_info.dart \
      --replace-fail "const buildTag = 'unknown';" "const buildTag = '${releaseTag}';"
  '';

  # IFD (allowed in a flake, unlike nixpkgs): read pubspec.lock directly
  # instead of maintaining a committed pubspec.lock.json.
  autoPubspecLock = src + "/pubspec.lock";

  # Every pub package that needs native work gets a builder from this
  # repository (source-builders/), none from the calling nixpkgs: these take
  # precedence over nixpkgs' own, whose versions differ between revisions.
  customSourceBuilders = lib.genAttrs [
    "flutter_vodozemac"
    "flutter_webrtc"
    "matrix"
    "sqlite3"
    "super_native_extensions"
    "xdg_directories"
  ] (name: pkgs.callPackage (./source-builders + "/${name}.nix") { });

  # Desktop integration: an application-menu entry and a hicolor icon, so
  # the result is an installable app and not just a binary on PATH.
  # copyDesktopItems installs `desktopItems` during postInstall;
  # imagemagick resizes the icon below. buildFlutterApplication appends
  # its own nativeBuildInputs (wrapGAppsHook3, pkg-config), so this is
  # additive.
  nativeBuildInputs = [ pkgs.copyDesktopItems pkgs.imagemagick ];

  desktopItems = [
    (pkgs.makeDesktopItem {
      name = "com.mein1337.hardline"; # -> com.mein1337.hardline.desktop
      desktopName = "Hardline";
      genericName = "Matrix client";
      comment = "An independent client for the Matrix protocol";
      exec = "hardline";
      icon = "com.mein1337.hardline";
      categories = [ "Network" "InstantMessaging" ];
      keywords = [ "Matrix" "Chat" "Messaging" ];
      # Must equal the GTK application-id / g_set_prgname (see
      # linux/CMakeLists.txt) or the running window won't bind to this
      # entry's icon in the dock/launcher.
      startupWMClass = "com.mein1337.hardline";
    })
  ];

  # imagemagick 7 provides `magick`. `''${s}` emits a literal ${s} for
  # bash rather than interpolating in Nix.
  postInstall = ''
    for s in 16 24 32 48 64 128 256 512; do
      dir=$out/share/icons/hicolor/''${s}x''${s}/apps
      mkdir -p "$dir"
      magick ${appIcon} -resize ''${s}x''${s} "$dir/com.mein1337.hardline.png"
    done
  '';

  # Dev libraries flutter_webrtc's CMake resolves via pkg-config
  # (GTK, libpulse -> HAVE_LIBPULSE) and links the prebuilt libwebrtc.so
  # against. pkg-config itself is added by buildFlutterApplication.
  buildInputs = runtimeLibs;

  # The final executable links against the prebuilt libwebrtc.so, whose
  # DT_NEEDED list includes libgbm.so.1 / libdrm.so.2. buildInputs only
  # get a `-L` from the cc-wrapper, but GNU ld does NOT search `-L` dirs
  # when resolving a *transitive* shared-lib dependency — only -rpath /
  # -rpath-link / LD_LIBRARY_PATH — so the link fails with
  # "undefined reference to gbm_create_device". Add an -rpath for the
  # runtime libs: this both satisfies ld's transitive resolution at link
  # time and bakes the path into the binaries for runtime (kept by the
  # installer's rpath cleanup, which only strips /build paths).
  NIX_LDFLAGS = "-rpath ${lib.makeLibraryPath runtimeLibs}";

  # Runtime self-containment. The devShell fixed the same breakages via
  # LD_LIBRARY_PATH; here we bake them into the wrapper so the result runs
  # with no dev shell:
  #   * /run/opengl-driver/lib — the NixOS GPU driver (mesa EGL + DRI);
  #     without it Flutter renders no frame and shows no window.
  #   * libwebrtc.so's DT_NEEDED libs (libgbm/libdrm/X11/glib/libstdc++)
  #     and the bare-name dlopen'd libsqlite3/libpulse. The executable's
  #     RUNPATH does not cover these: ld.so applies a RUNPATH only to the
  #     object's own NEEDED entries, not to those of libwebrtc.so.
  #   * $out/app/hardline/lib — the app's own bundled Rust .so's
  #     (libvodozemac_bindings_dart.so, libsuper_native_extensions.so).
  #   * __EGL_EXTERNAL_PLATFORM_CONFIG_DIRS — NVIDIA's EGL looks for its
  #     Wayland/GBM platform plugins only in /etc/egl and /usr/share/egl,
  #     which a NixOS system need not have. Without them every EGL
  #     context fails on Wayland ("No GL implementation is available")
  #     and the app crashes. NixOS ships the descriptors under
  #     /run/opengl-driver; a value the user set still wins.
  # NixOS-first by design; non-NixOS users launch via nixGL (see
  # NIX-PACKAGING.md).
  #
  # Done in postFixup with our own wrapProgram call instead of through
  # buildFlutterApplication's extraWrapProgramArgs, whose meaning changed
  # between nixpkgs releases: up to 26.05 it was a string the dartFixupHook
  # eval'd (so quotes and $out were shell syntax), newer nixpkgs splits a
  # string on whitespace into literal arguments without any shell. There
  # the quotes stayed in the value, which broke the first and last
  # LD_LIBRARY_PATH entries (libgbm and $out/app/hardline/lib) and made
  # the app fail with "libgbm.so.1: cannot open shared object file".
  # postFixup runs after the dartFixupHook (a postFixupHooks entry), so
  # this wraps its GApps wrapper once more, the same on every nixpkgs.
  postFixup = ''
    wrapProgram "$out/bin/hardline" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibs}:/run/opengl-driver/lib:$out/app/hardline/lib" \
      --set-default __EGL_EXTERNAL_PLATFORM_CONFIG_DIRS /run/opengl-driver/share/egl/egl_external_platform.d
  '';

  meta = {
    description = "An independent Flutter client for the Matrix protocol";
    mainProgram = "hardline";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.agpl3Plus;
    # fromSource: the Dart/Rust compiled in-sandbox. binaryNativeCode: the
    # bundled prebuilt libwebrtc.so (see source-builders/flutter_webrtc.nix).
    sourceProvenance = with lib.sourceTypes; [ fromSource binaryNativeCode ];
  };
}
