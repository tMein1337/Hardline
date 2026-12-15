# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

# The Flutter SDK the package is built with: Flutter 3.44, the line the
# Windows and macOS releases use (docs/releasing.md) and the first whose Dart
# satisfies pubspec.yaml's `sdk: ^3.12.2`.
#
# Taken from the nixpkgs that builds the package whenever it has one
# (`flutter344`). A nixpkgs without it (26.05 and older ship at most 3.41; a
# future unstable will have dropped it) builds the same SDK with its own
# `flutterPackages.mkFlutter` from the version data vendored next to this
# file: data-3.44.json and patches/ are nixpkgs' own files for 3.44.4 (MIT, see
# ../COPYING.nixpkgs). Either way the SDK comes from the caller's nixpkgs, so
# the app never pulls in a second set of system libraries for it.
#
# Not `pkgs.flutter`: that is whatever nixpkgs calls stable at the time (3.47
# in the revision this flake pins, 3.50 in later ones), which the app is not
# developed or tested against.
{
  lib,
  flutterPackages,
  flutter344 ? null,
}:

let
  minDart = "3.12.2";

  usable = f: f != null && lib.versionAtLeast f.dart.version minDart;

  patchesIn =
    dir: map (name: dir + "/${name}") (lib.sort lib.lessThan (lib.attrNames (builtins.readDir dir)));

  vendored =
    let
      mkFlutter =
        flutterPackages.mkFlutter or (throw ''
          hardline: this nixpkgs has neither Flutter 3.44 nor flutterPackages.mkFlutter
          to build it. Use a nixpkgs from 26.05 on, or leave the hardline input's
          nixpkgs unset so it uses the revision in its flake.lock.
        '');
      args = lib.importJSON ./data-3.44.json // {
        # Same order as nixpkgs: the patches for every version, then this one's.
        patches = patchesIn ./patches/common ++ patchesIn ./patches/3.44;
      };
      # Older mkFlutter (26.05) also takes the inputs of nixpkgs' from-source
      # engine build as required arguments. That build is opt-in
      # (useNixpkgsEngine) and off here, so they are never read; null keeps
      # the call valid without inventing hashes.
      required = lib.filterAttrs (_: optional: !optional) (lib.functionArgs mkFlutter);
      filled = lib.mapAttrs (_: _: null) required // args;
    in
    flutterPackages.wrapFlutter (mkFlutter (builtins.intersectAttrs (lib.functionArgs mkFlutter) filled));
in
if usable flutter344 then flutter344 else vendored
